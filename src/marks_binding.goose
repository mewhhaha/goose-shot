// Receiver-local barycentric anchors for deforming meshes.
namespace marks;
import .decals;
import .projection;

struct Binding {
    mesh: i32 = -1, vertices: i64 = 0, faces: i64 = 0, face: i64 = -1,
    order: int3 = int3 { 0,0,0 }, weights: float3 = float3_0,
    u: f64 = 0, v: f64 = 0,
}

struct Triangle {
    a: double3 = double3_0, ab: double3 = double3_0, ac: double3 = double3_0,
    normal: double3 = double3_0,
}

fn local_order(r: MeshRange, f: int3) -> int3 {
    if min(f.x,min(f.y,f.z)) < r.first_vertex || max(f.x,max(f.y,f.z)) >= r.first_vertex+r.vertex_count {
        return int3 { -1,-1,-1 };
    }
    let base = r.first_vertex as i32;
    int3 { f.x-base,f.y-base,f.z-base }
}

// Only the three bound indices and the receiver range need checking on
// each seek. An unrelated mesh can grow and shift the global vertex base.
fn triangle(s: const Scene&, receiver: i32, b: const Binding&) -> Triangle,const u8[:] {
    if receiver < 0 || receiver >= s.instances.len || b.mesh < 0 || b.mesh >= s.meshes.len ||
       s.instances[receiver].mesh != b.mesh { return Triangle {},"mark receiver changed mesh"; }
    let r = s.meshes[b.mesh];
    if r.vertex_count != b.vertices || r.face_count != b.faces || b.face < 0 || b.face >= r.face_count ||
       !asset::check_range(r.first_vertex,r.vertex_count,s.positions.len) ||
       !asset::check_range(r.first_face,r.face_count,s.faces.len) {
        return Triangle {},"mark receiver changed mesh layout";
    }
    let f = s.faces[r.first_face+b.face];
    let local = local_order(r,f);
    if local.x < 0 || local != b.order { return Triangle {},"mark receiver changed triangle binding"; }
    let a = projection::wide(s.positions[f.x]);
    let ab = projection::wide(s.positions[f.y])-a;
    let ac = projection::wide(s.positions[f.z])-a;
    let normal = cross(ab,ac);
    if !(length_sq(normal) > 0 && is_finite(length_sq(normal))) {
        return Triangle {},"mark receiver collapsed triangle";
    }
    return Triangle { a,ab,ac,normal },"";
}

// Project the authored up direction onto the rest face and store its
// coordinates in the two edges. The tangent then rotates with the skin.
fn anchor(s: const Scene&, p: const decal::Projector&, face: i64, weights: float3) -> Binding,const u8[:] {
    if min(weights.x,min(weights.y,weights.z)) < -1e-7 ||
       !(abs(weights.x+weights.y+weights.z-1) < 1e-5) {
        return Binding {},"invalid mark barycentric weights";
    }
    let mesh = s.instances[p.receiver].mesh;
    if mesh < 0 || mesh >= s.meshes.len { return Binding {},"invalid mark mesh"; }
    let r = s.meshes[mesh];
    if face < 0 || face >= r.face_count || !asset::check_range(r.first_vertex,r.vertex_count,s.positions.len) ||
       !asset::check_range(r.first_face,r.face_count,s.faces.len) {
        return Binding {},"invalid mark face";
    }
    let f = s.faces[r.first_face+face];
    var b = Binding { mesh: mesh, vertices: r.vertex_count, faces: r.face_count, face: face,
                      order: local_order(r,f), weights: weights };
    let t,error = triangle(s,p.receiver,b);
    if error != "" { return Binding {},error; }
    let up = normalize(projection::wide(p.up));
    let n = normalize(t.normal);
    if !(length_sq(cross(up,n)) > 1e-10) { return Binding {},"mark up is normal to the bound face"; }
    b.u = dot(up,cross(t.ac,t.normal))/length_sq(t.normal);
    b.v = dot(up,cross(t.normal,t.ab))/length_sq(t.normal);
    return b,"";
}

fn follow(s: const Scene&, p: decal::Projector&, b: const Binding&) -> const u8[:] {
    let t,error = triangle(s,p.receiver,b);
    if error != "" { return error; }
    p.center = projection::narrow(t.a+t.ab*b.weights.y+t.ac*b.weights.z);
    p.outward = projection::narrow(normalize(t.normal));
    p.up = projection::narrow(normalize(t.ab*b.u+t.ac*b.v));
    ""
}
