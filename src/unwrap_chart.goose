// Geometric triangle adjacency and corner ownership across uncut edges.
namespace unwrap;
import .solidify;
import .format_path;
import dictionary;

struct Settings {
    width: i64 = 512,
    height: i64 = 512,
    density: f64 = 64,      // pixels per mesh unit
    gutter: i64 = 4,        // total clear width between islands
    angle: f64 = 60,        // split when neighboring face normals differ by more degrees
    distortion: f64 = 1.35, // maximum linear scale or its reciprocal
    target: u8 = 1,
    replace: bool = false,
    rotate: bool = true,    // allow quarter turns during packing
}

struct Seam { a: i32, b: i32 } // source vertex indices

struct Chart {
    first: i64,             // seed face in source order
    faces: i64,
    area: f64,              // mesh units squared
    extent: double2,        // pre-rotation size in pixels
    distortion: f64,
    origin: double2 = double2_0,
    rotated: bool = false,
}

root struct Layout {
    charts: Chart[>..] = [],
    island: i32[>..] = [], // face -> chart
    source: i32[>..] = [], // output vertex -> original
    failed_face: i64 = -1,
    failed_chart: i64 = -1,
    peak: f64 = 1,
}

root struct Graph {
    source: i32[>..] = [],
    twin: i32[>..] = [],
    point: i32[>..] = [],
    local: i32[>..] = [],
    flat: double2[>..] = [],
}

fn next(i: i32) -> i32 { if i%3 == 2 { i-2 } else { i+1 } }
fn edge(a: i32,b: i32) -> i64 { ((min(a,b) as i64)<<32)|max(a,b) }

fn root_of(parent: i32[:], var i: i32) -> i32 {
    while i != parent[i] {
        parent[i] = parent[parent[i]];
        i = parent[i];
    }
    return i;
}

fn join(parent: i32[:], a: i32, b: i32) {
    let i = root_of(parent,a);
    let j = root_of(parent,b);
    parent[max(i,j)] = min(i,j);
}

fn connect(g: Graph&, mesh: const Mesh&, seams: const Seam[:], cfg: Settings, out: Layout&) -> const u8[:] {
    let n = mesh.positions.len;
    if n > 2147483647 || mesh.faces.len > 1<<29 { return "mesh exceeds unwrap index limit"; }
    let error = asset::check_mesh(mesh,asset::whole_mesh(mesh));
    if error != "" { return error; }
    var normals: double3[>..] = [];
    for f,i in mesh.faces {
        let a = shell::wide(mesh.positions[f.x]);
        let ab = shell::wide(mesh.positions[f.y])-a;
        let ac = shell::wide(mesh.positions[f.z])-a;
        let normal = cross(ab,ac);
        if length_sq(normal) == 0 {
            out.failed_face = i;
            return "cannot unwrap degenerate triangle";
        }
        normals.push(normalize(normal));
        g.source.append([f.x,f.y,f.z]);
    }
    // Existing UV and normal seams often split vertex indices. Work on
    // welded positions for topology only and retain the original sources.
    var ids: i32[>..] = [];
    var points: shell::Point[>..] = [];
    points.resize(n,shell::Point {});
    if shell::topology(mesh,ids,points) != "" { return "unwrap needs manifold triangles with consistent winding"; }
    var edges = dictionary<i64,i32> {};
    for v,i in g.source {
        let a = i as i32;
        let other = get_or_insert(edges,edge(ids[v],ids[g.source[next(a)]]),a);
        g.point.push(a);
        g.twin.push(-1);
        if a != other { g.twin[a] = other; g.twin[other] = a; }
    }
    for seam in seams {
        if seam.a < 0 || seam.a >= n || seam.b < 0 || seam.b >= n { return "invalid seam indices"; }
        let a = get_or_insert(edges,edge(ids[seam.a],ids[seam.b]),-1);
        if a < 0 { return "seam must follow a mesh edge"; }
        let b = g.twin[a];
        if b >= 0 { g.twin[b] = -1; g.twin[a] = -1; }
    }
    let threshold = trig::cos(cfg.angle*PI/180);
    for b,i in g.twin {
        let a = i as i32;
        if b < a { continue; }
        if dot(normals[a/3],normals[b/3]) < threshold-1e-12 {
            g.twin[a] = -1;
            g.twin[b] = -1;
            continue;
        }
        join(g.point,a,next(b));
        join(g.point,b,next(a));
    }
    for i in g.point.len { g.point[i] = root_of(g.point,i as i32); }
    g.local.resize(g.point.len,-1);
    g.flat.resize(g.point.len,double2_0);
    out.island.resize(mesh.faces.len,-1);
    return "";
}

// Each oriented triangle has intrinsic coordinates (0,0), (e,0), (x,y).
struct Triangle { a: i32, b: i32, c: i32, e: f64, x: f64, y: f64, face: i64 }

struct Vertex {
    uv: double2 = double2_0,
    known: bool = false,
    boundary: bool = false,
    pin: bool = false,
    diagonal: f64 = 0,
    residual: double2 = double2_0,
    direction: double2 = double2_0,
    product: double2 = double2_0,
}

fn turn(p: double2) -> double2 { double2 { -p.y,p.x } }
fn det(a: double2,b: double2) -> f64 { a.x*b.y-a.y*b.x }

// Multiply by the sparse least-squares conformal matrix without forming it.
// Each triangle contributes |e*(C-A) - (x+i*y)*(B-A)|² / (e*y).
fn multiply(points: Vertex[:], triangles: const Triangle[:], initial: bool) {
    for &p in points { p.product = double2_0; }
    for &t in triangles {
        let a .= points[t.a];
        let b .= points[t.b];
        let c .= points[t.c];
        let u = b.direction-a.direction;
        let w = c.direction-a.direction;
        let d = 1/(t.e*t.y);
        let r = (w*t.e-u*t.x-turn(u)*t.y)*d;
        let rb = turn(r)*t.y-r*t.x;
        let rc = r*t.e;
        b.product += rb;
        c.product += rc;
        a.product -= rb+rc;
        if initial {
            a.diagonal += ((t.x-t.e)*(t.x-t.e)+t.y*t.y)*d;
            b.diagonal += (t.x*t.x+t.y*t.y)*d;
            c.diagonal += t.e*t.e*d;
        }
    }
}

fn farthest(points: const Vertex[:], from: double2) -> i64 {
    var index: i64 = -1;
    var best: f64 = -1;
    for &p,i in points {
        if !p.boundary { continue; }
        let d = length_sq(p.uv-from);
        if d > best { best = d; index = i; }
    }
    return index;
}

// Two pins remove translation, scale and rotation. Use an intrinsic unfolding
// as the initial guess, then preconditioned conjugate gradients for curvature.
fn solve(points: Vertex[:], triangles: const Triangle[:]) -> bool {
    let a = farthest(points,double2_0);
    if a < 0 { return false; }
    let b = farthest(points,points[a].uv);
    if a == b { return false; }
    points[a].pin = true;
    points[b].pin = true;
    for &p in points { p.direction = p.uv; }
    multiply(points,triangles,true);
    var norm: f64 = 0;
    for &p in points {
        if p.pin { p.direction = double2_0; continue; }
        p.residual = -p.product;
        p.direction = p.residual/p.diagonal;
        norm += dot(p.direction,p.residual);
    }
    let tolerance = norm*1e-20;
    for iteration in min(1024,points.len*2+16) {
        if norm <= tolerance { return true; }
        multiply(points,triangles,false);
        var denom: f64 = 0;
        for &p in points { denom += dot(p.direction,p.product); }
        if !(denom > 0) { return false; }
        let alpha = norm/denom;
        var updated: f64 = 0;
        for &p in points {
            if p.pin { continue; }
            p.uv += p.direction*alpha;
            p.residual -= p.product*alpha;
            updated += length_sq(p.residual)/p.diagonal;
        }
        for &p in points {
            if !p.pin { p.direction = p.residual/p.diagonal+p.direction*(updated/norm); }
        }
        norm = updated;
    }
    return norm <= tolerance;
}

fn unfold(g: Graph&, m: const Mesh&, out: Layout&, start: i64,
          points: Vertex[>..]&, triangles: Triangle[>..]&) -> const u8[:] {
    let chart = out.charts.len as i32;
    var queue: i32[>..] = [];
    queue.push((start*3) as i32);
    out.island[start] = chart;
    var curved = false;
    var boundary = false;
    var k: i64 = 0;
    while k < queue.len {
        let a = queue[k];
        let b = next(a);
        let c = next(b);
        k++;
        for i in [a,b,c] {
            let root = g.point[i];
            if g.local[root] < 0 {
                g.local[root] = points.len as i32;
                points.push(Vertex {});
            }
            g.local[i] = g.local[root];
            let j = g.twin[i];
            if j < 0 {
                boundary = true;
                points[g.local[i]].boundary = true;
            } else if out.island[j/3] < 0 {
                out.island[j/3] = chart;
                queue.push(j);
            }
        }
        let origin = shell::wide(m.positions[g.source[a]]);
        let ab = shell::wide(m.positions[g.source[b]])-origin;
        let ac = shell::wide(m.positions[g.source[c]])-origin;
        let e = length(ab);
        let x = dot(ab,ac)/e;
        let y = length(cross(ab,ac))/e;
        let t = Triangle { g.local[a],g.local[b],g.local[c],e,x,y,a/3 };
        triangles.push(t);
        if k == 1 {
            points[t.a].known = true;
            points[t.b].known = true;
            points[t.b].uv = double2 { e,0 };
        }
        let u = (points[t.b].uv-points[t.a].uv)/e;
        let uv = points[t.a].uv+u*x+turn(u)*y;
        if points[t.c].known {
            if length_sq(points[t.c].uv-uv) > 1e-20*(e*e+x*x+y*y) { curved = true; }
        } else {
            points[t.c].known = true;
            points[t.c].uv = uv;
        }
    }
    if !boundary { return "closed UV chart needs a seam or a smaller split angle"; }
    if curved && !solve(points,triangles) { return "UV solve failed to converge, add seams"; }
    return "";
}
