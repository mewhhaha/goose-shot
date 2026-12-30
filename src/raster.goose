// All triangle edges use the same half-open sample rule. Interpolate
// reciprocal depth in perspective and linear depth in parallel projection.
// Both leave reciprocal depth in Visible for shading and comparison.
import .accel;
import .jobs;
import .window;
import binary;

// Work in compact horizontal strips. Keeping the surface ID and depth
// adjacent avoids separate memory streams when testing overlapping layers.
struct Visible { q: f32, id: i32 }
struct Band { top: i64, end: i64 }

inline fn screen(cam: const View&, p: double3) -> double3 {
    if cam.orthographic { return double3 { cam.cx+p.x,cam.cy-p.y,p.z }; }
    let q = 1.0 / p.z;
    double3 { cam.cx + p.x * q, cam.cy - p.y * q, q }
}

inline fn span_limit(x: f64, bound: i64) -> i64 {
    // At 2^52 the f64 spacing is one. An integer pixel coordinate
    // adds exactly, changing only the low bits. XOR removes the bias.
    // Keep all 64 bits for the bounds check so a negative or distant
    // projection cannot wrap to an apparently valid pixel.
    let bias = 4503599627370496.0;
    let i = binary::bits_of_f64(bias + ceil(x)) ^ binary::bits_of_f64(bias);
    if i <= bound as u64 { return i as i64; }
    if x < 0.0 { 0 } else { bound }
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
struct TileRange { lo: i32, hi: i32 }

fn plan_triangle(width: i64, height: i64, plan: EdgeSetup[>..]&, offsets: i32[:], zones: TileRange[>..]&,
                 id: i32, p: const double3&, q: const double3&, r: const double3&) {
    let right = width-0.5;
    if (p.x < -0.5 && q.x < -0.5 && r.x < -0.5) ||
       (p.x > right && q.x > right && r.x > right) { return; }
    // A stable three-way sort of references keeps equal-height edges in
    // submission order without moving three full coordinate triples.
    var a .= p;
    var b .= q;
    var c .= r;
    if a.y > b.y { let t .= a; a .= b; b .= t; }
    if b.y > c.y { let t .= b; b .= c; c .= t; }
    if a.y > b.y { let t .= a; a .= b; b .= t; }
    if c.y < -0.5 || a.y > height-0.5 { return; }
    let abx = b.x-a.x;
    let aby = b.y-a.y;
    let abz = b.z-a.z;
    let acx = c.x-a.x;
    let acy = c.y-a.y;
    let acz = c.z-a.z;
    let area = abx*acy - aby*acx;
    if abs(area) < 1.0e-18 { return; }
    let dx = (abz*acy - aby*acz) / area;
    let dy = (acz*abx - acx*abz) / area;
    let top = if b.y == a.y { 0.0 } else { abx/aby };
    let bot = if c.y == b.y { 0.0 } else { (c.x-b.x)/(c.y-b.y) };
    plan.push(EdgeSetup { a.x,a.y,a.z,b.x,b.y,c.y,dx,dy,acx/acy,top,bot,area > 0.0,id });
    // Pad by the maximum sample jitter. Clamp in pixel space before
    // converting, including when a clipped edge extends far off screen.
    let lo = span_limit(floor(a.y-0.5),height-1) / TILE_H;
    let hi = span_limit(floor(c.y+0.5),height-1) / TILE_H + 1;
    zones.push(TileRange { lo as i32, hi as i32 });
    for j in lo..hi { offsets[j] += 1; }
}

// Keep dot products in f32, then promote for perspective division.
inline fn camera_point(cam: const View&, p: const float3&) -> double3 {
    let x = p.x-cam.eye.x;
    let y = p.y-cam.eye.y;
    let z = p.z-cam.eye.z;
    let u = (cam.right.x*x+cam.right.y*y+cam.right.z*z)*cam.focal;
    let v = (cam.up.x*x+cam.up.y*y+cam.up.z*z)*cam.focal;
    let d = cam.forward.x*x+cam.forward.y*y+cam.forward.z*z;
    double3 { u,v,d }
}

fn plan_tiles(w: const World&, cam: const View&, plan: EdgeSetup[>..]&, offsets: i32[>..]&, order: i32[>..]&,
              materials: const Material[:] = []) {
    plan.clear();
    offsets.clear();
    order.clear();
    offsets.resize((cam.height+TILE_H-1)/TILE_H+1, 0);
    var zones: TileRange[>..] = [];
    var projected: double3[>..] = [];
    let vertices = w.vertices[..];
    for &vert in vertices {
        let q = camera_point(cam,vert.p);
        if q.z >= cam.near { projected.push(screen(cam,q)); }
        else { projected.push(double3_0); }
    }
    for &face, k in w.facets {
        if materials.len > 0 && !materials[face.material].camera_visible { continue; }
        let i = face.idx;
        let a .= projected[i.x];
        let b .= projected[i.y];
        let c .= projected[i.z];
        if a.z > 0.0 && b.z > 0.0 && c.z > 0.0 {
            plan_triangle(cam.width, cam.height, plan, offsets, zones, k as i32, a, b, c);
        } else if a.z > 0.0 || b.z > 0.0 || c.z > 0.0 {
            // Sutherland-Hodgman clipping against the near plane. Depending
            // on which vertices survive, this leaves a triangle or a quad.
            // Rebuild the three camera-space vertices only for crossings.
            let tri = [camera_point(cam,vertices[i.x].p), camera_point(cam,vertices[i.y].p),
                       camera_point(cam,vertices[i.z].p)];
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
// The depth renderer can supply an already cleared strip. Other callers
// get fresh visibility even when they reuse scratch across samples.
fn rasterize_tile(cam: const View&, band: Band, offset: float2, hits: Visible[:], depth: f32[:],
                  edges: const EdgeSetup[:], order: const i32[:], depth_ready: bool = false,
                  masks: MaskProbe = MaskProbe {}) {
    assert(max(depth.len,hits.len) == (band.end-band.top)*cam.width);
    if !depth_ready && depth.len != 0 { clear_blank(depth,blank_depth); }
    for &h in hits { h.q = 0.0; }
    let min_q: f32 = if cam.far > 0 { 1/cam.far } else { 0 };
    let ox: f64 = offset.x;
    let oy: f64 = offset.y;
    for k in order {
        let e .= edges[k];
        let mask: i32 = if masks.indices.len > 0 { masks.indices[e.id] } else { -1 };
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
                var l = span_limit(x0,cam.width);
                var r = span_limit(x1,cam.width);
                if !e.left { let t = l; l = r; r = t; }
                if l >= r { continue; }
                let base = (y-band.top)*cam.width;
                let q0 = (e.az+(l-ax)*e.dx+(y-ay)*e.dy) as f32;
                if mask >= 0 || cam.orthographic || cam.far > 0 {
                    for x in l..r {
                        let plane = q0+step*(x-l);
                        let q = if cam.orthographic { 1.0/plane } else { plane };
                        let old = if hits.len == 0 { depth[base+x] } else { hits[base+x].q };
                        if q > old && q >= min_q && (mask < 0 || mask_pixel(cam,masks,mask,x,y,q)) {
                            if hits.len == 0 { depth[base+x] = q; }
                            else { hits[base+x] = Visible { q,e.id }; }
                        }
                    }
                } else if hits.len == 0 {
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

// Tiles before the first projected triangle have no samples of any
// geometry. Count pixels so the next exposure can have a different size.
fn empty_prefix(offsets: const i32[:], width: i64, height: i64) -> i64 {
    var i = 0;
    while i+1 < offsets.len && offsets[i+1] == 0 { i += 1; }
    min(height,i*TILE_H)*width
}

root struct DepthBuffer {
    storage: f32[>..] = [],
    shared: bool = false,
    blank: i64 = 0,
}

// A shared page remains shared across later forks. Keep the allocation
// live for the process lifetime, even between films of different sizes.
var depth_pages = DepthBuffer {};
let blank_depth: f32[2048] = [0.0; 2048];

fn render_depth(edges: const EdgeSetup[:], offsets: const i32[:], order: const i32[:],
                cam: const View&, jobs: i64, crop: Window, tree: const Tree&) {
    let dst .= depth_pages;
    let area = frame_window(crop,cam.width,cam.height);
    let count = cam.width*cam.height;
    let first = area.y/TILE_H;
    let tiles = (area.y+area.height+TILE_H-1)/TILE_H;
    var n = min(jobs,tiles-first);
    if dst.storage.len < count + 2*GUARD {
        if dst.storage.len == 0 { dst.blank = count; }
        grow_blank(dst.storage,count + 2*GUARD,blank_depth);
        dst.shared = false;
    }
    if n > 1 && !dst.shared {
        if share_depth(dst.storage,4) != 0 {
            dst.shared = true;
            dst.blank = dst.storage.len - 2*GUARD;
        } else { n = 1; }
    }
    let blank = dst.blank;
    // Skipped strips may still contain pixels from an earlier pose.
    dst.blank = if area.height == cam.height { empty_prefix(offsets,cam.width,cam.height) } else { 0 };
    let pixels = dst.storage[GUARD..GUARD+count];
    let dynamic = n > 1 && reset_worklist();
    workers(n) { lane,total =>
        var none: Visible[0] = [];
        var tile = first + (if dynamic { take_tile() } else { lane });
        while tile < tiles {
            let top = tile*TILE_H;
            let end = min(top+TILE_H,cam.height);
            let tile_depth = pixels[top*cam.width..end*cam.width];
            if end*cam.width > blank { clear_blank(tile_depth,blank_depth); }
            let span = order[offsets[tile]..offsets[tile+1]];
            if span.len > 0 {
                rasterize_tile(cam,Band { top,end },float2_0,none,tile_depth,edges,span,true,mask_probe(tree));
                for &q in tile_depth { if q > 0.0 { q = 1.0/q; } }
            }
            tile = if dynamic { first+take_tile() } else { tile+total };
        }
    };
}
