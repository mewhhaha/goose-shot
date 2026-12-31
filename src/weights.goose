// Project rest-space points onto a source mesh and interpolate normalized
// joint weights. Reuse the renderer's spatial index for independent queries.
namespace weights;
import .rig;
import .accel;

struct Correction { vertex: i64, value: rig::Weights }

struct Settings {
    max_distance: f64 = 1e40,
    warn_distance: f64 = 1e40,
    max_influences: i64 = 4,
    inspect_joint: i32 = -1,
}

enum Status { Projected, Corrected, NoSurface, TooFar, Unweighted }
struct Report {
    status: Status = Status.NoSurface,
    face: i64 = -1,
    barycentric: double3 = double3 { 0,0,0 },
    distance: f64 = 0.0,
    far: bool = false,
    dropped: f64 = 0.0,
    inspected: f32 = 0.0,
}
root struct Binding {
    weights: rig::Weights[>..] = [],
    reports: Report[>..] = [],
    unmapped: i64 = 0,
    warnings: i64 = 0,
    degenerate_faces: i64 = 0,
}

struct Nearest {
    face: i64 = -1,
    bary: double3 = double3 { 0,0,0 },
    squared: f64 = 1e100,
}

fn consider(best: Nearest&, face: i64, squared: f64, bary: double3) {
    if squared < best.squared || (squared == best.squared && face < best.face) {
        best = Nearest { face,bary,squared };
    }
}

// Orthogonal projection onto the face if the foot is inside. Otherwise
// the minimum lies on a closed edge (including its two endpoints).
fn project(best: Nearest&, src: const Mesh&, face: i64, p: double3) {
    let ids = src.faces[face];
    let a = rig::pin_vector(src.positions[ids.x]);
    let b = rig::pin_vector(src.positions[ids.y]);
    let c = rig::pin_vector(src.positions[ids.z]);
    let ab = b-a;
    let ac = c-a;
    let n = cross(ab,ac);
    let area = length_sq(n);
    let r = p-a;
    // Keep a common denominator until all three numerators are known.
    // Subtracting two rounded thirds from one can bias pruning toward A.
    let y = dot(cross(r,ac),n);
    let z = dot(cross(ab,r),n);
    let x = area-(y+z);
    if x >= 0.0 && y >= 0.0 && z >= 0.0 {
        let d = dot(r,n);
        consider(best,face,d*d/area,double3 { x,y,z }/area);
        return;
    }
    let points = [a,b,c];
    let corners = [double3 { 1,0,0 },double3 { 0,1,0 },double3 { 0,0,1 }];
    for i in 3 {
        let j = (i+1)%3;
        let edge = points[j]-points[i];
        let t = clamp(dot(p-points[i],edge)/length_sq(edge),0.0,1.0);
        let q = points[i]*(1.0-t)+points[j]*t;
        consider(best,face,length_sq(p-q),corners[i]*(1.0-t)+corners[j]*t);
    }
}

fn bound(node: const Node&, p: double3, scale: f64) -> f64 {
    let lo = rig::pin_vector(node.lo)*scale;
    let hi = rig::pin_vector(node.hi)*scale;
    let q = double3 { clamp(p.x,lo.x,hi.x), clamp(p.y,lo.y,hi.y), clamp(p.z,lo.z,hi.z) };
    length_sq(p-q)
}

fn nearest(src: const Mesh&, tree: const Tree&, faces: const Facet[:],
           scale: f64, p: double3) -> Nearest {
    var best = Nearest {};
    if tree.nodes.len == 0 { return best; }
    // build_branch caps the tree at depth 48. Visit the nearer child first.
    var stack: i32[..50] = [0];
    while stack.len > 0 {
        let id = stack[stack.len-1];
        stack.pop();
        let node .= tree.nodes[id];
        if bound(node,p,scale) > best.squared { continue; }
        let left = id + 1;
        if node.skip == left {
            let first = node.range >> 3;
            let end = leaf_end(node.range,tree.nodes[..],left,tree.triangles.len);
            for &tri in tree.triangles[first..end] {
                project(best,src,faces[tri.id].object,p);
            }
        } else {
            let right = tree.nodes[left].skip;
            if bound(tree.nodes[left],p,scale) <= bound(tree.nodes[right],p,scale) {
                stack.push(right);
                stack.push(left);
            } else {
                stack.push(left);
                stack.push(right);
            }
        }
    }
    best
}

struct Share { joint: i32, weight: f64 }
// One triangle contributes up to twelve joints. A quadruped can reach
// nine central joints plus the four links in its own limb quadrant.
struct Blend { shares: Share[..13] = [] }

// The skinner accepts arbitrary positive totals. Normalize each source
// record first so that a corner with larger raw values has no extra vote.
fn accumulate(mix: Blend&, w: const rig::Weights&, fraction: f64) {
    if fraction == 0.0 { return; }
    var total: f64 = 0;
    for link in w.links { total += link.weight; }
    if total == 0.0 { return; }
    for link in w.links {
        if link.weight == 0.0 { continue; }
        var index = 0;
        while index < mix.shares.len && mix.shares[index].joint != link.joint { index++; }
        if index == mix.shares.len { mix.shares.push(Share { link.joint,0.0 }); }
        mix.shares[index].weight += fraction * (link.weight/total);
    }
}

fn finish(mix: Blend&, report: Report&, settings: const Settings&) -> rig::Weights {
    var result = rig::Weights {};
    if mix.shares.len == 0 {
        report.status = Status.Unweighted;
        return result;
    }
    let count = min(mix.shares.len,settings.max_influences);
    var kept: f64 = 0.0;
    for i in count {
        var next = i;
        for j in i+1..mix.shares.len {
            let a = mix.shares[j];
            let b = mix.shares[next];
            if a.weight > b.weight || (a.weight == b.weight && a.joint < b.joint) { next = j; }
        }
        swap(mix.shares[i],mix.shares[next]);
        kept += mix.shares[i].weight;
    }
    var lost: f64 = 0.0;
    for i in count..mix.shares.len { lost += mix.shares[i].weight; }
    report.dropped = lost/(lost+kept);
    for share in mix.shares[..count] {
        let amount = (share.weight/kept) as f32;
        if share.joint == settings.inspect_joint { report.inspected = amount; }
        result.links.push(rig::Influence { share.joint,amount });
    }
    result
}

fn valid(w: const rig::Weights&, joint_count: i64) -> bool {
    for link in w.links {
        if link.joint < 0 || link.joint >= joint_count || link.weight < 0.0 ||
           !is_finite(link.weight) { return false; }
    }
    true
}

fn valid_settings(settings: const Settings&, count: i64) -> bool {
    settings.max_influences >= 1 && settings.max_influences <= 4 &&
    settings.max_distance >= 0 && is_finite(settings.max_distance) &&
    settings.warn_distance >= 0 && is_finite(settings.warn_distance) &&
    settings.inspect_joint >= -1 && settings.inspect_joint < count
}

fn add_sample(dst: Binding&, var record: Report, mix: Blend&, settings: const Settings&) {
    var value = rig::Weights {};
    if record.status == Status.Projected || record.status == Status.Corrected {
        value = finish(mix,record,settings);
    }
    if value.links.len == 0 { dst.unmapped++; }
    if record.far { dst.warnings++; }
    dst.reports.push(record);
    dst.weights.push(value);
}

// Both meshes must share rest coordinates. Only source positions/faces
// and target positions are needed. A validation error leaves dst unchanged.
fn transfer(dst: Binding&, skeleton: const rig::Skeleton&, src: const Mesh&,
            source: const rig::Weights[:], target: const Mesh&,
            settings: Settings = Settings {}, allow_faces: const bool[:] = [],
            corrections: const Correction[:] = []) -> const u8[:] {
    if source.len != src.positions.len { return "expected one weight record per source vertex"; }
    if src.faces.len > 1<<29 { return "source exceeds the face index budget"; }
    if !valid_settings(settings,skeleton.joints.len) {
        return "invalid transfer limits or inspection joint";
    }
    let mask = allow_faces;
    if mask.len != 0 && mask.len != src.faces.len { return "expected one flag per source face"; }
    var fixes: i64[>..] = [];
    fixes.resize(target.positions.len,-1);
    for &fix,i in corrections {
        if fix.vertex < 0 || fix.vertex >= fixes.len || fixes[fix.vertex] >= 0 ||
           !valid(fix.value,skeleton.joints.len) { return "invalid or duplicate manual correction"; }
        fixes[fix.vertex] = i;
    }
    for p in target.positions {
        if !mesh_finite(p) { return "invalid target position"; }
    }
    // Scale only the BVH proxy. Projection uses the original coordinates in
    // double precision, including small details on widely translated meshes.
    var scale: f64 = 0.0;
    for p,i in src.positions {
        if !mesh_finite(p) || !valid(source[i],skeleton.joints.len) {
            return "invalid source position, joint or weight";
        }
        scale = max(scale,max(abs(p.x),max(abs(p.y),abs(p.z))) as f64);
    }
    if scale == 0.0 { scale = 1.0; }
    var world = World {};
    for p in src.positions {
        let q = rig::pin_vector(p)/scale;
        world.vertices.push(Vertex { v(q.x as f32,q.y as f32,q.z as f32),float3_0,float2_0 });
    }
    var degenerate: i64 = 0;
    for f,i in src.faces {
        for index in [f.x,f.y,f.z] {
            if index < 0 || index >= src.positions.len { return "invalid source face index"; }
        }
        if mask.len > 0 && !mask[i] { continue; }
        let a = rig::pin_vector(src.positions[f.x]);
        let ab = rig::pin_vector(src.positions[f.y])-a;
        let ac = rig::pin_vector(src.positions[f.z])-a;
        if length_sq(cross(ab,ac)) == 0.0 { degenerate++; continue; }
        world.facets.push(Facet { f,0,i as i32,float3_0 });
    }
    var tree = Tree {};
    build_tree(tree,world);
    dst.degenerate_faces = degenerate;
    dst.unmapped = 0;
    dst.warnings = 0;
    dst.reports.clear();
    dst.weights.clear();
    for p,i in target.positions {
        var record = Report {};
        var mix = Blend {};
        if fixes[i] >= 0 {
            record.status = Status.Corrected;
            accumulate(mix,corrections[fixes[i]].value,1.0);
        } else {
            let found = nearest(src,tree,world.facets[..],scale,rig::pin_vector(p));
            if found.face >= 0 {
                let w = found.bary;
                record.face = found.face;
                record.barycentric = w;
                record.distance = sqrt(found.squared);
                record.far = record.distance > settings.warn_distance;
                if record.distance > settings.max_distance {
                    record.status = Status.TooFar;
                } else {
                    record.status = Status.Projected;
                    let f = src.faces[found.face];
                    accumulate(mix,source[f.x],w.x);
                    accumulate(mix,source[f.y],w.y);
                    accumulate(mix,source[f.z],w.z);
                }
            }
        }
        add_sample(dst,record,mix,settings);
    }
    ""
}
