namespace bevel;
import .bevel_overlap;
import dictionary;

struct Point { p: float3, n: float3, uv: float2, uv1: float2, color: float4 }

fn unit_color(x: float4) -> float4 {
    float4 { clamp(x.x,0.0,1.0),clamp(x.y,0.0,1.0),clamp(x.z,0.0,1.0),clamp(x.w,0.0,1.0) }
}

// Interpolate in the original triangle's plane. A pre-existing split in
// either UV layout remains a separate set of attributes at a shared point.
fn panel(m: const cage::Model&, face: i64, pos: float3) -> Point {
    let first = m.faces[face].first;
    let a = m.corners[first];
    let b = m.corners[first+1];
    let c = m.corners[first+2];
    let start = shell::wide(m.points[a.vertex]);
    let u = shell::wide(m.points[b.vertex])-start;
    let v0 = shell::wide(m.points[c.vertex])-start;
    let n = cross(u,v0);
    let p = shell::wide(pos)-start;
    let y = (dot(cross(p,v0),n)/length_sq(n)) as f32;
    let z = (dot(cross(u,p),n)/length_sq(n)) as f32;
    let x = 1-y-z;
    let uv = a.uv*x+b.uv*y+c.uv*z;
    let light = a.uv1*x+b.uv1*y+c.uv1*z;
    let color = unit_color(a.color*x+b.color*y+c.color*z);
    let normal = mesh_unit(a.normal*x+b.normal*y+c.normal*z,asset::obj_unit(n));
    return Point { pos,normal,uv,light,color };
}

fn emit(dst: Mesh&, r: Report&, role: Face, a: Point, b: Point, c: Point, normal: double3) -> bool {
    let area = cross(b.p-a.p,c.p-a.p);
    if !shell::valid(area) || dot(shell::wide(area),normal) <= 0 { return false; }
    let i = dst.positions.len;
    for pt in [a,b,c] {
        dst.positions.push(pt.p);
        dst.normals.push(pt.n);
        dst.uvs.push(pt.uv);
        dst.uvs1.push(pt.uv1);
        dst.colors.push(pt.color);
    }
    mesh_face(dst,i,i+1,i+2);
    r.faces.push(role);
    return true;
}

fn moved(p: const Plan&, m: const cage::Model&, corner: i64, k: i64, steps: i64) -> float3 {
    let id = p.sectors[corner].root;
    if id < 0 { return m.points[m.corners[corner].vertex]; }
    let zone = p.sectors[id];
    if zone.arc < 0 { return zone.point; }
    return sample(p.arcs[zone.arc],if zone.reverse { steps-k } else { k },steps);
}

fn panels(dst: Mesh&, r: Report&, p: const Plan&, m: const cage::Model&, steps: i64) -> const u8[:] {
    var poly = Scene {};
    var ids: i32[>..] = [];
    var corners: Point[>..] = [];
    for f,face in m.faces {
        poly.positions.clear();
        poly.faces.clear();
        ids.clear();
        corners.clear();
        var culprit: i64 = -1;
        for i in f.first..f.first+3 {
            let vertex = m.corners[i].vertex;
            let joint = p.joints[vertex];
            if joint.selected > 0 { culprit = joint.edge; }
            let start = p.sectors[i].start;
            let end = p.sectors[i].end;
            let j = m.half[i].next;
            let next = p.sectors[j].start;
            let a = moved(p,m,i,end,steps);
            let b = moved(p,m,j,next,steps);
            let neighbor = m.corners[j].vertex;
            let old = shell::wide(m.points[neighbor])-shell::wide(m.points[vertex]);
            if dot(shell::wide(b)-shell::wide(a),old) <= 0 {
                r.failed_face = face;
                let other = p.joints[neighbor].edge;
                fail(r,m,if joint.edge >= 0 { joint.edge } else { other },m.half[i].edge);
                return "bevel width overlaps the neighboring edge offset";
            }
            for k in start..end+1 {
                let pos = moved(p,m,i,k,steps);
                ids.push(poly.positions.len as i32);
                poly.positions.push(pos);
                corners.push(panel(m,face,pos));
            }
        }
        let role = Face { Kind.Panel,face,f.material };
        if !asset::polygon(poly,ids,m.areas[face]) {
            r.failed_face = face;
            fail(r,m,culprit);
            return "bevel would overlap the panel boundary";
        }
        for tri in poly.faces {
            if !emit(dst,r,role,corners[tri.x],corners[tri.y],corners[tri.z],m.areas[face]) {
                r.failed_face = face;
                fail(r,m,culprit);
                return "bevel width would invert a panel triangle";
            }
        }
    }
    return "";
}

fn rail(m: const cage::Model&, arc: Arc, origin: float3, face: i64, k: i64, steps: i64,
        left: bool, a: float3, b: float3) -> Point {
    let seam = (steps+1)/2;
    // Fold the removed UV band onto the strip. Each side terminates at
    // its own original UV seam. Broad faces keep their independent normals.
    let q = if left { lerp(arc.a,origin,(k as f32)/seam) }
            else { lerp(origin,arc.b,((k-seam) as f32)/(steps-seam)) };
    var result = panel(m,face,q);
    result.p = sample(arc,k,steps);
    result.n = if steps == 1 { normalize(a+b) } else { normalize(lerp(a,b,(k as f32)/steps)) };
    return result;
}

fn cap(dst: Mesh&, r: Report&, role: Face, j: Joint, var a: Point, var b: Point, cfg: Settings) -> bool {
    if j.selected < 3 { return true; }
    if j.normal == double3_0 || j.count == 0 { return false; }
    let n = asset::obj_unit(j.normal);
    let u = normalize(cross(n,if abs(n.x) < 0.8 { v(1,0,0) } else { v(0,1,0) }));
    let v0 = cross(n,u);
    let p = j.center/j.count;
    let origin = v(p.x as f32,p.y as f32,p.z as f32);
    let mid = float2 { 0.5,0.5 };
    let x = (a.p-origin)/(4*cfg.width);
    let y = (b.p-origin)/(4*cfg.width);
    a.uv = mid+float2 { dot(x,u),dot(x,v0) };
    b.uv = mid+float2 { dot(y,u),dot(y,v0) };
    a.uv1 = a.uv;
    b.uv1 = b.uv;
    let c = Point { origin,n,mid,mid,(a.color+b.color)*0.5 };
    return emit(dst,r,Face { Kind.Corner,role.source,role.material,role.edge },c,a,b,j.normal);
}

fn strips(dst: Mesh&, r: Report&, p: const Plan&, m: const cage::Model&, cfg: Settings) -> const u8[:] {
    let steps = cfg.segments;
    for e,i in m.edges {
        if p.mode[i] != 2 { continue; }
        let a = p.arcs[p.start[i]];
        let b = p.arcs[p.start[i]+1];
        let first = m.half[e.first].face;
        let second = m.half[e.second].face;
        let n = asset::obj_unit(m.areas[first]);
        let t = asset::obj_unit(m.areas[second]);
        for k in steps {
            let left = k < (steps+1)/2;
            let src = if left { first } else { second };
            let slot = if cfg.material < 0 { m.faces[src].material } else { cfg.material };
            let role = Face { Kind.Strip,src,slot,pair(e) };
            let a0 = rail(m,a,m.points[e.a],src,k,steps,left,n,t);
            let a1 = rail(m,a,m.points[e.a],src,k+1,steps,left,n,t);
            let b0 = rail(m,b,m.points[e.b],src,k,steps,left,n,t);
            let b1 = rail(m,b,m.points[e.b],src,k+1,steps,left,n,t);
            let normal = shell::wide(n+t);
            if !emit(dst,r,role,a0,a1,b1,normal) || !emit(dst,r,role,a0,b1,b0,normal) ||
               !cap(dst,r,role,p.joints[e.a],a1,a0,cfg) || !cap(dst,r,role,p.joints[e.b],b0,b1,cfg) {
                fail(r,m,i);
                return "bevel strip or corner would fold at this width";
            }
        }
    }
    return "";
}

// Validate the surface independently of attribute splits before compacting
// equal render vertices and replacing the source.
fn finish(m: Mesh&, raw: const Mesh&, p: const Plan&, base: const cage::Model&, steps: i64) -> const u8[:] {
    var expected: i64 = 0;
    for e in base.edges { if e.second < 0 { expected++; } }
    for j in p.joints { if j.boundary && j.selected > 0 { expected += steps; } }
    var points: shell::Point[>..] = [];
    var ids: i32[>..] = [];
    points.resize(raw.positions.len,shell::Point {});
    let issue = shell::topology(raw,ids,points);
    if issue != "" { return "bevel would create non-manifold geometry"; }
    var actual: i64 = 0;
    for &point in points { if point.next >= 0 { actual++; } }
    if actual != expected { return "bevel would change an unintended boundary"; }
    var result = Mesh {};
    var table = dictionary<cage::Corner,i32> {};
    for f in raw.faces {
        var face: i32[3] = [0;3];
        for i,k in [f.x,f.y,f.z] {
            let key = cage::Corner { ids[i],raw.uvs[i],raw.normals[i],
                                     if base.has_uv1 { raw.uvs1[i] } else { float2_0 },
                                     if base.has_colors { raw.colors[i] } else { float4_1 } };
            let id = get_or_insert(table,key,result.positions.len as i32);
            if id == result.positions.len {
                result.positions.push(raw.positions[i]);
                result.normals.push(key.normal);
                result.uvs.push(key.uv);
                if base.has_uv1 { result.uvs1.push(key.uv1); }
                if base.has_colors { result.colors.push(key.color); }
            }
            face[k] = id;
        }
        result.faces.push(int3 { face[0],face[1],face[2] });
    }
    let error = asset::check_mesh(result,asset::whole_mesh(result));
    if error != "" { return error; }
    asset::copy_part(m,result,asset::whole_mesh(result));
    return "";
}

// With no explicit pairs select by dihedral angle. Material IDs correspond
// to the original triangle order. A nonempty diagnostic preserves the mesh.
fn apply(m: Mesh&, r: Report&, cfg: Settings, edges: const cage::Pair[:] = [],
         materials: const i64[:] = []) -> const u8[:] {
    r.selected.clear();
    r.faces.clear();
    r.failed_face = -1;
    r.failed_edge = cage::Pair { -1,-1 };
    r.conflict = cage::Pair { -1,-1 };
    if !mesh_positive(cfg.width) || cfg.segments < 1 || cfg.segments > 128 ||
       !(cfg.angle >= 0 && cfg.angle <= 180) || cfg.material < -1 { return "invalid bevel settings"; }
    var source = cage::Model {};
    var ids: i64[>..] = [];
    let err = model(source,ids,m,materials);
    if err != "" { return err; }
    var p = Plan {};
    let selection = choose(p,r,source,ids,cfg,edges);
    if selection != "" { return selection; }
    if r.selected.len == 0 {
        for f,i in source.faces { r.faces.push(Face { Kind.Panel,i,f.material }); }
        return "";
    }
    if m.faces.len+6*r.selected.len*cfg.segments > 1<<29 { return "bevel exceeds index budget"; }
    let sector = sectors(p,r,source,cfg);
    if sector != "" { return sector; }
    let arc = arcs(p,r,source,cfg.segments);
    if arc != "" { return arc; }
    spread(p,source,cfg.segments);
    var raw = Mesh {};
    let broad = panels(raw,r,p,source,cfg.segments);
    if broad != "" { r.faces.clear(); return broad; }
    let first = raw.faces.len;
    let strip = strips(raw,r,p,source,cfg);
    if strip != "" { r.faces.clear(); return strip; }
    if intersects(raw,r,first) { r.faces.clear(); return "bevel intersects a neighboring surface"; }
    let issue = finish(m,raw,p,source,cfg.segments);
    if issue != "" { r.faces.clear(); r.failed_edge = r.selected[0]; }
    return issue;
}

// Extract one material as an indexed mesh for a separate draw. Face order
// must match the report, as it does immediately after apply.
fn part(dst: Mesh&, m: const Mesh&, r: const Report&, slot: i64) -> const u8[:] {
    if r.faces.len != m.faces.len || slot < 0 { return "invalid material or bevel report"; }
    let issue = asset::check_mesh(m,asset::whole_mesh(m));
    if issue != "" { return issue; }
    var out = Mesh {};
    var index: i32[>..] = [];
    index.resize(m.positions.len,-1);
    for role,i in r.faces {
        if role.material != slot { continue; }
        let tri = m.faces[i];
        for v0 in [tri.x,tri.y,tri.z] {
            if index[v0] >= 0 { continue; }
            index[v0] = out.positions.len as i32;
            out.positions.push(m.positions[v0]);
            out.normals.push(m.normals[v0]);
            out.uvs.push(m.uvs[v0]);
            if m.uvs1.len > 0 { out.uvs1.push(m.uvs1[v0]); }
            if m.colors.len > 0 { out.colors.push(m.colors[v0]); }
        }
        out.faces.push(int3 { index[tri.x],index[tri.y],index[tri.z] });
    }
    if out.faces.len == 0 { return "material has no beveled faces"; }
    asset::copy_part(dst,out,asset::whole_mesh(out));
    return "";
}
