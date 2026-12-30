// Open triangle cloth. Physical connectivity is by index and explicit
// welds only. Two panels can touch while retaining independent particles.
namespace garment;
import .rig;
import .garment_grain;
import .layer;
import dictionary;

struct Fabric {
    density: f32 = 0.24,   // kg per square metre
    stretch: f32 = 0.87,   // edge correction per pass
    bend: f32 = 0.05,      // opposite-corner correction per pass
    damping: f32 = 4.0,    // inverse seconds
}
struct Settings {
    fabric: Fabric = Fabric {},
    hz: i64 = 120,
    iterations: i64 = 8,
    acceleration: float3 = float3 { 0,-9.81,0 },
    mismatch: f32 = 0.05,
    weld_distance: f32 = 0.000001,
}
struct Weld { a: i32, b: i32 }
struct Seam {
    a: const i32[:], b: const i32[:],
    strength: f32 = 1.0,
    close_time: f32 = 0.0,
}
enum Status { Ok, BadMesh, BadWeld, BadFabric, BadPin, BadMotion, BadDetail, Nonmanifold,
              Orientation, Boundary, Duplicate, Length, Unstable, BadCollider, BadContact, ContactLimit, BadGrain }
struct Report {
    status: Status = Status.Ok,
    vertex: i64 = -1,
    face: i64 = -1,
    seam: i64 = -1,
    edge: i64 = -1,
    tick: i64 = 0,
    max_gap: f32 = 0,
    max_stretch: f32 = 0,
    collider: i64 = -1,
    contacts: i64 = 0,       // distinct garment particles touched
    crossings: i64 = 0,      // swept contacts that would have passed through
    penetration: f32 = 0,    // deepest particle inside a clearance shell, metres
    tracking: f32 = 0,       // hard attachment drift, metres
    lag: f32 = 0,            // partial-weight attachment drift, metres
}
struct Particle {
    rest: float3,
    mass: f32 = 0,
    inverse: f32 = 0,
    fixed: bool = false,
    velocity: float3 = float3_0,
    movable: f32 = 0,
}
struct Edge {
    a: i32, b: i32, rest: f32, face: i32, opposite: i32,
    neighbor: i32 = -1, sewn: bool = false,
}
struct Bend { a: i32, b: i32, rest: f32 }
struct Stitch { a: i32, b: i32, gap: f32, strength: f32, close_time: f32, seam: i32 }
root struct State {
    particles: Particle[>..] = [],
    edges: Edge[>..] = [],
    bends: Bend[>..] = [],
    threads: Thread[>..] = [],
    hinges: Hinge[>..] = [],
    weave_hz: i64 = 0,          // rate used to scale XPBD compliance
    stitches: Stitch[>..] = [],
    faces: int3[>..] = [],       // particle triangles
    indices: i32[>..] = [],      // render vertex -> particle
    triangles: int3[>..] = [],   // original render triangles
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    current: float3[>..] = [],
    previous: float3[>..] = [],
    work: float3[>..] = [],
    sample: float3[>..] = [],
    settings: Settings = Settings {},
    mass: f32 = 0,
    boundaries: i64 = 0,
    signature: u64 = 0,
    generation: u64 = 0,
    tick: i64 = -1,
}

fn fraction(x: f32) -> bool { x >= 0 && x <= 1 }
fn valid(s: Settings) -> bool {
    let f = s.fabric;
    mesh_positive(f.density) && fraction(f.stretch) && fraction(f.bend) &&
    is_finite(f.damping) && f.damping >= 0 && s.hz > 0 && s.hz <= 10000 &&
    s.iterations > 0 && s.iterations <= 1024 && mesh_finite(s.acceleration) &&
    s.mismatch >= 0 && s.mismatch < 1 && s.weld_distance >= 0 && is_finite(s.weld_distance)
}

fn root_id(parent: i32[:], var id: i32) -> i32 {
    while parent[id] != id {
        parent[id] = parent[parent[id]];
        id = parent[id];
    }
    id
}

fn pair_id(a: i32, b: i32) -> i64 { ((min(a,b) as i64)<<32)|max(a,b) }
struct FaceKey { ids: i32[3] }
fn hash(f: FaceKey) -> u64 { hash_combine(::hash(pair_id(f.ids[0],f.ids[1])),::hash(f.ids[2])) }

fn particles(s: State&, rest: const Mesh&, welds: const Weld[:], pins: const i32[:]) -> Report {
    let n = rest.positions.len;
    if n < 3 || n > 2147483647 || rest.faces.len == 0 || rest.faces.len > 1<<29 || !valid_mesh_colors(rest) ||
       (rest.normals.len != 0 && rest.normals.len != n) ||
       (rest.uvs.len != 0 && rest.uvs.len != n) || (rest.uvs1.len != 0 && rest.uvs1.len != n) {
        return Report { Status.BadMesh };
    }
    var parent: i32[>..] = [];
    for p,i in rest.positions {
        if !mesh_finite(p) { return Report { Status.BadMesh,i }; }
        parent.push(i as i32);
    }
    for p,i in rest.normals { if !mesh_finite(p) { return Report { Status.BadMesh,i }; } }
    for uv,i in rest.uvs { if !is_finite(uv.x) || !is_finite(uv.y) { return Report { Status.BadMesh,i }; } }
    for uv,i in rest.uvs1 { if !is_finite(uv.x) || !is_finite(uv.y) { return Report { Status.BadMesh,i }; } }
    for w in welds {
        if min(w.a,w.b) < 0 || max(w.a,w.b) >= n { return Report { Status.BadWeld,w.a }; }
        let a = root_id(parent[..],w.a);
        let b = root_id(parent[..],w.b);
        if a == b || distance(rest.positions[w.a],rest.positions[w.b]) > s.settings.weld_distance {
            return Report { Status.BadWeld,w.b };
        }
        parent[max(a,b)] = min(a,b);
    }
    for p,i in rest.positions {
        let id = root_id(parent[..],i as i32);
        if distance(p,rest.positions[id]) > s.settings.weld_distance { return Report { Status.BadWeld,i }; }
        if i == id {
            s.indices.push(s.particles.len as i32);
            s.particles.push(Particle { p });
        } else {
            let index = s.indices[id];
            s.indices.push(index);
        }
    }
    for id in pins {
        if id < 0 || id >= n { return Report { Status.BadPin,id }; }
        let p .= s.particles[s.indices[id]];
        if p.fixed { return Report { Status.Duplicate,id }; }
        p.fixed = true;
    }
    Report {}
}

fn corner(s: const State&, face: i32, vertex: i32) -> i32 {
    let f = s.faces[face];
    if f.x == vertex { return 3*face; }
    if f.y == vertex { return 3*face+1; }
    3*face+2
}

// Join incident corners only across a shared physical edge. Counting
// boundary edges alone misses a closed fan welded to a second panel.
fn check_fans(s: const State&) -> Report {
    var parent: i32[>..] = [];
    for i in 3*s.faces.len { parent.push(i as i32); }
    for &edge in s.edges {
        if edge.neighbor < 0 { continue; }
        for id in [edge.a,edge.b] {
            let a = root_id(parent[..],corner(s,edge.face,id));
            let b = root_id(parent[..],corner(s,edge.neighbor,id));
            parent[a] = b;
        }
    }
    var seen: bool[>..] = [];
    seen.resize(s.particles.len,false);
    for f,i in s.faces {
        for id,j in [f.x,f.y,f.z] {
            if parent[3*i+j] != 3*i+j { continue; }
            if seen[id] { return Report { Status.Nonmanifold,id,i }; }
            seen[id] = true;
        }
    }
    Report {}
}

fn topology(s: State&, rest: const Mesh&, lookup: dictionary<i64,i32>&) -> Report {
    var faces = dictionary<FaceKey,i32> {};
    for f,i in rest.faces {
        if min(f.x,min(f.y,f.z)) < 0 || max(f.x,max(f.y,f.z)) >= s.indices.len {
            return Report { status:Status.BadMesh,face:i };
        }
        let ids = [s.indices[f.x],s.indices[f.y],s.indices[f.z]];
        var key = ids;
        sort(key[..]);
        if !faces.insert(FaceKey { key },i as i32) { return Report { status:Status.Duplicate,face:i }; }
        let p = s.particles[ids[0]].rest;
        let area = length(cross(s.particles[ids[1]].rest-p,s.particles[ids[2]].rest-p))*0.5;
        let mass = area*s.settings.fabric.density;
        if !mesh_positive(mass) { return Report { status:Status.BadMesh,face:i }; }
        s.mass += mass;
        s.faces.push(int3 { ids[0],ids[1],ids[2] });
        for a,k in ids {
            let b = ids[(k+1)%3];
            let c = ids[(k+2)%3];
            s.particles[a].mass += mass/3.0;
            let index = lookup.get_or_insert(pair_id(a,b),s.edges.len as i32);
            if index == s.edges.len {
                let d = distance(s.particles[a].rest,s.particles[b].rest);
                if !mesh_positive(d) { return Report { status:Status.BadMesh,face:i }; }
                s.edges.push(Edge { a,b,d,i as i32,c });
                continue;
            }
            let edge .= s.edges[index];
            if edge.neighbor >= 0 { return Report { status:Status.Nonmanifold,face:i,edge:index }; }
            if edge.a != b { return Report { status:Status.Orientation,face:i,edge:index }; }
            edge.neighbor = i as i32;
            let d = distance(s.particles[c].rest,s.particles[edge.opposite].rest);
            if mesh_positive(d) { s.bends.push(Bend { c,edge.opposite,d }); }
        }
    }
    if !mesh_positive(s.mass) { return Report { Status.BadMesh }; }
    for &p,i in s.particles {
        if !mesh_positive(p.mass) || !mesh_positive(1.0/p.mass) { return Report { Status.BadMesh,i }; }
        p.inverse = 1.0/p.mass;
    }
    check_fans(s)
}

// Each edge on side A must run consistently along or against its face
// winding. The matched edge on side B must run the other way.
fn sewing(s: State&, paths: const Seam[:], lookup: dictionary<i64,i32>&) -> Report {
    var used: bool[>..] = [];
    used.resize(s.particles.len,false);
    for &path,i in paths {
        if path.a.len < 2 || path.a.len != path.b.len { return Report { status:Status.Length,seam:i }; }
        if !mesh_positive(path.strength) || path.strength > 1 || !is_finite(path.close_time) || path.close_time < 0 {
            return Report { status:Status.BadFabric,seam:i };
        }
        var previous_a: i32 = -1;
        var previous_b: i32 = -1;
        var forward = false;
        for ia,k in path.a {
            let ib = path.b[k];
            if min(ia,ib) < 0 || max(ia,ib) >= s.indices.len {
                return Report { status:Status.Boundary,seam:i,edge:k };
            }
            let a = s.indices[ia];
            let b = s.indices[ib];
            if a == b || used[a] || used[b] { return Report { Status.Duplicate,ia,-1,i,k }; }
            if lookup.contains(pair_id(a,b)) { return Report { Status.Boundary,ia,-1,i,k }; }
            used[a] = true;
            used[b] = true;
            let gap = distance(s.particles[a].rest,s.particles[b].rest);
            if !is_finite(gap) || (s.particles[a].fixed && s.particles[b].fixed && gap > 0.000001) {
                return Report { Status.BadPin,ia,-1,i,k };
            }
            s.stitches.push(Stitch { a,b,gap,path.strength,path.close_time,i as i32 });
            if k > 0 {
                let u = lookup.get_or_insert(pair_id(previous_a,a),-1);
                let v0 = lookup.get_or_insert(pair_id(previous_b,b),-1);
                if u < 0 || v0 < 0 { return Report { status:Status.Boundary,seam:i,edge:k-1 }; }
                let left .= s.edges[u];
                let right .= s.edges[v0];
                if left.neighbor >= 0 || right.neighbor >= 0 {
                    return Report { status:Status.Boundary,seam:i,edge:k-1 };
                }
                let direction = left.a == previous_a;
                if direction == (right.a == previous_b) || (k > 1 && forward != direction) {
                    return Report { status:Status.Orientation,seam:i,edge:k-1 };
                }
                if abs(left.rest-right.rest) > s.settings.mismatch*max(left.rest,right.rest) {
                    return Report { status:Status.Length,seam:i,edge:k-1 };
                }
                forward = direction;
                left.sewn = true;
                right.sewn = true;
            }
            previous_a = a;
            previous_b = b;
        }
    }
    // Count connected open rims after treating stitched pairs as joined.
    var parent: i32[>..] = [];
    for i in s.particles.len { parent.push(i as i32); }
    for link in s.stitches { parent[link.b] = link.a; }
    for e in s.edges {
        if e.neighbor >= 0 || e.sewn { continue; }
        let a = root_id(parent[..],e.a);
        let b = root_id(parent[..],e.b);
        if a != b { parent[b] = a; }
    }
    var rims: bool[>..] = [];
    rims.resize(s.particles.len,false);
    for e in s.edges {
        if e.neighbor >= 0 || e.sewn { continue; }
        let id = root_id(parent[..],e.a);
        if !rims[id] { rims[id] = true; s.boundaries++; }
    }
    Report {}
}

fn reset(s: State&) {
    // A rebind or reset can leave the tick number unchanged while
    // replacing a driven pose with the rest positions.
    s.generation++;
    let n = s.particles.len;
    s.current.resize(n,float3_0);
    s.previous.resize(n,float3_0);
    s.work.resize(n,float3_0);
    s.sample.resize(n,float3_0);
    for &p,i in s.particles {
        p.velocity = float3_0;
        p.movable = if p.fixed { 0.0 } else { p.inverse };
        s.current[i] = p.rest;
        s.previous[i] = p.rest;
        s.work[i] = p.rest;
        s.sample[i] = p.rest;
    }
    s.tick = if n > 0 { 0 } else { -1 };
}

fn bind(out: State&, rest: const Mesh&, settings: Settings = Settings {},
        seams: const Seam[:] = [], welds: const Weld[:] = [], pins: const i32[:] = []) -> Report {
    if !valid(settings) { return Report { Status.BadFabric }; }
    var s = State { settings:settings };
    let initial = particles(s,rest,welds,pins);
    if initial.status != Status.Ok { return initial; }
    var lookup = dictionary<i64,i32> {};
    let connected = topology(s,rest,lookup);
    if connected.status != Status.Ok { return connected; }
    let joined = sewing(s,seams,lookup);
    if joined.status != Status.Ok { return joined; }
    out.particles.clear();
    out.particles.append(s.particles);
    out.edges.clear();
    out.edges.append(s.edges);
    out.threads.clear();
    out.hinges.clear();
    out.weave_hz = 0;
    out.bends.clear();
    out.bends.append(s.bends);
    out.stitches.clear();
    out.stitches.append(s.stitches);
    out.faces.clear();
    out.faces.append(s.faces);
    out.indices.clear();
    out.indices.append(s.indices);
    out.triangles.clear();
    out.triangles.append(rest.faces);
    out.normals.clear();
    out.normals.append(rest.normals);
    out.normals.resize(rest.positions.len,float3_0);
    out.uvs.clear();
    out.uvs.append(rest.uvs);
    out.uvs.resize(rest.positions.len,float2_0);
    out.uvs1.clear();
    out.colors.clear();
    out.uvs1.append(rest.uvs1);
    out.colors.append(rest.colors);
    out.settings = settings;
    out.signature = hash_combine(hash_combine(::hash(bytes_of(rest.positions[..])),::hash(bytes_of(rest.faces[..]))),
                                 hash_combine(::hash(bytes_of(out.indices[..])),::hash(bytes_of(out.uvs[..]))));
    out.mass = s.mass;
    out.boundaries = s.boundaries;
    reset(out);
    Report {}
}
