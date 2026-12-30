// Exact visibility from a fixed point light. Index the angular extent of
// each triangle once. A query tests only triangles in its cell, at the
// actual receiver position. No shadow depth is sampled or interpolated.
import .shadow_plan;

// A monotone remapping of perspective slopes. It puts a hemisphere in a
// bounded square, including receivers exactly on the horizon.
inline fn bin_coord(x: f32, z: f32, n: i64) -> i64 {
    let k: f32 = n;
    min(n-1, (k * 0.5 * (1.0 + x / max(z + abs(x), 1.0e-30))) as! i64)
}

fn shadow_grid(grid: ShadowGrid&, w: const World&, origin: float3, n: i64,
               check_faces: bool = true, jobs: i64 = 1) {
    prepare_grid(grid,w,origin,n,check_faces,jobs) {};
}

fn prepare_grid<Extra>(grid: ShadowGrid&, w: const World&, origin: float3, n: i64,
                       check_faces: bool, jobs: i64) {
    assert(n >= 2 && n <= 2048);
    grid.origin = origin;
    grid.local.clear();
    grid.unoccluded.clear();
    grid.unoccluded.resize(w.facets.len,false);
    grid.size = n;
    grid.bins.clear();
    grid.list.clear();
    grid.blockers.clear();
    grid.wide.clear();
    var box = Bounds {};
    var relative: float3[>..] = [];
    for &p in w.vertices {
        let q = v(p.p.x-origin.x,p.p.y-origin.y,p.p.z-origin.z);
        relative.push(q);
        if q.x < box.lo.x { box.lo.x = q.x; }
        if q.y < box.lo.y { box.lo.y = q.y; }
        if q.z < box.lo.z { box.lo.z = q.z; }
        if q.x > box.hi.x { box.hi.x = q.x; }
        if q.y > box.hi.y { box.hi.y = q.y; }
        if q.z > box.hi.z { box.hi.z = q.z; }
    }
    let coords = relative[..];
    grid.planar = box.hi.y < -0.00001 || box.lo.y > 0.00001;
    var xmin: f32 = 1.0e30;
    var zmin: f32 = 1.0e30;
    var xmax: f32 = -1.0e30;
    var zmax: f32 = -1.0e30;
    for &f, id in w.facets {
        let a .= coords[f.idx.x];
        let b .= coords[f.idx.y];
        let c .= coords[f.idx.z];
        let dist = f.normal.x*a.x + f.normal.y*a.y + f.normal.z*a.z;
        if abs(dist) < 1.0e-8 { continue; }
        let plane = v(f.normal.x / dist,f.normal.y / dist,f.normal.z / dist);
        // A supporting plane at the far side of the scene cannot shadow
        // anything. This also keeps large floor polygons out of the index.
        let ex = max(plane.x*box.lo.x,plane.x*box.hi.x);
        let ey = max(plane.y*box.lo.y,plane.y*box.hi.y);
        let ez = max(plane.z*box.lo.z,plane.z*box.hi.z);
        if ex + ey + ez <= 1.000001 { continue; }
        // In the basis (a, b-a, c-a), a ray d hits the triangle before
        // the receiver if its first coordinate exceeds 1 and its other
        // two are positive and sum to at most the first.
        // Near a shared edge these coordinates almost cancel. Compute
        // the inverse basis in double precision, then round it just once
        // to keep the per-ray test and its memory footprint small.
        let va = double3 { a.x, a.y, a.z };
        let ux = b.x - va.x;
        let uy = b.y - va.y;
        let uz = b.z - va.z;
        let hx = c.x - va.x;
        let hy = c.y - va.y;
        let hz = c.z - va.z;
        let det = va.x*(uy*hz-uz*hy) + va.y*(uz*hx-ux*hz) + va.z*(ux*hy-uy*hx);
        if abs(det) < 1.0e-25 { continue; }
        let u = float3 { ((hy*va.z-hz*va.y)/det) as! f32, ((hz*va.x-hx*va.z)/det) as! f32,
                         ((hx*va.y-hy*va.x)/det) as! f32 };
        let v = float3 { ((va.y*uz-va.z*uy)/det) as! f32, ((va.z*ux-va.x*uz)/det) as! f32,
                         ((va.x*uy-va.y*ux)/det) as! f32 };
        grid.blockers.push(Blocker { id as i32, plane, u, v });
        if grid.planar {
            let ax = a.x/a.y;
            let az = a.z/a.y;
            let bx = b.x/b.y;
            let bz = b.z/b.y;
            let cx = c.x/c.y;
            let cz = c.z/c.y;
            xmin = min(xmin,min(ax,min(bx,cx)));
            xmax = max(xmax,max(ax,max(bx,cx)));
            zmin = min(zmin,min(az,min(bz,cz)));
            zmax = max(zmax,max(az,max(bz,cz)));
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
        if check_faces {
            planar_cells(grid,w,coords,jobs,Extra);
            return;
        }
    }
    // Sparse previews and two-hemisphere grids use the bins directly.
    var cells: Coverage[>..] = [];
    let count = if grid.planar { n*n } else { 2*n*n };
    grid.bins.resize(count,GridCell {0,0,1.0e30});
    for &blocker, k in grid.blockers {
        // Dense overlap or a light inside the mesh can make the angular
        // index expensive. Let prepare() use the scene BVH in that case.
        if cells.len > MAX_SPANS || grid.wide.len > 16 { grid.size = 0; return; }
        let index = k as i32;
        let f = w.facets[blocker.face].idx;
        let a = coords[f.x];
        let b = coords[f.y];
        let c = coords[f.z];
        if grid.planar {
            let face = light_face(grid,a,b,c,0);
            add_rows(cells,grid.bins,n,index,face,face.top,face.bottom);
            continue;
        }
        let lo = min(a.y, min(b.y, c.y));
        let hi = max(a.y, max(b.y, c.y));
        if lo <= 0.0 && hi >= 0.0 {
            grid.wide.push(index);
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
        for y in t..bot { cells.push(Coverage { (y*n+l) as i32,(y*n+r) as i32,index,0.0 }); }
    }
    var total: i32[1] = [0];
    let size = count_cells(cells,grid.bins,grid.bins,total);
    if size < 0 { grid.size = 0; return; }
    grid.list.resize(size,0);
    fill_cells(cells,grid.bins,grid.list);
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

// Borrow the immutable grid for a whole strip. Each query can index these
// slices directly without repeatedly resolving growable arrays in wtime.
struct ShadowProbe {
    local: const Occluders[:], blockers: const Blocker[:], bins: const GridCell[:],
    list: const i32[:], wide: const i32[:], unoccluded: const bool[:],
    size: i64, sx: f32, sz: f32, tx: f32, tz: f32,
    planar: bool,
}

fn shadow_probe(grid: const ShadowGrid&) -> ShadowProbe {
    ShadowProbe { grid.local[..], grid.blockers[..], grid.bins[..], grid.list[..], grid.wide[..], grid.unoccluded[..],
                  grid.size, grid.sx, grid.sz, grid.tx, grid.tz, grid.planar }
}

inline fn blocked_xyz(grid: const ShadowGrid&, px: f32, py: f32, pz: f32, id: i32) -> bool {
    let dx = px - grid.origin.x;
    let dy = py - grid.origin.y;
    let dz = pz - grid.origin.z;
    blocked_delta(grid,dx,dy,dz,id)
}

// The point pass already has the grid origin (the light) in registers.
// Use the same ordered subtractions and tests for both representations.
inline fn blocked_delta<G>(grid: const G&, dx: f32, dy: f32, dz: f32, id: i32) -> bool {
    let n = grid.size;
    let blockers = grid.blockers[..];
    if blockers.len == 0 { return false; }
    let local = grid.local[..];
    if id >= 0 && id < local.len {
        let indices = local[id].indices[..];
        if indices.len > 0 {
            for k in indices {
                if covers(blockers[k],dx,dy,dz,id) { return true; }
            }
            return false;
        }
    }
    var cell = 0;
    if grid.planar {
        let inv = 1.0 / dy;
        let x = dx * inv * grid.sx + grid.tx;
        let z = dz * inv * grid.sz + grid.tz;
        if x < 0.0 || x >= n || z < 0.0 || z >= n { return false; }
        cell = small_index(floor(x)) + small_index(floor(z)) * n;
    } else {
        let y = abs(dy);
        cell = bin_coord(dx, y, n) + n * bin_coord(dz, y, n) + (if dy < 0.0 { n*n } else { 0 });
    }
    let bin .= grid.bins[cell];
    if grid.planar && abs(dy) > bin.far { return true; }
    if bin.first < bin.end {
        for k in grid.list[bin.first..bin.end] {
            if covers(blockers[k], dx, dy, dz, id) { return true; }
        }
    }
    // Only the two-hemisphere layout puts blockers in the overflow list.
    if grid.planar { return false; }
    for i in grid.wide {
        if covers(blockers[i], dx, dy, dz, id) { return true; }
    }
    return false;
}
