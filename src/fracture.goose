// Bounded Voronoi fracture. Each interface is clipped and triangulated
// once. Its two owners use the same vertices and opposite winding.
namespace fracture;
import .mesh;

struct Piece {
    center: float3, // uniform-density mass center, relative to the block
    volume: f32,
    radius: f32,    // sphere about the center that fits inside all faces
}

enum Surface { All, Outer, Cut }

struct Face {
    owner: i64,
    neighbor: i64, // -1 for a wall of the original box
    normal: double3,
    first: i64,
    count: i64,
}

root struct Block {
    pieces: Piece[>..] = [],
    scale: f64 = 1.0,
    points: double3[>..] = [],
    corners: i64[>..] = [],
    faces: Face[>..] = [],
}

fn wide(a: float3) -> double3 { double3 { a.x, a.y, a.z } }
fn narrow(a: double3) -> float3 { v(a.x as f32, a.y as f32, a.z as f32) }

struct Plane { center: double3, normal: double3, neighbor: i64 }

fn tangent(n: double3) -> double3 {
    let up = if abs(n.y) < 0.9 { double3 { 0,1,0 } } else { double3 { 1,0,0 } };
    normalize(cross(up, n))
}

// Planes use unit normals and coordinates relative to the longest side.
// Snapping distances near zero handles sites on aligned grids, where many
// bisectors meet at one corner or along an edge.
fn side(p: double3, plane: Plane) -> f64 {
    let d = dot(p - plane.center, plane.normal);
    if abs(d) <= 1e-12 { 0.0 } else { d }
}

fn clip(poly: double3[>..]&, tmp: double3[>..]&, plane: Plane) {
    var a = poly[poly.len - 1];
    var da = side(a, plane);
    tmp.clear();
    for b in poly {
        let db = side(b, plane);
        if (da < 0.0 && db > 0.0) || (da > 0.0 && db < 0.0) {
            tmp.push(lerp(a, b, da / (da - db)));
        }
        if db <= 0.0 { tmp.push(b); }
        a = b;
        da = db;
    }
    poly.clear();
    poly.append(tmp);
}

// Adjacent polygons reach a corner by different clipping paths. Give
// that corner one position before converting to local f32 mesh coordinates.
fn weld(b: Block&, p: double3) -> i64 {
    for q, i in b.points {
        if length_sq(p - q) < 1e-18 { return i; }
    }
    b.points.push(p);
    return b.points.len - 1;
}

fn polygon(b: Block&, owner: i64, planes: const Plane[:], index: i64,
           poly: double3[>..]&, tmp: double3[>..]&) {
    let plane = planes[index];
    let u = tangent(plane.normal) * 2.0;
    let h = cross(plane.normal, u);
    let p = plane.center;
    // The box diagonal is at most sqrt(3). A square of half-width 2
    // around any point inside therefore covers the entire section.
    poly.clear();
    poly.push(p - u - h);
    poly.push(p + u - h);
    poly.push(p + u + h);
    poly.push(p - u + h);
    for other, i in planes {
        if i == index { continue; }
        clip(poly, tmp, other);
        if poly.len < 3 { return; }
    }
    let first = b.corners.len;
    for x in poly {
        let id = weld(b, x);
        if b.corners.len == first || b.corners[b.corners.len - 1] != id {
            b.corners.push(id);
        }
    }
    if b.corners[first] == b.corners[b.corners.len - 1] { b.corners.pop(); }
    let count = b.corners.len - first;
    if count < 3 { b.corners.resize(first); return; }
    b.faces.push(Face { owner, plane.neighbor, plane.normal, first, count });
}

fn partition(b: Block&, half: double3, sites: const double3[:]) {
    var planes: Plane[>..] = [];
    let axes = [double3 { 1,0,0 }, double3 { 0,1,0 }, double3 { 0,0,1 }];
    for n in axes {
        planes.push(Plane { n * half, n, -1 });
        planes.push(Plane { -n * half, -n, -1 });
    }
    var poly: double3[>..] = [];
    var tmp: double3[>..] = [];
    for a, i in sites {
        planes.resize(6);
        for c, j in sites {
            if i != j { planes.push(Plane { (a + c) * 0.5, normalize(c - a), j }); }
        }
        for plane, k in planes {
            if plane.neighbor < 0 || plane.neighbor > i {
                polygon(b, i, planes, k, poly, tmp);
            }
        }
    }
}

// As each convex cell closes, every directed boundary edge must cancel
// exactly against the reverse edge of its adjacent polygon.
struct Edge { a: i64, b: i64 }
fn edge(open: Edge[>..]&, a: i64, b: i64) {
    for e, i in open {
        if e.a == b && e.b == a {
            open[i] = open[open.len - 1];
            open.pop();
            return;
        }
    }
    open.push(Edge { a,b });
}

fn local(b: const Block&, id: i64, center: float3) -> float3 {
    narrow(b.points[id] * b.scale - wide(center))
}

fn properties(b: Block&, site: double3, id: i64) -> bool {
    var moment = double3_0;
    var total: f64 = 0.0;
    var open: Edge[>..] = [];
    // Tetrahedra use the site as an interior reference to avoid cancellation
    // in small cells far from the origin. A boundary site is valid too.
    for f in b.faces {
        if f.owner != id && f.neighbor != id { continue; }
        let sign: f64 = if f.owner == id { 1.0 } else { -1.0 };
        let ids = b.corners[f.first..f.first + f.count];
        let a = b.points[ids[0]] - site;
        for k, i in ids {
            let prev = ids[(i + f.count - 1) % f.count];
            if f.owner == id { edge(open, prev, k); } else { edge(open, k, prev); }
            if i < 2 { continue; }
            let p = b.points[prev] - site;
            let q = b.points[k] - site;
            let weight = sign * dot(a, cross(p, q));
            total += weight;
            moment += (a + p + q) * weight;
        }
    }
    if open.len != 0 || total <= 0.0 { return false; }
    let center = narrow((site + moment / (4.0 * total)) * b.scale);
    let volume = (total / 6.0 * b.scale * b.scale * b.scale) as f32;
    var radius = b.scale;
    for f in b.faces {
        if f.owner != id && f.neighbor != id { continue; }
        let ids = b.corners[f.first..f.first + f.count];
        let a = local(b, ids[0], center);
        let d = dot(wide(a), f.normal);
        radius = min(radius, if f.owner == id { d } else { -d });
        // Reject triangle slivers lost in the final conversion to f32.
        for k in 2..f.count {
            let p = local(b, ids[k - 1], center);
            let q = local(b, ids[k], center);
            if dot(cross(p - a, q - a), narrow(f.normal)) <= 0.0 { return false; }
        }
    }
    if radius <= 0.0 || volume <= 0.0 { return false; }
    b.pieces.push(Piece { center, volume, radius as f32 });
    return true;
}

// Full dimensions, centered on the origin. Piece i belongs to sites[i].
// On failure leave the previous block intact.
fn voronoi(dst: Block&, size: float3, sites: const float3[:]) -> const u8[:] {
    if sites.len < 1 || sites.len > 128 { return "fracture needs 1 to 128 sites"; }
    let extent = max(size.x, max(size.y, size.z));
    if !mesh_finite(size) || extent < 1e-6 || extent > 1e6
        || min(size.x, min(size.y, size.z)) < extent * 1e-5 {
        return "invalid or excessively thin fracture block";
    }
    var b = Block { scale: extent };
    let half = wide(size) / (2.0 * b.scale);
    var points: double3[>..] = [];
    for s in sites {
        let p = wide(s) / b.scale;
        if !mesh_finite(s) || abs(p.x) > half.x || abs(p.y) > half.y || abs(p.z) > half.z {
            return "fracture site outside the block";
        }
        for q in points {
            if length_sq(p - q) < 1e-10 { return "fracture sites too close together"; }
        }
        points.push(p);
    }
    partition(b, half, points);
    for p, i in points {
        if !properties(b, p, i) { return "unresolved fracture edge, move the sites farther apart"; }
    }
    dst.scale = b.scale;
    dst.pieces.clear();
    dst.pieces.append(b.pieces);
    dst.points.clear();
    dst.points.append(b.points);
    dst.corners.clear();
    dst.corners.append(b.corners);
    dst.faces.clear();
    dst.faces.append(b.faces);
    return "";
}

// Append flat-shaded geometry centered at the piece's mass center. Each
// face has its own UV chart. A buried piece can have no outer surface.
fn mesh(m: Mesh&, b: const Block&, id: i64, part: Surface = Surface.All) -> bool {
    if id < 0 || id >= b.pieces.len { return false; }
    let start = m.faces.len;
    let center = b.pieces[id].center;
    for f in b.faces {
        if f.owner != id && f.neighbor != id { continue; }
        if (part == Surface.Outer && f.neighbor >= 0) || (part == Surface.Cut && f.neighbor < 0) {
            continue;
        }
        let n = if f.owner == id { f.normal } else { -f.normal };
        let u = tangent(n);
        let h = cross(n, u);
        let base = m.positions.len;
        for index in b.corners[f.first..f.first + f.count] {
            let p = b.points[index];
            let uv = float2 { (0.5 + 0.5 * dot(p, u)) as f32, (0.5 + 0.5 * dot(p, h)) as f32 };
            mesh_vertex(m, local(b, index, center), narrow(n), uv);
        }
        for k in 2..f.count {
            if f.owner == id { mesh_face(m, base, base + k - 1, base + k); }
            else { mesh_face(m, base, base + k, base + k - 1); }
        }
    }
    return m.faces.len > start;
}
