// A flat bounding volume hierarchy for shadow and indirect rays. Splits use
// binned surface area costs. Each node stores the first index past its entire
// subtree, so traversal needs neither recursion nor a per-ray stack.
import .world;

struct Bounds {
    lo: float3 = float3 { 1.0e30, 1.0e30, 1.0e30 },
    hi: float3 = float3 { -1.0e30, -1.0e30, -1.0e30 },
}
struct Bin { box: Bounds = Bounds {}, count: i64 = 0 }
struct Primitive { box: Bounds, center: float3, id: i32 }
struct Triangle { p: float3, e1: float3, e2: float3, id: i32 }
struct Node { lo: float3, skip: i32, hi: float3, first: i32, end: i32 }

root struct Tree {
    nodes: Node[>..] = [],
    triangles: Triangle[>..] = [],
}

fn min3(a: float3, b: float3) -> float3 { v(min(a.x,b.x), min(a.y,b.y), min(a.z,b.z)) }
fn max3(a: float3, b: float3) -> float3 { v(max(a.x,b.x), max(a.y,b.y), max(a.z,b.z)) }
fn combine(a: Bounds, b: Bounds) -> Bounds { Bounds { min3(a.lo,b.lo), max3(a.hi,b.hi) } }
fn area_cost(b: Bounds) -> f32 {
    let d = b.hi - b.lo;
    if d.x < 0.0 { return 0.0; }
    d.x * d.y + d.x * d.z + d.y * d.z
}
fn coordinate(p: float3, k: i64) -> f32 { if k == 0 { p.x } else if k == 1 { p.y } else { p.z } }

fn bucket(p: float3, axis: i64, base: f32, scale: f32) -> i64 {
    min(11, max(0, ((coordinate(p, axis) - base) * scale) as i64))
}

fn partition(parts: Primitive[:], box: Bounds, centers: Bounds) -> i64 {
    var best = area_cost(box) * (parts.len - 1);
    var axis = -1;
    var cut = 0;
    var base: f32 = 0.0;
    var scale: f32 = 0.0;
    for k in 3 {
        let start = coordinate(centers.lo, k);
        let width = coordinate(centers.hi, k) - start;
        if width < 1.0e-15 { continue; }
        let step = 12.0 / width;
        var bins = [Bin {}; 12];
        for &p in parts {
            let b .= bins[bucket(p.center, k, start, step)];
            b.box = combine(b.box, p.box);
            b.count += 1;
        }
        var cost: f32[11] = [0.0; 11];
        var left = Bounds {};
        var n = 0;
        for i in 11 {
            left = combine(left, bins[i].box);
            n += bins[i].count;
            cost[i] = area_cost(left) * n;
        }
        var right = Bounds {};
        n = 0;
        for i in 11 {
            let j = 11 - i;
            right = combine(right, bins[j].box);
            n += bins[j].count;
            let value = cost[j-1] + area_cost(right) * n;
            if n > 0 && n < parts.len && value < best {
                best = value;
                axis = k;
                cut = j;
                base = start;
                scale = step;
            }
        }
    }
    if axis < 0 { return 0; }
    var i = 0;
    var j = parts.len;
    while i < j {
        if bucket(parts[i].center, axis, base, scale) < cut {
            i += 1;
        } else {
            j -= 1;
            swap(parts[i], parts[j]);
        }
    }
    return i;
}

recursive fn build_branch(tree: Tree&, w: const World&, parts: Primitive[:], level: i64) {
    var box = Bounds {};
    var centers = Bounds {};
    for &p in parts {
        box = combine(box, p.box);
        centers.lo = min3(centers.lo, p.center);
        centers.hi = max3(centers.hi, p.center);
    }
    let padding = max3(rgb(1.0e-6), max3(-box.lo, box.hi) * 0.000001);
    let at = tree.nodes.len;
    let first = tree.triangles.len as i32;
    tree.nodes.push(Node { box.lo - padding, 0, box.hi + padding, first, first });
    var split = 0;
    if parts.len > 4 && level < 48 { split = partition(parts, box, centers); }
    if split > 0 && split < parts.len {
        build_branch(tree, w, parts[..split], level+1);
        build_branch(tree, w, parts[split..], level+1);
    } else {
        for &p in parts {
            let f = w.facets[p.id].idx;
            let a = w.vertices[f.x].p;
            tree.triangles.push(Triangle { a, w.vertices[f.y].p - a, w.vertices[f.z].p - a, p.id });
        }
        tree.nodes[at].end = tree.triangles.len as i32;
    }
    tree.nodes[at].skip = tree.nodes.len as i32;
}

fn build_tree(tree: Tree&, w: const World&) {
    tree.nodes.clear();
    tree.triangles.clear();
    if w.facets.len == 0 { return; }
    var parts: Primitive[>..] = [];
    for &f, i in w.facets {
        let a = w.vertices[f.idx.x].p;
        let b = w.vertices[f.idx.y].p;
        let c = w.vertices[f.idx.z].p;
        let box = Bounds { min3(min3(a, b), c), max3(max3(a, b), c) };
        parts.push(Primitive { box, (box.lo + box.hi) * 0.5, i as i32 });
    }
    build_branch(tree, w, parts, 0);
}

struct Hit {
    id: i32 = -1,
    t: f32 = 1.0e30,
    u: f32 = 0.0,
    v: f32 = 0.0,
}

inline fn reciprocal(d: f32) -> f32 {
    if abs(d) < 1.0e-30 { 1.0e30 } else { 1.0 / d }
}

// Möller-Trumbore with two-sided triangles. Ignore the originating facet
// for visibility to avoid self-intersection at grazing angles.
fn trace(tree: const Tree&, origin: float3, dir: float3, limit: f32,
         ignore: i32, any_hit: bool) -> Hit {
    let inv = v(reciprocal(dir.x), reciprocal(dir.y), reciprocal(dir.z));
    var hit = Hit { t: limit };
    var i = 0;
    while i < tree.nodes.len {
        let node .= tree.nodes[i];
        let tx = (node.lo.x - origin.x) * inv.x;
        let ux = (node.hi.x - origin.x) * inv.x;
        let ty = (node.lo.y - origin.y) * inv.y;
        let uy = (node.hi.y - origin.y) * inv.y;
        let tz = (node.lo.z - origin.z) * inv.z;
        let uz = (node.hi.z - origin.z) * inv.z;
        let near = max(max(min(tx,ux), min(ty,uy)), max(min(tz,uz), 0.0));
        let far = min(min(max(tx,ux), max(ty,uy)), min(max(tz,uz), hit.t));
        if far < near { i = node.skip; continue; }
        i += 1;
        for j in node.first..node.end {
            let tri .= tree.triangles[j];
            if tri.id == ignore { continue; }
            let p = cross(dir, tri.e2);
            let d = dot(p, tri.e1);
            if abs(d) < 1.0e-20 { continue; }
            let r = 1.0 / d;
            let a = origin - tri.p;
            let u = dot(a, p) * r;
            if u < 0.0 || u > 1.0 { continue; }
            let q = cross(a, tri.e1);
            let b = dot(dir, q) * r;
            if b < 0.0 || b + u > 1.0 { continue; }
            let t = dot(tri.e2, q) * r;
            if t > 1.0e-6 && t < hit.t {
                hit = Hit { tri.id, t, u, b };
                if any_hit { return hit; }
            }
        }
    }
    return hit;
}
