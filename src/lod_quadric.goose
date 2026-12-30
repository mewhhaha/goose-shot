// Cost and topology for conservative, progressive static mesh reduction.
namespace lod;
import .solidify;
import dictionary;

struct Settings {
    hard_angle: f32 = 50,        // lock both ends of a dihedral at least this large
    preserve_uv_winding: bool = true,
    pins: const i32[:] = [],     // additional source vertex indices, e.g. sockets
}

struct Target { triangles: i64 = 0, ratio: f64 = 0 }

struct Features {
    locked: i64 = 0, split_vertices: i64 = 0,
    boundary_edges: i64 = 0, material_edges: i64 = 0, hard_edges: i64 = 0,
}

struct Rejections {
    topology: i64 = 0, winding: i64 = 0, uv: i64 = 0,
}

enum Status { Reached, Locked, Constrained }

struct Level {
    range: MeshRange,
    budget: i64,
    status: Status,
    rejected: Rejections,
}

root struct Chain {
    levels: Level[>..] = [],
    slots: i64[>..] = [],        // material IDs in first source-use order
    features: Features = Features {},
    positions: float3[>..] = [],
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    faces: int3[>..] = [],       // global indices, following Scene conventions
    source_faces: i32[>..] = [],
    materials: i64[>..] = [],
}

// Sum of squared distances to original supporting planes. Work relative
// to one common origin to keep evaluation stable on translated meshes.
struct Quadric {
    diagonal: double3 = double3_0,
    cross_terms: double3 = double3_0, // xy, yz, zx
    linear: double3 = double3_0,
    constant: f64 = 0,
}

fn combine(a: Quadric, b: Quadric) -> Quadric {
    Quadric { a.diagonal+b.diagonal,a.cross_terms+b.cross_terms,a.linear+b.linear,a.constant+b.constant }
}

fn product(m: Quadric, p: double3) -> double3 {
    let c = m.cross_terms;
    m.diagonal*p+double3 { c.x*p.y+c.z*p.z,c.x*p.x+c.y*p.z,c.z*p.x+c.y*p.y }
}

struct Sample {
    p: float3, n: float3, uv: float2, uv1: float2, color: float4,
}

struct Point {
    value: Sample,
    error: Quadric = Quadric {},
    head: i32 = -1,
    revision: i32 = 0,
    fixed: bool = false,
}

// Each consecutive triple is a triangle. A circular face walk uses integer
// arithmetic. The linked lists enumerate the triangles at a live vertex.
struct Corner { vertex: i32, before: i32 = -1, after: i32 = -1, twin: i32 = -1 }

struct Candidate {
    a: i32, b: i32, rev_a: i32, rev_b: i32, fraction: f32, error: f64,
}

root struct State {
    points: Point[>..] = [],
    corners: Corner[>..] = [],
    original: double3[>..] = [],
    queue: Candidate[>..] = [],
    marks: i64[>..] = [],
    stamp: i64 = 0,
    origin: double3 = double3_0,
    count: i64 = 0,
    features: Features = Features {},
    rejected: Rejections = Rejections {},
}

inline fn next(i: i32) -> i32 { if i%3 == 2 { i-2 } else { i+1 } }
inline fn prev(i: i32) -> i32 { if i%3 == 0 { i+2 } else { i-1 } }

fn attach(s: State&, i: i32, vertex: i32) {
    let first = s.points[vertex].head;
    if first >= 0 { s.corners[first].before = i; }
    s.corners[i] = Corner { vertex,-1,first };
    s.points[vertex].head = i;
}

fn detach(s: State&, i: i32) {
    let c = s.corners[i];
    if c.before < 0 { s.points[c.vertex].head = c.after; }
    else { s.corners[c.before].after = c.after; }
    if c.after >= 0 { s.corners[c.after].before = c.before; }
    s.corners[i].vertex = -1;
}

fn initialize(s: State&, m: const Mesh&, cfg: Settings, slots: const i64[:]) -> const u8[:] {
    let error = asset::check_mesh(m,asset::whole_mesh(m));
    if error != "" { return error; }
    if m.faces.len == 0 || m.faces.len > 715827882 || m.positions.len > 2147483647 {
        return "LOD needs a nonempty indexed triangle mesh within 32-bit limits";
    }
    if !(cfg.hard_angle > 0 && cfg.hard_angle <= 180) { return "invalid hard edge angle"; }
    if slots.len > 0 && slots.len != m.faces.len { return "expected one material per input triangle"; }
    for id in slots { if id < 0 { return "negative LOD material"; } }
    s.origin = shell::wide(m.positions[m.faces[0].x]);
    s.count = m.faces.len;
    s.marks.resize(m.positions.len,0);
    var seen = dictionary<shell::Position,i32> {};
    for p,i in m.positions {
        let light = if m.uvs1.len > 0 { m.uvs1[i] } else { float2_0 };
        let color = if m.colors.len > 0 { m.colors[i] } else { float4_1 };
        s.points.push(Point { Sample { p,m.normals[i],m.uvs[i],light,color } });
        let id = get_or_insert(seen,shell::Position { p },i as i32);
        if id != i {
            // Keep every copy. A split can represent a material boundary,
            // hard normal, mirrored chart, second UV layout or color seam.
            if !s.points[id].fixed { s.features.split_vertices++; }
            s.features.split_vertices++;
            s.points[i].fixed = true;
            s.points[id].fixed = true;
        }
    }
    for id in cfg.pins {
        if id < 0 || id >= s.points.len { return "invalid pinned LOD vertex"; }
        s.points[id].fixed = true;
    }
    let degrees: f64 = cfg.hard_angle;
    // Match bevel selection at the threshold. A rotated f32 mesh can put
    // different segments of the very same crease on either side of it.
    let threshold = trig::cos(max(0.0,degrees*PI/180-1e-6));
    var edges = dictionary<i64,i32> {};
    s.corners.resize(m.faces.len*3,Corner { -1 });
    for f,index in m.faces {
        let a = shell::wide(m.positions[f.x]);
        let b = shell::wide(m.positions[f.y]);
        let c = shell::wide(m.positions[f.z]);
        let area = cross(b-a,c-a);
        if !shell::valid(cross(m.positions[f.y]-m.positions[f.x],m.positions[f.z]-m.positions[f.x])) ||
           area == double3_0 { return "LOD input contains a zero-area or unrenderable triangle"; }
        let n = normalize(area);
        s.original.push(n);
        let d = -dot(a-s.origin,n);
        let plane = Quadric { n*n,double3 { n.x*n.y,n.y*n.z,n.z*n.x },n*d,d*d };
        let tri = [f.x,f.y,f.z];
        for u,k in tri {
            let v0 = tri[(k+1)%3];
            let corner = (index*3+k) as i32;
            attach(s,corner,u);
            s.points[u].error = combine(s.points[u].error,plane);
            let key = ((min(u,v0) as i64)<<32)|max(u,v0);
            let other = get_or_insert(edges,key,corner);
            if other == corner { continue; }
            if s.corners[other].twin >= 0 { return "nonmanifold LOD edge"; }
            if s.corners[other].vertex != v0 { return "inconsistent LOD input winding"; }
            s.corners[other].twin = corner;
            s.corners[corner].twin = other;
            let hard = dot(n,s.original[other/3]) <= threshold+1e-12;
            let boundary = slots.len > 0 && slots[index] != slots[other/3];
            if hard { s.features.hard_edges++; }
            if boundary { s.features.material_edges++; }
            if hard || boundary {
                s.points[u].fixed = true;
                s.points[v0].fixed = true;
            }
        }
    }
    for c,i in s.corners {
        if c.twin >= 0 { continue; }
        s.features.boundary_edges++;
        s.points[c.vertex].fixed = true;
        s.points[s.corners[next(i as i32)].vertex].fixed = true;
    }
    for &p in s.points {
        if !p.fixed && p.head >= 0 {
            var count = 0;
            var id = p.head;
            while id >= 0 { count++; id = s.corners[id].after; }
            id = p.head;
            loop {
                count--;
                id = s.corners[prev(id)].twin;
                if id == p.head { break; }
            }
            if count > 0 { return "nonmanifold LOD vertex fan"; }
        }
        if p.fixed { s.features.locked++; }
    }
    return "";
}

inline fn cheaper(a: Candidate, b: Candidate) -> bool {
    if a.error != b.error { return a.error < b.error; }
    if a.a != b.a { return a.a < b.a; }
    if a.b != b.b { return a.b < b.b; }
    a.fraction < b.fraction
}

fn pop(queue: Candidate[>..]&) -> Candidate {
    let result = queue[0];
    let last = queue[queue.len-1];
    queue.pop();
    if queue.len == 0 { return result; }
    var i = 0;
    while i*2+1 < queue.len {
        var child = 2*i+1;
        if child+1 < queue.len && cheaper(queue[child+1],queue[child]) { child++; }
        if !cheaper(queue[child],last) { break; }
        queue[i] = queue[child];
        i = child;
    }
    queue[i] = last;
    return result;
}

// Minimize the summed plane error on the closed edge segment. A small
// length penalty resolves planar ties in favor of local contractions.
fn offer(s: State&, left: i32, right: i32, override: f64 = -1) {
    let x = min(left,right);
    let y = max(left,right);
    let a .= s.points[x];
    let b .= s.points[y];
    if a.fixed || b.fixed { return; }
    let u = shell::wide(a.value.p)-s.origin;
    let axis = shell::wide(b.value.p)-shell::wide(a.value.p);
    let q = combine(a.error,b.error);
    let size = length_sq(axis)*(q.diagonal.x+q.diagonal.y+q.diagonal.z);
    let divisor = dot(axis,product(q,axis));
    let rate = if override >= 0 { override }
        else if divisor > 1e-12*size { clamp(-dot(axis,product(q,u)+q.linear)/divisor,0.0,1.0) }
        else { 0.5 };
    let p = u+axis*rate;
    let cost = max(0.0,dot(p,product(q,p)+q.linear*2)+q.constant)+size*1e-6;
    let c = Candidate { x,y,a.revision,b.revision,rate as f32,cost };
    let queue .= s.queue;
    var i = queue.len;
    queue.push(c);
    while i > 0 {
        let parent = (i-1)/2;
        if !cheaper(c,queue[parent]) { break; }
        queue[i] = queue[parent];
        i = parent;
    }
    queue[i] = c;
}
