// Indexed modeling primitives. Builders append to an existing Mesh. Y points up.
// A shared point has a single normal and UV. Hard edges and UV seams use separate
// vertices, with coincident positions computed from the same inputs.
import .mesh_parts;
import .solidify;
import .trig;
import std;
import vec;
import dictionary;

fn mesh_vertex(m: Mesh&, p: float3, n: float3, uv: float2) {
    m.positions.push(p);
    m.normals.push(n);
    // Local modeling V grows upward. Texture V starts at the top.
    m.uvs.push(float2 { uv.x, 1.0 - uv.y });
    if m.uvs1.len > 0 { m.uvs1.push(float2_0); }
    if m.colors.len > 0 { m.colors.push(float4_1); }
}

fn mesh_face(m: Mesh&, a: i64, b: i64, c: i64) {
    m.faces.push(int3 { a as i32, b as i32, c as i32 });
}

fn mesh_strip(m: Mesh&, lo: i64, hi: i64, count: i64) {
    for j in count {
        mesh_face(m, lo + j, lo + j + 1, hi + j);
        mesh_face(m, hi + j, lo + j + 1, hi + j + 1);
    }
}

fn mesh_positive(x: f32) -> bool { x > 0.0 && is_finite(x) }
fn mesh_finite(p: float3) -> bool { is_finite(p.x) && is_finite(p.y) && is_finite(p.z) }

fn mesh_unit(p: float3, fallback: float3) -> float3 {
    let d = length_sq(p);
    if mesh_positive(d) { p / sqrt(d) } else { fallback }
}

// The first and last column are identical except for U. Evaluate sin and
// cos once per column rather than once per vertex in a surface.
fn mesh_circle(sides: i64) -> float2[>..] {
    var ring: float2[>..] = [];
    for j in sides {
        let a = TAU * j / sides;
        ring.push(float2 { trig::cos(a) as f32, trig::sin(a) as f32 });
    }
    ring.push(ring[0]);
    return ring;
}

// A quad with a specified front, a horizontal edge u and a vertical edge v.
// Winding (u cross v) defines the normal.
fn rectangle(m: Mesh&, center: float3, u: float3, v: float3) {
    let n = mesh_unit(cross(u, v), float3_0);
    if n == float3_0 || !mesh_finite(center) { return; }
    let base = m.positions.len;
    for j in 2 {
        for i in 2 {
            let uv = float2 { i, j };
            mesh_vertex(m, center + u * (uv.x - 0.5) + v * (uv.y - 0.5), n, uv);
        }
    }
    mesh_strip(m, base, base + 2, 1);
}

fn panel(m: Mesh&) {
    rectangle(m, float3_0, float3 { 1, 0, 0 }, float3 { 0, 1, 0 });
}

fn plane(m: Mesh&, width: f32, depth: f32) {
    if !mesh_positive(width) || !mesh_positive(depth) { return; }
    rectangle(m, float3_0, float3 { width, 0, 0 }, float3 { 0, 0, -depth });
}

// Flat floor, 48-segment quarter-circle cove and vertical studio wall.
fn cyclorama(m: Mesh&, width: f32, front: f32, back: f32, radius: f32, height: f32) {
    if !mesh_positive(width) || !mesh_positive(radius) || !mesh_positive(height - radius)
        || !mesh_positive(front - back - radius) { return; }
    let base = m.positions.len;
    for i in 0..51 {
        let a = PI * clamp(i - 1, 0, 48) / 96.0;
        let c: f32 = if i >= 49 { 0.0 } else { trig::cos(a) as f32 };
        let s = trig::sin(a) as f32;
        let y = if i == 50 { height } else { radius * (1.0 - c) };
        let z = if i == 0 { front } else { back + radius * (1.0 - s) };
        for j in 2 {
            let u: f32 = j;
            mesh_vertex(m, float3 { (u - 0.5) * width, y, z }, float3 { 0, c, s },
                        float2 { u, i / 50.0 });
        }
        if i > 0 { mesh_strip(m, base + 2 * i - 2, base + 2 * i, 1); }
    }
}

// Lathe profile coordinates are (radius, height). Walk from the base up
// the outside and down the inside. Repeat the first point to close a loop.
struct MeshProfilePoint {
    p: float2,
    // Outward profile normal of the edge arriving at this point.
    edge: float2 = float2_0,
    distance: f32 = 0.0,
}

fn mesh_lathe_row(m: Mesh&, ring: const float2[:], p: float2, n: float2, v: f32) -> i64 {
    let base = m.positions.len;
    let sides: f32 = ring.len - 1;
    for d, j in ring {
        mesh_vertex(m, float3 { d.x * p.x, p.y, -d.y * p.x },
                    float3 { d.x * n.x, n.y, -d.y * n.x }, float2 { j / sides, v });
    }
    return base;
}

fn mesh_profile_normal(radius: f32, edge: float2, adjacent: float2, threshold: f32) -> float2 {
    if radius == 0.0 { return float2 { 0, if edge.y > 0.0 { 1.0 } else { -1.0 } }; }
    if dot(edge, adjacent) < threshold { return edge; }
    let sum = edge + adjacent;
    if length_sq(sum) < 1e-12 { return edge; }
    return normalize(sum);
}

fn lathe_profile(m: Mesh&, path: const float2[:], segments: i64, crease_deg: f32, arc_uv: bool) {
    if path.len < 2 || segments < 3 || !is_finite(crease_deg) { return; }
    var points: MeshProfilePoint[>..] = [];
    var total: f32 = 0.0;
    for p in path {
        if p.x < 0.0 || !is_finite(p.x) || !is_finite(p.y) { return; }
        if points.len == 0 {
            points.push(MeshProfilePoint { p: p });
        } else {
            let delta = p - points[points.len - 1].p;
            let len = length(delta);
            if len == 0.0 { continue; }
            total += len;
            points.push(MeshProfilePoint { p, float2 { delta.y, -delta.x } / len, total });
        }
    }
    if !mesh_positive(total) { return; }
    let last = points.len - 1;
    let closed = points[0].p == points[last].p;
    let threshold = trig::cos(radians(clamp(crease_deg, 0.0, 180.0))) - 1e-6;
    let ring = mesh_circle(segments);
    var prev_row = -1;
    for i in 1..points.len {
        let lo = points[i - 1];
        let hi = points[i];
        if lo.p.x == 0.0 && hi.p.x == 0.0 {
            prev_row = -1;
            continue;
        }
        let before = if i > 1 { lo.edge } else if closed { points[last].edge } else { hi.edge };
        let after = if i < last { points[i + 1].edge } else if closed { points[1].edge } else { hi.edge };
        let v0 = if arc_uv { lo.distance / total } else { ((i - 1) as f32) / last };
        let v1 = if arc_uv { hi.distance / total } else { (i as f32) / last };
        var a = prev_row;
        if a < 0 || lo.p.x == 0.0 || dot(hi.edge, before) < threshold {
            let n = mesh_profile_normal(lo.p.x, hi.edge, before, threshold);
            a = mesh_lathe_row(m, ring, lo.p, n, v0);
        }
        let n = mesh_profile_normal(hi.p.x, hi.edge, after, threshold);
        let b = mesh_lathe_row(m, ring, hi.p, n, v1);
        // Emit a fan at either pole instead of zero-area triangles.
        if lo.p.x == 0.0 {
            for j in segments { mesh_face(m, b + j, a + j + 1, b + j + 1); }
        } else if hi.p.x == 0.0 {
            for j in segments { mesh_face(m, a + j, a + j + 1, b + j); }
        } else {
            mesh_strip(m, a, b, segments);
        }
        prev_row = b;
    }
}

fn lathe(m: Mesh&, path: const float2[:], segments: i64) {
    lathe_profile(m, path, segments, 180.0, false);
}

// Round a rectangular profile with four circular fillets, then turn it.
fn ring(m: Mesh&, inner: f32, outer: f32, height: f32, bevel: f32, segments: i64) {
    if !mesh_positive(inner) || !mesh_positive(outer - inner) || !mesh_positive(height)
        || !is_finite(bevel) || bevel < 0.0 || segments < 3 { return; }
    let h = height * 0.5;
    let b = min(bevel, min(h, (outer - inner) * 0.5));
    let corners = [float2 { outer - b, -h + b }, float2 { outer - b, h - b },
                   float2 { inner + b, h - b }, float2 { inner + b, -h + b }];
    var path: float2[>..] = [];
    if b == 0.0 {
        path.append(corners);
    } else {
        for center, i in corners {
            for j in 0..9 {
                let angle = ((i - 1) * 8 + j) * PI / 16.0;
                let dir = float2 { trig::cos(angle) as f32, trig::sin(angle) as f32 };
                path.push(center + dir * b);
            }
        }
    }
    path.push(path[0]);
    lathe_profile(m, path, segments, if b > 0.0 { 180.0 } else { 0.0 }, false);
}

fn uv_sphere(m: Mesh&, radius: f32, sides: i64, bands: i64) {
    if !mesh_positive(radius) || sides < 3 || bands < 2 { return; }
    var path: float2[>..] = [];
    path.push(float2 { 0, -radius });
    for i in 1..bands {
        let angle = PI * i / bands;
        path.push(float2 { trig::sin(angle) as f32, -trig::cos(angle) as f32 } * radius);
    }
    path.push(float2 { 0, radius });
    lathe(m, path, sides);
}

fn sphere(m: Mesh&, radius: f32, subdivisions: i64) {
    let bands = 8 << clamp(subdivisions, 0, 6);
    uv_sphere(m, radius, bands * 2, bands);
}

fn torus(m: Mesh&, major: f32, minor: f32, sides: i64, bands: i64) {
    if !mesh_positive(minor) || !mesh_positive(major - minor) || sides < 3 || bands < 3 { return; }
    var path: float2[>..] = [];
    let circle = mesh_circle(bands);
    for d in circle { path.push(float2 { major, 0 } + d * minor); }
    lathe(m, path, sides);
}

fn cylinder(m: Mesh&, radius: f32, height: f32, segments: i64, cap: bool) {
    if !mesh_positive(radius) || !mesh_positive(height) || segments < 3 { return; }
    let h = height * 0.5;
    let base = m.positions.len;
    lathe(m, [float2 { radius, -h }, float2 { radius, h }], segments);
    if cap && m.positions.len > base {
        mesh_cap(m, base, segments, true);
        mesh_cap(m, base + segments + 1, segments, false);
    }
}

// Give each side its own normals and UV chart. Cyclically permuting the
// three axes keeps u cross v facing out on each of the six planes.
fn box(m: Mesh&, size: float3) {
    if !mesh_positive(size.x) || !mesh_positive(size.y) || !mesh_positive(size.z) { return; }
    // rectangle normalizes an edge cross product. Avoid a partial box
    // if just one pair of sides would overflow or underflow.
    let a = size * v(size.y, size.z, size.x);
    let d = a * a;
    let smallest = min(d.x, min(d.y, d.z));
    if !mesh_finite(d) || smallest == 0.0 { return; }
    let start = m.normals.len;
    let edges = [v(size.x, 0, 0), v(0, size.y, 0), v(0, 0, size.z)];
    for axis, k in edges {
        let u = edges[(k + 1) % 3];
        let up = edges[(k + 2) % 3];
        rectangle(m, axis * 0.5, u, up);
        rectangle(m, axis * -0.5, -u, up);
    }
    // A subnormal squared area loses precision during normalization.
    if smallest < 1.1754944e-38 {
        for &n in m.normals[start..] { n = normalize(n); }
    }
}

// Only sample the two bevels and the endpoints of the flat span. When the
// inner extent is zero the two bevels meet at one shared center row.
fn mesh_box_axis(half: f32, r: f32, n: i64) -> f32[>..] {
    var xs: f32[>..] = [];
    for i in n { xs.push(-half + r * i / n); }
    xs.push(r - half);
    if half > r { xs.push(half - r); }
    for i in n { xs.push(-xs[n - i - 1]); }
    return xs;
}

fn rounded_box(m: Mesh&, size: float3, radius: f32, segments: i64) {
    if !mesh_positive(size.x) || !mesh_positive(size.y) || !mesh_positive(size.z)
        || !is_finite(radius) || radius < 0.0 { return; }
    if radius == 0.0 || segments == 0 { box(m, size); return; }
    if segments < 0 { return; }
    let axis = [v(1, 0, 0), v(0, 1, 0), v(0, 0, 1)];
    let half = [size.x * 0.5, size.y * 0.5, size.z * 0.5];
    let r = min(radius, min(half[0], min(half[1], half[2])));
    let extent = max(half[0], max(half[1], half[2]));
    let step = r / segments;
    if extent - step == extent || !mesh_positive(r*r) { box(m, size); return; }
    let first = m.positions.len;
    let start = m.faces.len;
    // Each chart casts rays from the closest point on the shrunken box
    // through a sampled face. Adjacent charts agree exactly on every edge.
    for face in 6 {
        let k = face % 3;
        let x = (k + 1) % 3;
        let y = (k + 2) % 3;
        let dir: f32 = if face < 3 { 1.0 } else { -1.0 };
        let xs = mesh_box_axis(half[x], r, segments);
        let ys = mesh_box_axis(half[y], r, segments);
        let normal = axis[k] * dir;
        let right = axis[x] * dir;
        let up = axis[y];
        let base = m.positions.len;
        for b, j in ys {
            let b0 = clamp(b, r - half[y], half[y] - r);
            for a in xs {
                let a0 = clamp(a, r - half[x], half[x] - r);
                let q = normal * (half[k] - r) + right * a0 + up * b0;
                let p = normal * half[k] + right * a + up * b;
                let n = normalize(p - q);
                let uv = float2 { 0.5 + 0.5 * a / half[x], 0.5 + 0.5 * b / half[y] };
                mesh_vertex(m, q + n * r, n, uv);
            }
            if j > 0 {
                let row = base + j * xs.len;
                mesh_strip(m, row - xs.len, row, xs.len - 1);
            }
        }
    }

    // Check triangles only near the precision limits. Allow a factor of
    // 64 for compression at the corners and intermediate f32 rounding.
    var gap = step;
    for h in half { if h > r { gap = min(gap, h-r); } }
    let margin = gap / 64.0;
    let small = margin * margin;
    let large = 4.0 * extent * extent;
    if extent - margin < extent && mesh_positive(small*small) && mesh_positive(large*large) { return; }
    // Even distinct grid samples can coincide or reverse after projection
    // onto a fillet a few f32 steps wide. Discard just this append.
    for i in start..m.faces.len {
        let f = m.faces[i];
        let p = m.positions[f.x];
        let area = cross(m.positions[f.y] - p, m.positions[f.z] - p);
        if !mesh_positive(length_sq(area)) || dot(area, m.normals[f.x]) <= 0.0 ||
           dot(area, m.normals[f.y]) <= 0.0 || dot(area, m.normals[f.z]) <= 0.0 {
            m.positions.resize(first);
            m.normals.resize(first);
            m.uvs.resize(first);
            if m.uvs1.len > 0 { m.uvs1.resize(first); }
            if m.colors.len > 0 { m.colors.resize(first); }
            m.faces.resize(start);
            box(m, size);
            return;
        }
    }
}

// Share a single set of cap vertices around a fan. Caps have their own
// normals so the rim remains sharp, even with smooth sides.
fn mesh_cap(m: Mesh&, row: i64, sides: i64, reverse: bool) {
    var center = float3_0;
    for j in sides { center += m.positions[row + j]; }
    center /= sides;
    var area = float3_0;
    var radius: f32 = 0.0;
    for j in sides {
        let a = m.positions[row + j] - center;
        let b = m.positions[row + (j + 1) % sides] - center;
        area += cross(a, b);
        radius = max(radius, length_sq(a));
    }
    let n = mesh_unit(if reverse { -area } else { area }, float3_0);
    if n == float3_0 || !mesh_positive(radius) { return; }
    let u = normalize(m.positions[row] - center);
    let up = cross(n, u);
    let base = m.positions.len;
    let scale = 0.5 / sqrt(radius);
    mesh_vertex(m, center, n, float2 { 0.5, 0.5 });
    for j in sides {
        let p = m.positions[row + j];
        let d = (p - center) * scale;
        mesh_vertex(m, p, n, float2 { 0.5 + dot(d, u), 0.5 + dot(d, up) });
        let a = base + 1 + j;
        let b = base + 1 + (j + 1) % sides;
        if reverse { mesh_face(m, base, b, a); } else { mesh_face(m, base, a, b); }
    }
}

struct LoftOptions {
    closed_u: bool = true,  // join the two ends of each row
    closed_v: bool = false, // join the two end rows
    cap: bool = false,      // planar, convex end profiles
}

// Pass equally sized rows, flattened in [row * columns + column] order.
// The first dimension runs around a profile and the second along the loft.
// A closed dimension adds a matching seam at UV 1 automatically.
fn loft(m: Mesh&, points: const float3[:], columns: i64, options: LoftOptions) {
    if columns < 2 || (columns < 3 && options.closed_u) || points.len % columns != 0 { return; }
    let rows = points.len / columns;
    if rows < 2 || (rows < 3 && options.closed_v) { return; }
    for p in points { if !mesh_finite(p) { return; } }
    let nu = if options.closed_u { columns } else { columns - 1 };
    let nv = if options.closed_v { rows } else { rows - 1 };
    let stride = nu + 1;
    let base = m.positions.len;
    for i in 0..(nv + 1) {
        let row = (i % rows) * columns;
        let before = if options.closed_v { (i - 1) % rows } else { max(i - 1, 0) };
        let after = if options.closed_v { (i + 1) % rows } else { min(i + 1, nv) };
        for j in 0..stride {
            let k = j % columns;
            let left = if options.closed_u { (j - 1) % columns } else { max(j - 1, 0) };
            let right = if options.closed_u { (j + 1) % columns } else { min(j + 1, nu) };
            let u = points[row + right] - points[row + left];
            let up = points[after * columns + k] - points[before * columns + k];
            let n = mesh_unit(cross(u, up), v(0, 1, 0));
            let uv = float2 { (j as f32) / nu, (i as f32) / nv };
            mesh_vertex(m, points[row + k], n, uv);
        }
        if i > 0 {
            let current = base + i * stride;
            mesh_strip(m, current - stride, current, nu);
        }
    }
    if options.cap && options.closed_u && !options.closed_v {
        mesh_cap(m, base, columns, true);
        mesh_cap(m, base + nv * stride, columns, false);
    }
}

// One cross section of a round tube. Radius may vary along the curve.
struct SweepPoint { center: float3, radius: f32 }

struct MeshFrame {
    section: SweepPoint,
    distance: f32 = 0.0,
    tangent: float3 = float3_0,
    right: float3 = float3_0,
    slope: f32 = 0.0,
}

// Shortest rotation between adjacent tangent vectors, with no added roll.
// Normalizing the projection at each step bounds accumulated roundoff.
fn mesh_transport(right: float3, from_t: float3, to_t: float3) -> float3 {
    let v_sum = from_t + to_t;
    let v2 = length_sq(v_sum);
    var result = right;
    if v2 > 1e-10 { result -= v_sum * (2.0 * dot(v_sum, right) / v2); }
    return mesh_unit(result - to_t * dot(result, to_t), right);
}

fn sweep(m: Mesh&, path: const SweepPoint[:], sides: i64, cap: bool) {
    if path.len < 2 || sides < 3 { return; }
    var frames: MeshFrame[>..] = [];
    var total: f32 = 0.0;
    for p in path {
        if !mesh_positive(p.radius) || !mesh_finite(p.center) { return; }
        if frames.len > 0 {
            let len = distance(p.center, frames[frames.len - 1].section.center);
            if len == 0.0 { continue; }
            total += len;
        }
        frames.push(MeshFrame { section: p, distance: total });
    }
    if !mesh_positive(total) { return; }
    let last = frames.len - 1;
    let closed = frames[0].section.center == frames[last].section.center;
    if closed && (last < 3 || frames[0].section.radius != frames[last].section.radius) { return; }

    for i in frames.len {
        let lo = if i > 0 { i - 1 } else if closed { last - 1 } else { 0 };
        let hi = if i < last { i + 1 } else if closed { 1 } else { last };
        let p = frames[lo].section;
        let q = frames[hi].section;
        let a = frames[i].section.center - p.center;
        let b = q.center - frames[i].section.center;
        let t = mesh_unit(mesh_unit(a, float3_0) + mesh_unit(b, float3_0), float3_0);
        // Cusps have no well-defined cross section.
        if t == float3_0 { return; }
        frames[i].tangent = t;
        frames[i].slope = (q.radius - p.radius) / (length(a) + length(b));
        if i == 0 {
            let axis = if abs(t.y) < 0.9 { v(0, 1, 0) } else { v(0, 0, 1) };
            frames[i].right = normalize(cross(t, axis));
        } else {
            let prev = frames[i - 1];
            frames[i].right = mesh_transport(prev.right, prev.tangent, t);
        }
    }

    // Transport may leave a closed tube with a twist. Distribute that roll
    // over the path length and make both sides of the UV seam bit-identical.
    var roll: f32 = 0.0;
    if closed {
        let t = frames[0].tangent;
        let a = frames[last].right;
        let b = frames[0].right;
        roll = trig::atan2(dot(t, cross(a, b)), dot(a, b));
    }
    let ring = mesh_circle(sides);
    let base = m.positions.len;
    for frame, i in frames {
        let t = frame.tangent;
        let w = frame.distance / total;
        var right = frame.right;
        if closed {
            right = if i == last { frames[0].right }
                    else { right * trig::cos(roll * w) + cross(t, right) * trig::sin(roll * w) };
        }
        let up = cross(t, right);
        for d, j in ring {
            let radial = right * d.x + up * d.y;
            let p = frame.section.center + radial * frame.section.radius;
            let n = mesh_unit(radial - t * frame.slope, radial);
            mesh_vertex(m, p, n, float2 { (j as f32) / sides, w });
        }
        if i > 0 {
            let row = base + i * ring.len;
            mesh_strip(m, row - ring.len, row, sides);
        }
    }
    if cap && !closed {
        mesh_cap(m, base, sides, true);
        mesh_cap(m, base + last * ring.len, sides, false);
    }
}

fn sweep(m: Mesh&, path: const float3[:], radius: f32, sides: i64, cap: bool) {
    var sections: SweepPoint[>..] = [];
    for p in path { sections.push(SweepPoint { p, radius }); }
    sweep(m, sections, sides, cap);
}

// Uniform Catmull-Rom interpolation through a chain of control points.
// Duplicate endpoint controls give a one-sided tangent at an open end.
fn spline(points: const float3[:], steps: i64, closed: bool) -> float3[>..] {
    var samples: float3[>..] = [];
    let n = points.len;
    if n < 2 || (closed && n < 3) || steps < 1 { return samples; }
    let last = if closed { n } else { n - 1 };
    for i in last {
        let a = points[if closed { (i - 1) % n } else { max(0, i - 1) }];
        let b = points[i];
        let c = points[(i + 1) % n];
        let d = points[if closed { (i + 2) % n } else { min(i + 2, n - 1) }];
        let c1 = (c - a) * 0.5;
        let c2 = a - b * 2.5 + c * 2.0 - d * 0.5;
        let c3 = (d - a) * 0.5 + (b - c) * 1.5;
        for j in steps {
            let t = (j as f32) / steps;
            samples.push(b + (c1 + (c2 + c3 * t) * t) * t);
        }
    }
    samples.push(points[last % n]);
    return samples;
}

// Share one midpoint per indexed edge. Edges split at a UV seam or a hard
// normal have distinct endpoint indices and therefore stay split.
fn mesh_midpoint(m: Mesh&, mids: dictionary<i64, i32>&, a: i32, b: i32) -> i32 {
    let lo: i64 = min(a, b);
    let hi: i64 = max(a, b);
    let key = (lo << 32) | hi;
    let next = m.positions.len as i32;
    let index = get_or_insert(mids, key, next);
    if index == next {
        m.positions.push((m.positions[a] + m.positions[b]) * 0.5);
        m.normals.push(mesh_unit(m.normals[a] + m.normals[b], m.normals[a]));
        m.uvs.push((m.uvs[a] + m.uvs[b]) * 0.5);
        if m.uvs1.len > 0 { m.uvs1.push((m.uvs1[a]+m.uvs1[b])*0.5); }
        if m.colors.len > 0 { m.colors.push((m.colors[a]+m.colors[b])*0.5); }
    }
    return index;
}

// Each pass splits every triangle into four, preserving the original surface.
fn subdivide(m: Mesh&, levels: i64) {
    if levels < 1 || m.faces.len == 0 { return; }
    var mids = dictionary<i64, i32> {};
    for pass in levels {
        if pass > 0 { mids.clear(); }
        let count = m.faces.len;
        for i in count {
            let f = m.faces[i];
            let ab = mesh_midpoint(m, mids, f.x, f.y);
            let bc = mesh_midpoint(m, mids, f.y, f.z);
            let ca = mesh_midpoint(m, mids, f.z, f.x);
            m.faces[i] = int3 { ab, bc, ca };
            m.faces.push(int3 { f.x, ab, ca });
            m.faces.push(int3 { f.y, bc, ab });
            m.faces.push(int3 { f.z, ca, bc });
        }
    }
}

// Smooth shading over shared indices after editing positions by hand.
fn recompute_normals(m: Mesh&) {
    var sums: float3[>..] = [];
    sums.resize(m.positions.len, float3_0);
    for f in m.faces {
        let n = cross(m.positions[f.y] - m.positions[f.x], m.positions[f.z] - m.positions[f.x]);
        sums[f.x] += n;
        sums[f.y] += n;
        sums[f.z] += n;
    }
    for n, i in sums { m.normals[i] = mesh_unit(n, m.normals[i]); }
}

// Twist around Y. Transform normals by the inverse transpose of the local
// Jacobian, preserving smooth seams and sharp creases without a second pass.
fn twist(m: Mesh&, radians_per_unit: f32) {
    if !is_finite(radians_per_unit) || radians_per_unit == 0.0 { return; }
    for p, i in m.positions {
        let a = p.y * radians_per_unit;
        let s = trig::sin(a);
        let c = trig::cos(a);
        let q = v(p.x * c + p.z * s, p.y, p.z * c - p.x * s);
        let n = m.normals[i];
        let x = n.x * c + n.z * s;
        let z = n.z * c - n.x * s;
        let y = n.y - radians_per_unit * (q.z * x - q.x * z);
        m.positions[i] = q;
        m.normals[i] = mesh_unit(v(x, y, z), n);
    }
}
