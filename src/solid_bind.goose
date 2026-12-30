// Tetrahedral rest volumes carry independent material regions. Render
// vertices embed into one cell each, including UV and normal seams.
namespace solid;
import .rig;
import .accel;
import dictionary;

struct Cell { ids: i32[4], region: i32 = 0 }
root struct Cage { points: float3[>..] = [], cells: Cell[>..] = [] }
struct Region {
    volume: f32 = 0.95,
    shear: f32 = 0.16,
    damping: f32 = 8.0,
    density: f32 = 1.0,
}
struct Settings {
    hz: i64 = 120,
    iterations: i64 = 6,
    acceleration: float3 = float3_0,
    max_volume_error: f32 = 0.9,
    max_shear: f32 = 12.0,
}
enum Status { Ok, InvalidRest, Outside, InvalidMotion, Inverted, Unstable }
struct Report {
    status: Status = Status.Ok,
    element: i64 = -1,
    region: i32 = -1,
    vertex: i64 = -1,
    time: f32 = 0,
    max_volume_error: f32 = 0,
    max_shear: f32 = 0,
    inversions: i64 = 0,
}
struct Element { cell: Cell, inverse: float3x3, rest_six: f32, volume: f32 }
struct Particle {
    rest: float3, anchor: i32 = -1, inverse: f32 = 0, damping: f32 = 0,
    velocity: float3 = float3_0, movable: f32 = 0,
}
struct Edge { a: i32, b: i32, rest: f32, shear: f32, count: i32 }
struct Binding { element: i32, weights: float4 }
root struct State {
    particles: Particle[>..] = [],
    elements: Element[>..] = [],
    edges: Edge[>..] = [],
    current: float3[>..] = [],
    prior: float3[>..] = [],
    work: float3[>..] = [],
    sample: float3[>..] = [],
    bindings: Binding[>..] = [],
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    faces: int3[>..] = [],
    settings: Settings = Settings {},
    tick: i64 = -1,
    anchors: i64 = 0,
    signature: u64 = 0,
}

// The six tetrahedra around the low-to-high diagonal use the same face
// splits on both sides of each interior grid plane.
fn grid(out: Cage&, lo: float3, hi: float3, count: int3) -> bool {
    if !mesh_finite(lo) || !mesh_finite(hi) || !(lo.x < hi.x && lo.y < hi.y && lo.z < hi.z) ||
       count.x < 1 || count.y < 1 || count.z < 1 || count.x > 65536 || count.y > 65536 ||
       count.z > 65536 || (count.x as i64)*count.y*count.z > 131072 { return false; }
    out.points.clear();
    out.cells.clear();
    let row = count.x+1;
    let layer = row*(count.y+1);
    for z in count.z+1 {
        for y in count.y+1 {
            for x in count.x+1 {
                let t = v(x,y,z)/v(count.x,count.y,count.z);
                out.points.push(lo*(float3_1-t)+hi*t);
                if x < count.x && y < count.y && z < count.z {
                    let p = (out.points.len-1) as i32;
                    let ring: i32[6] = [1,1+row,row,row+layer,layer,layer+1];
                    for i in 6 {
                        out.cells.push(Cell { [p,p+ring[i],p+ring[(i+1)%6],p+layer+row+1] });
                    }
                }
            }
        }
    }
    true
}

fn valid_region(r: Region) -> bool {
    r.volume >= 0 && r.volume <= 1 && r.shear >= 0 && r.shear <= 1 &&
    mesh_positive(r.density) && is_finite(r.damping) && r.damping >= 0
}

fn basis(points: const float3[:], ids: i32[4]) -> float3x3 {
    let a = points[ids[0]];
    [points[ids[1]]-a,points[ids[2]]-a,points[ids[3]]-a]
}

fn locate(tree: const Tree&, points: const float3[:], elements: const Element[:], p: float3) -> Binding {
    var node: i32 = 0;
    var best = Binding { -1,float4_0 };
    while node < tree.nodes.len {
        let n .= tree.nodes[node];
        if p.x < n.lo.x || p.y < n.lo.y || p.z < n.lo.z ||
           p.x > n.hi.x || p.y > n.hi.y || p.z > n.hi.z {
            node = n.skip;
            continue;
        }
        node++;
        if node != n.skip { continue; }
        let end = leaf_end(n.range,tree.nodes[..],node,tree.triangles.len);
        for &triangle in tree.triangles[(n.range>>3)..end] {
            let id = triangle.id;
            if best.element >= 0 && id >= best.element { continue; }
            let element .= elements[id];
            let k = mul(element.inverse,p-points[element.cell.ids[0]]);
            let w = 1.0-(k.x+k.y+k.z);
            if min(min(k.x,k.y),min(k.z,w)) >= -1e-5 {
                best = Binding { id,float4 { w,k.x,k.y,k.z } };
            }
        }
    }
    best
}

struct Corners { ids: i32[4] }
fn hash(c: Corners) -> u64 {
    hash_combine(hash_combine(::hash(c.ids[0]),::hash(c.ids[1])),
                 hash_combine(::hash(c.ids[2]),::hash(c.ids[3])))
}

fn reset(s: State&) {
    for &p,i in s.particles {
        p.velocity = float3_0;
        s.current[i] = p.rest;
        s.prior[i] = p.rest;
        s.work[i] = p.rest;
        s.sample[i] = p.rest;
    }
    s.tick = if s.elements.len == 0 { -1 } else { 0 };
    s.signature = 0;
}

// anchors gives each particle an optional index into a motion track (-1
// means free). Material IDs live on tetrahedra. Density is relative.
fn bind(s: State&, cage: const Cage&, render: const Mesh&,
        regions: const Region[:] = [], anchors: const i32[:] = [],
        settings: Settings = Settings {}) -> Report {
    let bad = Report { Status.InvalidRest };
    let n = cage.points.len;
    if n < 4 || n > 1048576 || cage.cells.len < 1 || cage.cells.len > 1048576 ||
       (anchors.len > 0 && anchors.len != n) || settings.hz < 1 || settings.hz > 10000 ||
       settings.iterations < 1 || settings.iterations > 1024 || !mesh_finite(settings.acceleration) ||
       !mesh_positive(settings.max_volume_error) || !mesh_positive(settings.max_shear) {
        return bad;
    }
    for r,i in regions {
        if !valid_region(r) { return Report { status:Status.InvalidRest,region:i as i32 }; }
    }
    var particles: Particle[>..] = [];
    var count = 0;
    for p,i in cage.points {
        let pin: i32 = if anchors.len == 0 { -1 } else { anchors[i] };
        if !mesh_finite(p) || pin < -1 || pin >= 65536 {
            return Report { status:Status.InvalidRest,vertex:i };
        }
        count = max(count,(pin as i64)+1);
        particles.push(Particle { p,pin });
    }
    var world = World {};
    var elements: Element[>..] = [];
    var edges: Edge[>..] = [];
    var unique = dictionary<i64,i32> {};
    var occupied = dictionary<Corners,i32> {};
    for c,i in cage.cells {
        let invalid = Report { Status.InvalidRest,i,c.region };
        if c.region < 0 || c.region >= max(1,regions.len) { return invalid; }
        let region = if regions.len == 0 { Region {} } else { regions[c.region] };
        let ids = c.ids;
        for id in ids { if id < 0 || id >= n { return invalid; } }
        var sorted = ids;
        sort(sorted[..]);
        if occupied.get_or_insert(Corners { sorted },i as i32) != i { return invalid; }
        let rest = basis(cage.points[..],ids);
        let six = determinant(rest);
        let scale = max(length(rest[0]),max(length(rest[1]),length(rest[2])));
        if !mesh_positive(six) || !(six > 1e-7*scale*scale*scale) { return invalid; }
        let back = inverse(rest);
        for col in back { if !mesh_finite(col) { return invalid; } }
        elements.push(Element { c,back,six,region.volume });
        var lo = cage.points[ids[0]];
        var hi = lo;
        let mass = six*region.density/24.0;
        for a,k in ids {
            let p = cage.points[a];
            lo = min3(lo,p);
            hi = max3(hi,p);
            particles[a].inverse += mass;
            particles[a].damping += mass*region.damping;
            for b in ids[..k] {
                let key = ((min(a,b) as i64)<<32) | max(a,b);
                let found = unique.get_or_insert(key,edges.len as i32);
                if found == edges.len { edges.push(Edge { a,b,distance(p,cage.points[b]),0,0 }); }
                edges[found].shear += region.shear;
                edges[found].count++;
            }
        }
        // One proxy triangle spans the cell AABB. The shared spatial
        // index narrows candidates before the exact barycentric test.
        let first = world.vertices.len as i32;
        world.vertices.push(Vertex { lo,float3_0,float2_0 });
        world.vertices.push(Vertex { hi,float3_0,float2_0 });
        world.facets.push(Facet { int3 { first,first+1,first },0,0,float3_0 });
    }
    for &edge in edges { edge.shear /= edge.count; }
    for &p,i in particles {
        if !mesh_positive(p.inverse) || !mesh_positive(1.0/p.inverse) || !is_finite(p.damping) {
            return Report { status:Status.InvalidRest,vertex:i };
        }
        p.damping /= p.inverse;
        p.inverse = 1.0/p.inverse;
    }
    var tree = Tree {};
    build_tree(tree,world);
    let vertices = render.positions.len;
    if vertices == 0 || !valid_mesh_colors(render) || (render.normals.len != 0 && render.normals.len != vertices) ||
       (render.uvs.len != 0 && render.uvs.len != vertices) ||
       (render.uvs1.len != 0 && render.uvs1.len != vertices) { return bad; }
    var bindings: Binding[>..] = [];
    for p,i in render.positions {
        if !mesh_finite(p) { return Report { status:Status.InvalidRest,vertex:i }; }
        let hit = locate(tree,cage.points[..],elements[..],p);
        if hit.element < 0 { return Report { status:Status.Outside,vertex:i }; }
        bindings.push(hit);
    }
    for f in render.faces {
        if min(f.x,min(f.y,f.z)) < 0 || max(f.x,max(f.y,f.z)) >= vertices { return bad; }
    }
    for uv in render.uvs { if !is_finite(uv.x) || !is_finite(uv.y) { return bad; } }
    for uv in render.uvs1 { if !is_finite(uv.x) || !is_finite(uv.y) { return bad; } }
    for normal in render.normals { if !mesh_positive(length_sq(normal)) { return bad; } }

    s.particles.clear();
    s.particles.append(particles);
    s.elements.clear();
    s.elements.append(elements);
    s.edges.clear();
    s.edges.append(edges);
    s.current.resize(n,float3_0);
    s.prior.resize(n,float3_0);
    s.work.resize(n,float3_0);
    s.sample.resize(n,float3_0);
    s.bindings.clear();
    s.bindings.append(bindings);
    s.normals.clear();
    s.normals.append(render.normals);
    s.uvs.clear();
    s.uvs.append(render.uvs);
    s.uvs1.clear();
    s.colors.clear();
    s.uvs1.append(render.uvs1);
    s.colors.append(render.colors);
    s.faces.clear();
    s.faces.append(render.faces);
    s.settings = settings;
    s.anchors = count;
    reset(s);
    Report {}
}
