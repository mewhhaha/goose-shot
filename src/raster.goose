// Perspective scan conversion for primary visibility. All triangle edges
// use the same half-open sample rule. The reciprocal of camera depth is
// affine on a projected plane, so the inner loop is a multiply-add and max.
import .world;
import .jobs;

// Stride interleaves rows across workers. A crop can start at any row.
// Every worker has its own compact depth and identity buffers.
struct Band { top: i64, end: i64, stride: i64 = 1 }
fn rows(band: Band) -> i64 { (band.end - band.top + band.stride - 1) / band.stride }

fn screen(cam: const View&, p: double3) -> double3 {
    let q = 1.0 / p.z;
    double3 { cam.cx + p.x * q, cam.cy - p.y * q, q }
}

fn span_limit(x: f64, bound: i64) -> i64 {
    if x <= 0.0 { return 0; }
    if x >= bound { return bound; }
    return ceil(x) as i64;
}

// Empty ids selects the depth-only pass. Double precision for clipping and
// edge setup prevents cracks on triangles that extend far off screen.
fn scan_triangle(cam: const View&, band: Band, depth: f32[:], ids: i32[:], id: i32,
                 var a: double3, var b: double3, var c: double3) {
    if a.y > b.y { swap(a, b); }
    if b.y > c.y { swap(b, c); }
    if a.y > b.y { swap(a, b); }
    if c.y <= band.top || a.y >= band.end { return; }
    let first = max(band.top, span_limit(a.y, band.end));
    let end = span_limit(c.y, band.end);
    if first >= end { return; }
    let ab = b - a;
    let ac = c - a;
    let area = ab.x * ac.y - ab.y * ac.x;
    if abs(area) < 1.0e-18 { return; }
    let dx = (ab.z * ac.y - ab.y * ac.z) / area;
    let dy = (ac.z * ab.x - ac.x * ab.z) / area;
    let step = dx as f32;
    let long_slope = ac.x / ac.y;
    let mid = clamp(span_limit(b.y, band.end), first, end);
    for half in 2 {
        let lo = if half == 0 { first } else { mid };
        let hi = if half == 0 { mid } else { end };
        if lo >= hi { continue; }
        let start = if half == 0 { a } else { b };
        let stop = if half == 0 { b } else { c };
        let slope = (stop.x - start.x) / (stop.y - start.y);
        let start_row = (lo - band.top + band.stride - 1) / band.stride;
        let end_row = (hi - band.top + band.stride - 1) / band.stride;
        for index in start_row..end_row {
            let y = band.top + index * band.stride;
            let x0 = a.x + (y - a.y) * long_slope;
            let x1 = start.x + (y - start.y) * slope;
            let l = span_limit(min(x0, x1), cam.width);
            let r = span_limit(max(x0, x1), cam.width);
            if l >= r { continue; }
            let off = index * cam.width;
            let row = depth[off + l..off + r];
            let q0 = (a.z + (l - a.x) * dx + (y - a.y) * dy) as f32;
            if ids.len == 0 {
                for &q, x in row { let next = q0 + step * x; if next > q { q = next; } }
            } else {
                let faces = ids[off + l..off + r];
                for &q, x in row {
                    let next = q0 + step * x;
                    if next > q { q = next; faces[x] = id; }
                }
            }
        }
    }
}

fn clip_edge(a: double3, b: double3, z: f64) -> double3 {
    let t = (z - a.z) / (b.z - a.z);
    double3 { a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, z }
}

fn rasterize(w: const World&, cam: const View&, band: Band, depth: f32[:], ids: i32[:]) {
    assert(depth.len == rows(band) * cam.width);
    assert(ids.len == 0 || ids.len == depth.len);
    for &d in depth { d = 0.0; }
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
            scan_triangle(cam, band, depth, ids, k as i32, a, b, c);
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
                scan_triangle(cam, band, depth, ids, k as i32, poly[0], poly[j-1], poly[j]);
            }
        }
    }
}

fn depth_pass(w: const World&, cam: const View&, depth: f32[:]) {
    var none: i32[0] = [];
    rasterize(w, cam, Band { 0, cam.height, 1 }, depth, none);
    for &q in depth { if q > 0.0 { q = 1.0 / q; } }
}

fn render_depth(w: const World&, cam: const View&, storage: f32[>..]&, jobs: i64) {
    let count = cam.width * cam.height;
    storage.resize(count + 2 * GUARD, 0.0);
    var n = min(cam.height, jobs);
    if n > 1 && share_depth(storage, 4) == 0 { n = 1; }
    let pixels = storage[GUARD..GUARD+count];
    workers(n) { lane, total =>
        let y0 = lane * cam.height / total;
        let y1 = (lane + 1) * cam.height / total;
        var none: i32[0] = [];
        let dst = pixels[y0 * cam.width..y1 * cam.width];
        rasterize(w, cam, Band { y0, y1, 1 }, dst, none);
        for &q in dst { if q > 0.0 { q = 1.0 / q; } }
    };
}
