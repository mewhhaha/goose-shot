// Static binding between independent meshes in their common rest space.
namespace skin;
import .weights;
import .layer;

struct Paint { slide: f32 = 0, reach: f32 = 0.003 }
struct Settings {
    max_distance: f32 = 0.03,
    clearance: f32 = 0,
    iterations: i64 = 6,
    crossings: bool = true,
}
enum Status { Ok, BadMesh, BadPaint, TooFar, Crossing, Folded, BadTarget, Seam, Duplicate }
struct Report {
    status: Status = Status.Ok,
    vertex: i64 = -1,
    face: i64 = -1,
    target: i64 = -1,
    min_clearance: f32 = 0,
    max_slide: f32 = 0,
    max_stretch: f32 = 0,
}
struct Basis { origin: float3, x: float3, y: float3, normal: float3 }
struct Pin { face: i32, weights: float3, offset: float3, rest: Basis, paint: Paint }
struct Edge { a: i32, b: i32, length: f32 }
root struct Binding {
    pins: Pin[>..] = [],
    source_faces: int3[>..] = [],
    source_count: i64 = 0,
    positions: float3[>..] = [],
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    faces: int3[>..] = [],
    vertices: i32[>..] = [],
    groups: i32[>..] = [],
    edges: Edge[>..] = [],
    settings: Settings = Settings {},
}
struct VertexKey { p: float3 }
fn hash(v0: VertexKey) -> u64 {
    hash_combine(hash_combine(::hash(v0.p.x),::hash(v0.p.y)),::hash(v0.p.z))
}

fn basis(m: const Mesh&, face: i32, w: float3) -> Basis {
    let ids = m.faces[face];
    let a = m.positions[ids.x];
    let ab = m.positions[ids.y]-a;
    let ac = m.positions[ids.z]-a;
    let n = m.normals[ids.x]*w.x+m.normals[ids.y]*w.y+m.normals[ids.z]*w.z;
    let normal = mesh_unit(n,normalize(cross(ab,ac)));
    let x = rig::perpendicular(normal,normalize(ab));
    Basis { a+ab*w.y+ac*w.z,x,cross(normal,x),normal }
}

fn local(f: Basis, d: float3) -> float3 { v(dot(d,f.x),dot(d,f.y),dot(d,f.normal)) }
fn vector(f: Basis, d: float3) -> float3 { f.x*d.x+f.y*d.y+f.normal*d.z }

fn check(m: const Mesh&) -> Report {
    if m.faces.len == 0 || m.faces.len > 1<<29 || m.positions.len > 2147483647 ||
       m.normals.len != m.positions.len { return Report { Status.BadMesh }; }
    for p,i in m.positions {
        if !mesh_finite(p) || !mesh_positive(length_sq(m.normals[i])) { return Report { Status.BadMesh,i }; }
    }
    for f,i in m.faces {
        if min(f.x,min(f.y,f.z)) < 0 || max(f.x,max(f.y,f.z)) >= m.positions.len {
            return Report { Status.BadMesh,-1,i };
        }
        let a = m.positions[f.x];
        let normal = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        let hint = m.normals[f.x]+m.normals[f.y]+m.normals[f.z];
        if !mesh_positive(length_sq(normal)) || !mesh_positive(dot(normal,hint)) {
            return Report { Status.BadMesh,-1,i };
        }
    }
    Report {}
}

fn check_source(b: const Binding&, posed: const Mesh&) -> Report {
    if b.pins.len == 0 || posed.positions.len != b.source_count || posed.faces != b.source_faces {
        return Report { Status.BadMesh };
    }
    check(posed)
}

fn bind(out: Binding&, source: const Mesh&, detailed: const Mesh&,
        paint: const Paint[:] = [], settings: Settings = Settings {}) -> Report {
    let n = detailed.positions.len;
    if settings.iterations < 0 || settings.iterations > 128 || !mesh_positive(settings.max_distance) ||
       !(settings.clearance >= 0 && settings.clearance <= settings.max_distance) ||
       (paint.len > 0 && paint.len != n) { return Report { Status.BadPaint }; }
    let input = check(source);
    if input.status != Status.Ok { return input; }
    let output = check(detailed);
    if output.status != Status.Ok { return output; }
    if asset::check_mesh(detailed,asset::whole_mesh(detailed)).len > 0 { return Report { Status.BadMesh }; }
    var tree = Tree {};
    layer::build(tree,source.positions[..],source.faces[..]);
    var facets: Facet[>..] = [];
    for f,i in source.faces { facets.push(Facet { f,0,i as i32,float3_0 }); }
    var unique = dictionary<VertexKey,i32> {};
    var pins: Pin[>..] = [];
    var vertices: i32[>..] = [];
    var starts: float3[>..] = [];
    var report = Report {};
    for p,i in detailed.positions {
        let map = if paint.len == 0 { Paint {} } else { paint[i] };
        if !(map.slide >= 0 && map.slide <= 1) || !is_finite(map.reach) || map.reach < 0 {
            return Report { Status.BadPaint,i };
        }
        let id = unique.get_or_insert(VertexKey { p },i as i32);
        vertices.push(id);
        if i != id {
            if map != pins[id].paint { return Report { Status.Seam,i }; }
            let copy = pins[id];
            pins.push(copy);
            starts.push(copy.rest.origin);
            continue;
        }
        let point = weights::nearest(source,tree,facets[..],1.0,rig::pin_vector(p));
        if point.face < 0 || point.squared > (settings.max_distance as f64)*settings.max_distance {
            return Report { Status.TooFar,i,point.face };
        }
        let face = point.face as i32;
        let w = v(point.bary.x as f32,point.bary.y as f32,point.bary.z as f32);
        let frame = basis(source,face,w);
        let offset = local(frame,p-frame.origin);
        if offset.z < settings.clearance-0.000001 { return Report { Status.Crossing,i,face }; }
        if i == 0 || offset.z < report.min_clearance { report.min_clearance = offset.z; }
        pins.push(Pin { face,w,offset,frame,map });
        starts.push(frame.origin);
    }
    if settings.crossings {
        let i,f = layer::crossing(tree,starts[..],detailed.positions[..]);
        if i >= 0 { return Report { Status.Crossing,i,f }; }
    }
    var edges: Edge[>..] = [];
    for f in detailed.faces {
        let ids = [f.x,f.y,f.z];
        for i in 3 {
            let a = vertices[ids[i]];
            let b = vertices[ids[(i+1)%3]];
            if pins[a].paint.slide > 0 || pins[b].paint.slide > 0 {
                edges.push(Edge { a,b,distance(detailed.positions[a],detailed.positions[b]) });
            }
        }
    }
    out.pins.clear();
    out.pins.append(pins);
    out.source_faces.clear();
    out.source_faces.append(source.faces);
    out.source_count = source.positions.len;
    out.positions.clear();
    out.positions.append(detailed.positions);
    out.normals.clear();
    out.normals.append(detailed.normals);
    out.uvs.clear();
    out.uvs.append(detailed.uvs);
    out.uvs1.clear();
    out.colors.clear();
    out.uvs1.append(detailed.uvs1);
    out.colors.append(detailed.colors);
    out.faces.clear();
    out.faces.append(detailed.faces);
    out.vertices.clear();
    out.vertices.append(vertices);
    layer::groups(out.groups,detailed);
    out.edges.clear();
    out.edges.append(edges);
    out.settings = settings;
    report
}

fn bytes(b: const Binding&) -> i64 {
    bytes_of(b.pins[..]).len + bytes_of(b.source_faces[..]).len + bytes_of(b.positions[..]).len +
    bytes_of(b.normals[..]).len + bytes_of(b.uvs[..]).len + bytes_of(b.uvs1[..]).len + bytes_of(b.colors[..]).len +
    bytes_of(b.faces[..]).len + bytes_of(b.vertices[..]).len + bytes_of(b.groups[..]).len +
    bytes_of(b.edges[..]).len
}
