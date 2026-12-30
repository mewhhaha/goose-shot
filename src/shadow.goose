// Exact visibility from a fixed point light. Index the angular extent of
// each triangle once. A query tests only triangles in its cell, at the
// actual receiver position. No shadow depth is sampled or interpolated.
import .accel;

fn shadow_coefficients(c: double3) -> float3 {
    float3 { c.x as! f32, c.y as! f32, c.z as! f32 }
}

struct Blocker {
    face: i32,
    plane: float3,
    u: float3,
    v: float3,
}

// A face with just a handful of possible occluders can test them
// directly. Larger or incomplete lists fall back to the angular grid.
struct Occluders { indices: i32[..4] = [] }

root struct ShadowGrid {
    local: Occluders[>..] = [],
    origin: float3 = float3_0,
    size: i64 = 0,
    sx: f32 = 0.0, sz: f32 = 0.0,
    tx: f32 = 0.0, tz: f32 = 0.0,
    // If the whole scene is on one side of the light, tightly fit the
    // shadow grid to the angular extent of the possible occluders.
    planar: bool = false,
    begin: i32[>..] = [],
    list: i32[>..] = [],
    blockers: Blocker[>..] = [],
    wide: i32[>..] = [],
    far: f32[>..] = [],
    unoccluded: bool[>..] = [],
}

struct Coverage { begin: i64, end: i64, index: i32, near: f32 }

// A cell touched by a light-space triangle must be considered, even if
// only its corner is covered. A cell completely inside supplies a safe
// upper bound on the distance to the first blocker for every ray in it.
fn add_spans(cells: Coverage[>..]&, grid: ShadowGrid&, index: i32, near: f32, far: f32,
             var a: float2, var b: float2, var c: float2) {
    if a.y > b.y { swap(a,b); }
    if b.y > c.y { swap(b,c); }
    if a.y > b.y { swap(a,b); }
    let n = grid.size;
    let ac = (c.x-a.x) / max(c.y-a.y,1.0e-20);
    let ab = (b.x-a.x) / max(b.y-a.y,1.0e-20);
    let bc = (c.x-b.x) / max(c.y-b.y,1.0e-20);
    // Bound the integral values before small_index. The endpoint
    // of a half-open interval may itself be n.
    let limit: f32 = n;
    let top = small_index(floor(clamp(a.y-0.001,0.0,limit-1.0)));
    let bot = small_index(floor(clamp(c.y+0.001,0.0,limit-1.0)));
    for row in top..bot+1 {
        let y: f32 = row;
        let y0 = max(y, a.y);
        let y1 = min(y+1.0, c.y);
        let x0 = a.x + (y0-a.y)*ac;
        let x1 = a.x + (y1-a.y)*ac;
        let x2 = if y0 <= b.y { a.x + (y0-a.y)*ab } else { b.x + (y0-b.y)*bc };
        let x3 = if y1 < b.y { a.x + (y1-a.y)*ab } else { b.x + (y1-b.y)*bc };
        var l = min(min(x0,x2),min(x1,x3));
        var r = max(max(x0,x2),max(x1,x3));
        if y0 <= b.y && y1 >= b.y { l = min(l,b.x); r = max(r,b.x); }
        if y0 > y1 || c.y-a.y < 0.00001 {
            l = min(a.x,min(b.x,c.x));
            r = max(a.x,max(b.x,c.x));
        }
        let start = row*n + small_index(floor(clamp(l-0.001,0.0,limit-1.0)));
        let stop = row*n + small_index(floor(clamp(r+0.001,0.0,limit-1.0)))+1;
        cells.push(Coverage {start, stop, index, near});
        if y0 <= y && y1 >= y+1.0 {
            let xl = max(min(x0,x2),min(x1,x3));
            let xr = min(max(x0,x2),max(x1,x3));
            let inner = row*n + small_index(clamp(ceil(xl+0.001),0.0,limit));
            let last = row*n + small_index(clamp(floor(xr-0.001),0.0,limit));
            if inner < last {
                for &q in grid.far[inner..last] { q = min(q,far); }
            }
        }
    }
}

// A monotone remapping of perspective slopes. It puts a hemisphere in a
// bounded square, including receivers exactly on the horizon.
inline fn bin_coord(x: f32, z: f32, n: i64) -> i64 {
    let k: f32 = n;
    min(n-1, (k * 0.5 * (1.0 + x / max(z + abs(x), 1.0e-30))) as! i64)
}

fn shadow_grid(grid: ShadowGrid&, w: const World&, origin: float3, n: i64,
               check_faces: bool = true) {
    assert(n >= 2 && n <= 2048);
    grid.origin = origin;
    grid.local.clear();
    grid.unoccluded.clear();
    grid.unoccluded.resize(w.facets.len,false);
    grid.size = n;
    grid.begin.clear();
    grid.list.clear();
    grid.blockers.clear();
    grid.wide.clear();
    grid.far.clear();

    var cells: Coverage[>..] = [];
    var box = Bounds {};
    for &p in w.vertices {
        box.lo = min3(box.lo, p.p - origin);
        box.hi = max3(box.hi, p.p - origin);
    }
    grid.planar = box.hi.y < -0.00001 || box.lo.y > 0.00001;
    var xmin: f32 = 1.0e30;
    var zmin: f32 = 1.0e30;
    var xmax: f32 = -1.0e30;
    var zmax: f32 = -1.0e30;
    for &f, id in w.facets {
        let a = w.vertices[f.idx.x].p - origin;
        let b = w.vertices[f.idx.y].p - origin;
        let c = w.vertices[f.idx.z].p - origin;
        let dist = dot(f.normal, a);
        if abs(dist) < 1.0e-8 { continue; }
        let plane = f.normal / dist;
        // A supporting plane at the far side of the scene cannot shadow
        // anything. This also keeps large floor polygons out of the index.
        let extreme = max3(plane * box.lo, plane * box.hi);
        if extreme.x + extreme.y + extreme.z <= 1.000001 { continue; }
        // In the basis (a, b-a, c-a), a ray d hits the triangle before
        // the receiver if its first coordinate exceeds 1 and its other
        // two are positive and sum to at most the first.
        // Near a shared edge these coordinates almost cancel. Compute
        // the inverse basis in double precision, then round it just once
        // to keep the per-ray test and its memory footprint small.
        let va = double3 { a.x, a.y, a.z };
        let e = double3 { b.x, b.y, b.z } - va;
        let h = double3 { c.x, c.y, c.z } - va;
        let det = dot(va, cross(e,h));
        if abs(det) < 1.0e-25 { continue; }
        let u = shadow_coefficients(cross(h,va)/det);
        let v = shadow_coefficients(cross(va,e)/det);
        grid.blockers.push(Blocker { id as i32, plane, u, v });
        if grid.planar {
            for p in [a, b, c] {
                let x = p.x / p.y;
                let z = p.z / p.y;
                xmin = min(xmin, x);
                xmax = max(xmax, x);
                zmin = min(zmin, z);
                zmax = max(zmax, z);
            }
        }
    }
    if grid.blockers.len == 0 {
        for &lit in grid.unoccluded { lit = true; }
        return;
    }
    if grid.planar {
        grid.sx = (n-1) / max(0.00001, xmax-xmin);
        grid.sz = (n-1) / max(0.00001, zmax-zmin);
        grid.tx = 0.5 - grid.sx*xmin;
        grid.tz = 0.5 - grid.sz*zmin;
    }
    grid.begin.resize((if grid.planar { n*n } else { 2*n*n }) + 1, 0);
    grid.far.resize(grid.begin.len, 1.0e30);
    for &blocker, k in grid.blockers {
        // Dense overlap or a light inside the mesh can make the angular
        // index expensive. Let prepare() use the scene BVH in that case.
        if cells.len > 2000000 || grid.wide.len > 16 { grid.size = 0; return; }
        let index = k as i32;
        let f = w.facets[blocker.face].idx;
        let a = w.vertices[f.x].p - origin;
        let b = w.vertices[f.y].p - origin;
        let c = w.vertices[f.z].p - origin;
        let lo = min(a.y, min(b.y, c.y));
        let hi = max(a.y, max(b.y, c.y));
        if lo <= 0.0 && hi >= 0.0 {
            grid.wide.push(index);
            continue;
        }
        if grid.planar {
            let p = float2 { grid.sx*(a.x/a.y)+grid.tx, grid.sz*(a.z/a.y)+grid.tz };
            let q = float2 { grid.sx*(b.x/b.y)+grid.tx, grid.sz*(b.z/b.y)+grid.tz };
            let r = float2 { grid.sx*(c.x/c.y)+grid.tx, grid.sz*(c.z/c.y)+grid.tz };
            add_spans(cells,grid,index,min(abs(lo),abs(hi)),max(abs(lo),abs(hi)),p,q,r);
            continue;
        }
        let offset = if hi < 0.0 { n } else { 0 };
        let ax = bin_coord(a.x, abs(a.y), n);
        let bx = bin_coord(b.x, abs(b.y), n);
        let cx = bin_coord(c.x, abs(c.y), n);
        let az = bin_coord(a.z, abs(a.y), n);
        let bz = bin_coord(b.z, abs(b.y), n);
        let cz = bin_coord(c.z, abs(c.y), n);
        let l = min(ax, min(bx, cx));
        let r = max(ax, max(bx, cx)) + 1;
        let t = min(az, min(bz, cz)) + offset;
        let bot = max(az, max(bz, cz)) + offset + 1;
        if (r-l) * (bot-t) > n*n/4 {
            grid.wide.push(index);
            continue;
        }
        for y in t..bot { cells.push(Coverage { y*n+l,y*n+r,index,0.0 }); }
    }
    var candidates = 0;
    for &cell in cells {
        candidates += cell.end - cell.begin;
        if candidates > 16000000 { grid.size = 0; return; }
        for j in cell.begin..cell.end {
            if grid.far[j]*1.00001 >= cell.near { grid.begin[j] += 1; }
        }
    }
    // Prefix sum, then scatter backwards so begin is the final offset.
    var size: i32 = 0;
    for &k in grid.begin { size += k; k = size; }
    grid.list.resize(size, 0);
    for &cell in cells {
        for j in cell.begin..cell.end {
            if grid.far[j]*1.00001 >= cell.near {
                grid.begin[j] -= 1;
                grid.list[grid.begin[j]] = cell.index;
            }
        }
    }

    if grid.planar && check_faces { certify(grid,w,cells); }
}

struct Support { a: float3, b: float3, c: float3 }

// On a convex front surface many entire triangles see the light. The
// illumination plane has value 1 on a receiver, and 0 at the light.
// If every candidate's vertices lie on its far side, that candidate
// cannot cast a shadow anywhere on this triangle. A marker per blocker
// avoids testing a pair twice when their footprints share several cells.
fn certify(grid: ShadowGrid&, w: const World&, cells: const Coverage[:]) {
    var points: Support[>..] = [];
    var last: i32[>..] = [];
    last.resize(grid.blockers.len,-1);
    let allowed = grid.unoccluded[..];
    let blockers = grid.blockers[..];
    let list = grid.list[..];
    let begin = grid.begin[..];
    for &b in blockers {
        let f .= w.facets[b.face];
        let a = w.vertices[f.idx.x].p-grid.origin;
        let h = w.vertices[f.idx.y].p-grid.origin;
        let c = w.vertices[f.idx.z].p-grid.origin;
        points.push(Support {a,h,c});
        allowed[b.face] = true;
    }
    grid.local.resize(w.facets.len, Occluders {});
    let vertices = points[..];
    let stamp = last[..];
    // A dense cluster of overlapping surfaces can have quadratically
    // many pairs. Leave those faces on the normal per-sample test.
    var budget = 12000000;
    for &span in cells {
        let index = span.index;
        let f .= blockers[index];
        let receiver = f.face;
        if !allowed[receiver] { continue; }
        let ix = w.facets[receiver].idx;
        let x = f.plane.x;
        let y = f.plane.y;
        let z = f.plane.z;
        let start = begin[span.begin];
        let stop = begin[span.end];
        if stop-start > 512 || stop-start > budget {
            allowed[receiver] = false;
            continue;
        }
        budget -= stop-start;
        for i in start..stop {
            let k = list[i];
            if k == index || stamp[k] == index { continue; }
            stamp[k] = index;
            let b .= vertices[k];
            let other .= blockers[k];
            let bx = w.facets[other.face].idx;
            // A shared corner is on the plane by construction, even
            // when the rounded dot product comes out slightly below 1.
            if (x*b.a.x + y*b.a.y + z*b.a.z < 1.0 && bx.x != ix.x && bx.x != ix.y && bx.x != ix.z) ||
               (x*b.b.x + y*b.b.y + z*b.b.z < 1.0 && bx.y != ix.x && bx.y != ix.y && bx.y != ix.z) ||
               (x*b.c.x + y*b.c.y + z*b.c.z < 1.0 && bx.z != ix.x && bx.z != ix.y && bx.z != ix.z) {
                // Conversely, any point on the receiver in front of
                // the candidate's plane cannot be in its shadow cone.
                let t .= vertices[index];
                let p = other.plane;
                if dot(p,t.a) <= 1.0 && dot(p,t.b) <= 1.0 && dot(p,t.c) <= 1.0 { continue; }
                let candidates .= grid.local[receiver].indices;
                if candidates.len == 4 {
                    allowed[receiver] = false;
                    break;
                }
                candidates.push(k);
            }
        }
    }
    // A partial list cannot prove visibility. Only a complete, empty
    // list certifies a whole face as unoccluded.
    for &entry,i in grid.local {
        if !allowed[i] { entry.indices.clear(); }
        else if entry.indices.len > 0 { allowed[i] = false; }
    }
}

inline fn covers(b: const Blocker&, dx: f32, dy: f32, dz: f32, id: i32) -> bool {
    if b.face == id { return false; }
    let z = b.plane.x*dx + b.plane.y*dy + b.plane.z*dz;
    if z <= 1.000001 { return false; }
    let x = b.u.x*dx + b.u.y*dy + b.u.z*dz;
    // The final half-space test with y >= 0 also bounds x above by z.
    if x < 0.0 { return false; }
    let y = b.v.x*dx + b.v.y*dy + b.v.z*dz;
    y >= 0.0 && x + y <= z
}

fn blocked(grid: const ShadowGrid&, p: float3, id: i32) -> bool {
    blocked_xyz(grid, p.x, p.y, p.z, id)
}

inline fn blocked_xyz(grid: const ShadowGrid&, px: f32, py: f32, pz: f32, id: i32) -> bool {
    let dx = px - grid.origin.x;
    let dy = py - grid.origin.y;
    let dz = pz - grid.origin.z;
    let n = grid.size;
    let blockers = grid.blockers[..];
    if blockers.len == 0 { return false; }
    if id >= 0 && id < grid.local.len && grid.local[id].indices.len > 0 {
        for k in grid.local[id].indices {
            if covers(blockers[k],dx,dy,dz,id) { return true; }
        }
        return false;
    }
    var cell = 0;
    if grid.planar {
        let inv = 1.0 / dy;
        let x = dx * inv * grid.sx + grid.tx;
        let z = dz * inv * grid.sz + grid.tz;
        if x < 0.0 || x >= n || z < 0.0 || z >= n { return false; }
        cell = small_index(floor(x)) + small_index(floor(z)) * n;
        if abs(dy) > grid.far[cell]*1.00001 { return true; }
    } else {
        let y = abs(dy);
        cell = bin_coord(dx, y, n) + n * bin_coord(dz, y, n) + (if dy < 0.0 { n*n } else { 0 });
    }
    for k in grid.list[grid.begin[cell]..grid.begin[cell+1]] {
        if covers(blockers[k], dx, dy, dz, id) { return true; }
    }
    for i in grid.wide {
        if covers(blockers[i], dx, dy, dz, id) { return true; }
    }
    return false;
}
