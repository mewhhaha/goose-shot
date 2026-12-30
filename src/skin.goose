namespace skin;
import .skin_bind;

struct Driver { joint: i32, axis: float3, start: f32 = 0, full: f32 = 1.57079633 }
struct Change { vertex: i32, local: float3 }
struct Target {
    name: const u8[:],
    drivers: const Driver[:],
    changes: const Change[:],
    strength: f32 = 1.0,
}

// Signed twist about a joint-local axis. Use the hinge axis for a bend,
// and multiply the responses of several controls for a combination pose.
fn response(s: const rig::Skeleton&, drivers: const Driver[:]) -> f32, bool {
    if drivers.len == 0 { return 0,false; }
    var weight: f32 = 1;
    for d in drivers {
        if d.joint < 0 || d.joint >= s.joints.len || !mesh_positive(length_sq(d.axis)) ||
           !is_finite(d.start) || !is_finite(d.full) || d.start == d.full { return 0,false; }
        var q = s.joints[d.joint].delta.rotation;
        if !mesh_positive(length_sq(q)) { return 0,false; }
        if q.w < 0 { q = -q; }
        let axial = dot(v(q.x,q.y,q.z),normalize(d.axis));
        if q.w*q.w+axial*axial < 1e-12 { return 0,false; }
        // A half turn has two equivalent signs. Take the positive endpoint
        // of (-pi,pi] even when cos(f32(pi)/2) rounded just below zero.
        // Opposite signed drivers must not both fire on the same rotation.
        let angle = if q.w <= abs(axial)*0.00000006 { 3.14159265 as f32 }
                    else { 2*trig::atan2(axial,q.w) };
        weight *= ease(ramp(angle,d.start,d.full),Ease.Smooth);
    }
    return weight,true;
}

// Capture the difference between the already posed, sliding skin and the
// sculpt. Storing only that residual prevents a second copy of the bulge.
fn sculpt(out: Change[>..]&, b: const Binding&, support: const Mesh&, posed: const Mesh&,
          sculpted: const Mesh&) -> Report {
    let source = check_source(b,support);
    if source.status != Status.Ok { return source; }
    if posed.positions.len != b.positions.len || sculpted.positions.len != b.positions.len ||
       posed.faces != b.faces || sculpted.faces != b.faces { return Report { Status.BadMesh }; }
    var changes: Change[>..] = [];
    for id,i in b.vertices {
        if posed.positions[id] != posed.positions[i] || sculpted.positions[id] != sculpted.positions[i] {
            return Report { Status.Seam,i };
        }
        if id != i { continue; }
        let delta = sculpted.positions[i]-posed.positions[i];
        if !mesh_finite(delta) { return Report { Status.BadTarget,i }; }
        if delta != float3_0 {
            let pin .= b.pins[i];
            changes.push(Change { id,local(basis(support,pin.face,pin.weights),delta) });
        }
    }
    out.clear();
    out.append(changes);
    Report {}
}

struct Relax { sum: float3 = float3_0, count: i64 = 0 }

// Relax stretched edges in the local tangent plane. A Jacobi pass reads
// one complete pose before updating points to avoid face-order bias.
fn slide(points: float3[:], goals: const float3[:], frames: const Basis[:], b: const Binding&) -> f32 {
    if b.edges.len == 0 { return 0; }
    var work: Relax[>..] = [];
    work.resize(points.len,Relax {});
    for pass in b.settings.iterations {
        for edge in b.edges {
            let d = points[edge.b]-points[edge.a];
            let size = length(d);
            if size <= 0 { continue; }
            let fix = d*((size-edge.length)/size);
            work[edge.a].sum += fix;
            work[edge.b].sum -= fix;
            work[edge.a].count++;
            work[edge.b].count++;
        }
        for &r,i in work {
            let p = b.pins[i].paint;
            if p.slide > 0 && r.count > 0 {
                let n = frames[i].normal;
                var move = points[i]-goals[i]+r.sum*(0.78/r.count);
                move = (move-n*dot(n,move))*p.slide;
                let limit = p.slide*p.reach;
                let size = length(move);
                if size > limit { move *= limit/size; }
                points[i] = goals[i]+move;
            }
            r = Relax {};
        }
    }
    var maximum: f32 = 0;
    for p,i in points { maximum = max(maximum,distance(p,goals[i])); }
    maximum
}

fn corrections(points: float3[:], frames: const Basis[:], b: const Binding&,
               s: const rig::Skeleton&, targets: const Target[:]) -> Report {
    if targets.len == 0 { return Report {}; }
    var touched: i64[>..] = [];
    touched.resize(points.len,-1);
    for &target,j in targets {
        let bad = Report { status:Status.BadTarget,target:j };
        if target.name.len == 0 || !(target.strength >= 0 && target.strength <= 1) { return bad; }
        for &prior in targets[..j] {
            if prior.name == target.name || (target.changes.len > 0 && prior.changes == target.changes) {
                return Report { status:Status.Duplicate,target:j };
            }
        }
        let weight,ok = response(s,target.drivers);
        if !ok { return bad; }
        for d in target.changes {
            let id = d.vertex;
            if id < 0 || id >= points.len || b.vertices[id] != id || !mesh_finite(d.local) { return bad; }
            if touched[id] == j { return Report { Status.Duplicate,id,-1,j }; }
            touched[id] = j;
            points[id] += vector(frames[id],d.local)*(weight*target.strength);
        }
    }
    Report {}
}

fn deform(dst: Mesh&, b: const Binding&, support: const Mesh&, s: const rig::Skeleton&,
          targets: const Target[:] = []) -> Report {
    let check0 = check_source(b,support);
    if check0.status != Status.Ok { return check0; }
    var starts: float3[>..] = [];
    var goals: float3[>..] = [];
    var points: float3[>..] = [];
    var frames: Basis[>..] = [];
    for &pin,i in b.pins {
        let frame = basis(support,pin.face,pin.weights);
        frames.push(frame);
        starts.push(frame.origin);
        let point = if frame == pin.rest { b.positions[i] } else { frame.origin+vector(frame,pin.offset) };
        goals.push(point);
        points.push(point);
    }
    let moved = slide(points[..],goals[..],frames[..],b);
    let status = corrections(points[..],frames[..],b,s,targets);
    if status.status != Status.Ok { return status; }
    var report = Report { max_slide:moved };
    for id,i in b.vertices {
        let p = points[id];
        points[i] = p;
        let d = dot(p-starts[i],frames[i].normal);
        if !mesh_finite(p) || d < b.settings.clearance-0.000001 {
            return Report { Status.Crossing,i,b.pins[i].face };
        }
        if i == 0 || d < report.min_clearance { report.min_clearance = d; }
    }
    for f,i in b.faces {
        let normal = cross(points[f.y]-points[f.x],points[f.z]-points[f.x]);
        let outward = frames[f.x].normal+frames[f.y].normal+frames[f.z].normal;
        if !mesh_positive(dot(normal,outward)) || layer::folded(goals[..],points[..],f) {
            return Report { Status.Folded,-1,i };
        }
        let ids = [f.x,f.y,f.z];
        for j in 3 {
            let a = ids[j];
            let d = ids[(j+1)%3];
            let ratio = distance(points[a],points[d])/distance(b.positions[a],b.positions[d]);
            report.max_stretch = max(report.max_stretch,ratio-1);
        }
    }
    if b.settings.crossings {
        var tree = Tree {};
        layer::build(tree,support.positions[..],support.faces[..]);
        let vertex,face = layer::crossing(tree,starts[..],points[..]);
        if vertex >= 0 { return Report { Status.Crossing,vertex,face }; }
    }
    dst.positions.clear();
    dst.positions.append(points);
    dst.normals.clear();
    dst.normals.append(b.normals);
    dst.faces.clear();
    dst.faces.append(b.faces);
    dst.uvs.clear();
    dst.uvs.append(b.uvs);
    dst.uvs1.clear();
    dst.colors.clear();
    dst.uvs1.append(b.uvs1);
    dst.colors.append(b.colors);
    layer::normals(dst,b.groups[..]);
    report
}
