// Exact visibility from a fixed point light. Index the angular extent of
// each triangle once. A query tests only triangles in its cell, at the
// actual receiver position. No shadow depth is sampled or interpolated.
import .accel;

struct Blocker {
    face: i32,
    plane: float3,
    u: float3,
    v: float3,
}

root struct ShadowGrid {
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
}

struct Coverage { left: i64, right: i64, top: i64, bottom: i64, index: i32 }

// A monotone remapping of perspective slopes. It puts a hemisphere in a
// bounded square, including receivers exactly on the horizon.
inline fn bin_coord(x: f32, z: f32, n: i64) -> i64 {
    let k: f32 = n;
    min(n-1, (k * 0.5 * (1.0 + x / max(z + abs(x), 1.0e-30))) as i64)
}

fn shadow_grid(grid: ShadowGrid&, w: const World&, origin: float3, n: i64) {
    grid.origin = origin;
    grid.size = n;
    grid.begin.clear();
    grid.list.clear();
    grid.blockers.clear();
    grid.wide.clear();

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
        let e = b - a;
        let h = c - a;
        let det = dot(a, cross(e, h));
        if abs(det) < 1.0e-25 { continue; }
        grid.blockers.push(Blocker { id as i32, plane, cross(h, a) / det, cross(a, e) / det });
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
    if grid.planar {
        grid.sx = (n-1) / max(0.00001, xmax-xmin);
        grid.sz = (n-1) / max(0.00001, zmax-zmin);
        grid.tx = 0.5 - grid.sx*xmin;
        grid.tz = 0.5 - grid.sz*zmin;
    }
    grid.begin.resize((if grid.planar { n*n } else { 2*n*n }) + 1, 0);
    for &blocker, k in grid.blockers {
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
        let offset = if !grid.planar && hi < 0.0 { n } else { 0 };
        let ax = if grid.planar { clamp((grid.sx*(a.x/a.y) + grid.tx) as i64,0,n-1) } else { bin_coord(a.x, abs(a.y), n) };
        let bx = if grid.planar { clamp((grid.sx*(b.x/b.y) + grid.tx) as i64,0,n-1) } else { bin_coord(b.x, abs(b.y), n) };
        let cx = if grid.planar { clamp((grid.sx*(c.x/c.y) + grid.tx) as i64,0,n-1) } else { bin_coord(c.x, abs(c.y), n) };
        let az = if grid.planar { clamp((grid.sz*(a.z/a.y) + grid.tz) as i64,0,n-1) } else { bin_coord(a.z, abs(a.y), n) };
        let bz = if grid.planar { clamp((grid.sz*(b.z/b.y) + grid.tz) as i64,0,n-1) } else { bin_coord(b.z, abs(b.y), n) };
        let cz = if grid.planar { clamp((grid.sz*(c.z/c.y) + grid.tz) as i64,0,n-1) } else { bin_coord(c.z, abs(c.y), n) };
        let l = min(ax, min(bx, cx));
        let r = max(ax, max(bx, cx)) + 1;
        let t = min(az, min(bz, cz)) + offset;
        let bot = max(az, max(bz, cz)) + offset + 1;
        if (r-l) * (bot-t) > n*n/4 {
            grid.wide.push(index);
            continue;
        }
        cells.push(Coverage { l, r, t, bot, index });
        for y in t..bot {
            for j in y*n+l..y*n+r { grid.begin[j] += 1; }
        }
    }
    // Prefix sum, then scatter backwards so begin is the final offset.
    var size: i32 = 0;
    for &k in grid.begin { size += k; k = size; }
    grid.list.resize(size, 0);
    for &cell in cells {
        for y in cell.top..cell.bottom {
            for j in y*n+cell.left..y*n+cell.right {
                grid.begin[j] -= 1;
                grid.list[grid.begin[j]] = cell.index;
            }
        }
    }
}

inline fn covers(b: const Blocker&, dx: f32, dy: f32, dz: f32, id: i32) -> bool {
    if b.face == id { return false; }
    let z = b.plane.x*dx + b.plane.y*dy + b.plane.z*dz;
    if z <= 1.000001 { return false; }
    let x = b.u.x*dx + b.u.y*dy + b.u.z*dz;
    if x < 0.0 || x > z { return false; }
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
    if grid.blockers.len == 0 { return false; }
    var cell = 0;
    if grid.planar {
        let inv = 1.0 / dy;
        let x = dx * inv * grid.sx + grid.tx;
        let z = dz * inv * grid.sz + grid.tz;
        if x < 0.0 || x >= n || z < 0.0 || z >= n { return false; }
        cell = x as i64 + (z as i64) * n;
    } else {
        let y = abs(dy);
        cell = bin_coord(dx, y, n) + n * bin_coord(dz, y, n) + (if dy < 0.0 { n*n } else { 0 });
    }
    for i in grid.begin[cell]..grid.begin[cell+1] {
        if covers(grid.blockers[grid.list[i]], dx, dy, dz, id) { return true; }
    }
    for i in grid.wide {
        if covers(grid.blockers[i], dx, dy, dz, id) { return true; }
    }
    return false;
}
