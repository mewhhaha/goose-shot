// Perspective scan conversion for primary visibility. All triangle edges
// use the same half-open sample rule. The reciprocal of camera depth is
// affine on a projected plane, so the inner loop is a multiply-add and max.
import .world;
import .jobs;
import binary;

// Work in compact horizontal strips. Keeping the surface ID and depth
// adjacent avoids separate memory streams when testing overlapping layers.
struct Visible { q: f32, id: i32 }
struct Band { top: i64, end: i64 }

fn screen(cam: const View&, p: double3) -> double3 {
    let q = 1.0 / p.z;
    double3 { cam.cx + p.x * q, cam.cy - p.y * q, q }
}

inline fn span_limit(x: f64, bound: i64) -> i64 {
    if x <= 0.0 { return 0; }
    if x >= bound { return bound; }
    // Wtime's general f64-to-integer cast is expensive. At 2^52 the
    // f64 spacing is exactly one. Adding an integer pixel coordinate
    // puts it in the low bits without rounding (axes are <= 32768).
    let bias = 4503599627370496.0;
    return binary::bits_of_f64(bias + ceil(x)) as! u32;
}

fn clip_edge(a: double3, b: double3, z: f64) -> double3 {
    let t = (z - a.z) / (b.z - a.z);
    double3 { a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, z }
}

// Fixed-lens films can reuse edge equations across all subpixel samples.
// Keep the triangles in submission order in each band, including duplicates
// at band boundaries. Only pixel visibility is rebuilt for each exposure.
let TILE_H = 16;
struct EdgeSetup {
    ax: f64, ay: f64, az: f64, bx: f64, by: f64, cy: f64,
    dx: f64, dy: f64, ac: f64, ab: f64, bc: f64, left: bool, id: i32,
}
struct TileRange { lo: i64, hi: i64 }

fn plan_triangle(width: i64, height: i64, plan: EdgeSetup[>..]&, offsets: i32[:], zones: TileRange[>..]&,
                 id: i32, var a: double3, var b: double3, var c: double3) {
    if a.y > b.y { swap(a,b); }
    if b.y > c.y { swap(b,c); }
    if a.y > b.y { swap(a,b); }
    if c.y < -0.5 || a.y > height-0.5 { return; }
    if max(a.x,max(b.x,c.x)) < -0.5 || min(a.x,min(b.x,c.x)) > width-0.5 { return; }
    let ab = b-a;
    let ac = c-a;
    let area = ab.x*ac.y - ab.y*ac.x;
    if abs(area) < 1.0e-18 { return; }
    let dx = (ab.z*ac.y - ab.y*ac.z) / area;
    let dy = (ac.z*ab.x - ac.x*ab.z) / area;
    let top = if b.y == a.y { 0.0 } else { ab.x/ab.y };
    let bot = if c.y == b.y { 0.0 } else { (c.x-b.x)/(c.y-b.y) };
    plan.push(EdgeSetup { a.x,a.y,a.z,b.x,b.y,c.y, dx,dy, ac.x/ac.y,top,bot,area > 0.0,id });
    let lo = clamp((a.y-0.5) as! i64 / TILE_H,0,offsets.len-2);
    let hi = clamp((c.y+0.5) as! i64 / TILE_H + 1,1,offsets.len-1);
    zones.push(TileRange { lo,hi });
    for j in lo..hi { offsets[j] += 1; }
}

fn plan_tiles(w: const World&, cam: const View&, plan: EdgeSetup[>..]&, offsets: i32[>..]&, order: i32[>..]&) {
    plan.clear();
    offsets.clear();
    order.clear();
    offsets.resize((cam.height+TILE_H-1)/TILE_H+1, 0);
    var zones: TileRange[>..] = [];
    var points: double3[>..] = [];
    var projected: double3[>..] = [];
    for vert in w.vertices {
        let p = vert.p - cam.eye;
        let q = double3 { dot(cam.right, p) * cam.focal, dot(cam.up, p) * cam.focal, dot(cam.forward, p) };
        points.push(q);
        if q.z >= cam.near { projected.push(screen(cam, q)); }
        else { projected.push(double3_0); }
    }
    for &face, k in w.facets {
        let i = face.idx;
        let a = projected[i.x];
        let b = projected[i.y];
        let c = projected[i.z];
        if a.z > 0.0 && b.z > 0.0 && c.z > 0.0 {
            plan_triangle(cam.width, cam.height, plan, offsets, zones, k as i32, a, b, c);
        } else if a.z > 0.0 || b.z > 0.0 || c.z > 0.0 {
            // Sutherland-Hodgman clipping against the near plane. Depending
            // on which vertices survive, this leaves a triangle or a quad.
            let tri = [points[i.x], points[i.y], points[i.z]];
            var poly: double3[..4] = [];
            var prev = tri[2];
            for curr in tri {
                if (curr.z >= cam.near) != (prev.z >= cam.near) {
                    let edge = if curr.z >= cam.near { clip_edge(prev, curr, cam.near) }
                               else { clip_edge(curr, prev, cam.near) };
                    poly.push(screen(cam, edge));
                }
                if curr.z >= cam.near { poly.push(screen(cam, curr)); }
                prev = curr;
            }
            for j in 2..poly.len {
                plan_triangle(cam.width, cam.height, plan, offsets, zones, k as i32, poly[0], poly[j-1], poly[j]);
            }
        }
    }
    var count: i32 = 0;
    for &offset in offsets { count += offset; offset = count; }
    order.resize(count,0);
    for step in zones.len {
        let i = zones.len-step-1;
        let z = zones[i];
        for j in z.lo..z.hi {
            offsets[j] -= 1;
            order[offsets[j]] = i as i32;
        }
    }
}

// Projection uses double precision for shared edges and near-plane clipping.
// For a pinhole exposure only the sample offset changes between passes.
// Depth and RGB use the same half-open pixel rule.
fn rasterize_tile(cam: const View&, band: Band, offset: float2, hits: Visible[:], depth: f32[:],
                  edges: const EdgeSetup[:], order: const i32[:]) {
    assert(max(depth.len,hits.len) == (band.end-band.top)*cam.width);
    for &d in depth { d = 0.0; }
    for &h in hits { h.q = 0.0; }
    let ox: f64 = offset.x;
    let oy: f64 = offset.y;
    for k in order {
        let e .= edges[k];
        let ay = e.ay+oy;
        let cy = e.cy+oy;
        let first = max(band.top,span_limit(ay,band.end));
        let end = span_limit(cy,band.end);
        if first >= end { continue; }
        let ax = e.ax+ox;
        let by = e.by+oy;
        let mid = clamp(span_limit(by,band.end),first,end);
        let step = e.dx as f32;
        for half in 2 {
            let lo = if half == 0 { first } else { mid };
            let hi = if half == 0 { mid } else { end };
            if lo >= hi { continue; }
            let sx = if half == 0 { ax } else { e.bx+ox };
            let sy = if half == 0 { ay } else { by };
            let slope = if half == 0 { e.ab } else { e.bc };
            for y in lo..hi {
                let x0 = ax+(y-ay)*e.ac;
                let x1 = sx+(y-sy)*slope;
                let l = span_limit(if e.left { x0 } else { x1 },cam.width);
                let r = span_limit(if e.left { x1 } else { x0 },cam.width);
                if l >= r { continue; }
                let base = (y-band.top)*cam.width;
                let q0 = (e.az+(l-ax)*e.dx+(y-ay)*e.dy) as f32;
                if hits.len == 0 {
                    for &d,x in depth[base+l..base+r] {
                        let q = q0+step*x;
                        if q > d { d = q; }
                    }
                } else {
                    for &hit,x in hits[base+l..base+r] {
                        let q = q0+step*x;
                        if q > hit.q { hit.q = q; hit.id = e.id; }
                    }
                }
            }
        }
    }
}

root struct DepthBuffer {
    storage: f32[>..] = [],
    jobs: i64 = 0,
}

// A shared page remains shared across later forks. Keep the allocation
// live for the process lifetime, even between films of different sizes.
var depth_pages = DepthBuffer {};

fn render_depth(edges: const EdgeSetup[:], offsets: const i32[:], order: const i32[:],
                cam: const View&, jobs: i64) {
    let dst .= depth_pages;
    let count = cam.width*cam.height;
    let tiles = offsets.len-1;
    var n = min(jobs,tiles);
    if dst.storage.len < count + 2*GUARD || dst.jobs != n {
        dst.storage.resize(max(dst.storage.len,count + 2*GUARD), 0.0);
        if n > 1 && share_depth(dst.storage,4) == 0 { n = 1; }
        dst.jobs = n;
    }
    let pixels = dst.storage[GUARD..GUARD+count];
    let dynamic = n > 1 && reset_worklist();
    workers(n) { lane,total =>
        var none: Visible[0] = [];
        var tile = if dynamic { take_tile() } else { lane };
        while tile < tiles {
            let top = tile*TILE_H;
            let end = min(top+TILE_H,cam.height);
            let tile_depth = pixels[top*cam.width..end*cam.width];
            rasterize_tile(cam,Band { top,end },float2_0,none,tile_depth,edges,
                           order[offsets[tile]..offsets[tile+1]]);
            for &q in tile_depth { if q > 0.0 { q = 1.0/q; } }
            tile = if dynamic { take_tile() } else { tile+total };
        }
    };
}
