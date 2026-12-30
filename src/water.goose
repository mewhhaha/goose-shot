// Linear, constant-depth surface waves on an XZ grid. Heights are offsets
// from the rest plane. Time, damping and vertical impulses use seconds.
namespace water;
import .mesh;
import .sim_clock;

struct Drop {
    time: f32,
    center: float2, // world XZ
    radius: f32,
    speed: f32,    // signed vertical impulse at the center
}

struct Barrier {
    center: float2, // world XZ
    size: float2,   // full width and depth
}

struct Pool {
    center: float3 = float3_0,
    width: f32 = 4.0,
    depth: f32 = 3.0,
    columns: i64 = 129,
    rows: i64 = 97,
    mean_depth: f32 = 0.16,
    gravity: f32 = 9.81,
    damping: f32 = 0.7,
    hz: i64 = 90,
    drops: Drop[..64] = [],
    barriers: Barrier[..16] = [],
}

// Split the wet grid once. The common case advances contiguous runs with
// a branch-free five-point stencil. Edges address themselves across a wall,
// giving a zero normal flux both at the rim and at internal obstacles.
struct Span { first: i64, end: i64 }
struct Edge { i: i64, left: i64, right: i64, up: i64, down: i64 }

root struct State {
    pool: Pool = Pool {},
    hz: i64 = 0,
    tick: i64 = 0,
    first_drop: i64 = 0,
    dx: f32 = 0.0, dz: f32 = 0.0,
    cx: f32 = 0.0, cz: f32 = 0.0,
    keep: f32 = 0.0,
    impulse_dt: f32 = 0.0,
    blend: f32 = 1.0,
    even: f32[>..] = [],
    odd: f32[>..] = [],
    wet: bool[>..] = [],
    spans: Span[>..] = [],
    edges: Edge[>..] = [],
    drop_ticks: i64[..64] = [],
}

// c = sqrt(g * mean_depth). Leave a 10% margin below the two-dimensional
// Courant limit and resolve the damping time with at least one step.
fn frequency(p: const Pool&) -> i64 {
    if p.columns < 2 || p.rows < 2 || p.columns > 2147483647 / p.rows || p.hz < 1
        || !mesh_positive(p.width) || !mesh_positive(p.depth) || !mesh_positive(p.mean_depth)
        || !mesh_positive(p.gravity) || !is_finite(p.damping) || p.damping < 0.0
        || !mesh_finite(p.center) { return 0; }
    let ix = (p.columns - 1) / (p.width as f64);
    let iz = (p.rows - 1) / (p.depth as f64);
    let rate = ceil(sqrt((p.gravity as f64) * p.mean_depth * (ix*ix + iz*iz)) / 0.9);
    let minimum = max(rate, ceil(p.damping as f64));
    if !(minimum < 9.22e18) { return 0; }
    return max(p.hz, minimum as i64);
}

fn open(p: const Pool&, x: f32, z: f32) -> bool {
    for box in p.barriers {
        if abs(x - box.center.x) <= 0.5 * box.size.x &&
           abs(z - box.center.y) <= 0.5 * box.size.y { return false; }
    }
    return true;
}

fn layout(s: State&) {
    let p .= s.pool;
    let n = p.columns;
    let x0 = p.center.x - 0.5 * p.width;
    let z0 = p.center.z - 0.5 * p.depth;
    s.wet.clear();
    s.spans.clear();
    s.edges.clear();
    for row in p.rows {
        for col in n { s.wet.push(open(p, x0 + col * s.dx, z0 + row * s.dz)); }
    }
    for row in p.rows {
        var start = -1;
        for col in n {
            let i = row * n + col;
            if s.wet[i] {
                let a = if col > 0 && s.wet[i - 1] { i - 1 } else { i };
                let b = if col + 1 < n && s.wet[i + 1] { i + 1 } else { i };
                let c = if row > 0 && s.wet[i - n] { i - n } else { i };
                let d = if row + 1 < p.rows && s.wet[i + n] { i + n } else { i };
                if a != i && b != i && c != i && d != i {
                    if start < 0 { start = i; }
                    continue;
                }
                s.edges.push(Edge { i, a, b, c, d });
            }
            if start >= 0 { s.spans.push(Span { start, i }); start = -1; }
        }
    }
}

fn prepare(s: State&, p: const Pool&) -> bool {
    let hz = frequency(p);
    if hz == 0 { return false; }
    for box in p.barriers {
        if !is_finite(box.center.x) || !is_finite(box.center.y)
            || !mesh_positive(box.size.x) || !mesh_positive(box.size.y) { return false; }
    }
    var first = 9223372036854775807;
    var steps: i64[..64] = [];
    for d in p.drops {
        let tick = sim::tick_at(d.time,hz);
        if !is_finite(d.time) || d.time < 0.0 || !(tick < 9.22e18)
            || !is_finite(d.center.x) || !is_finite(d.center.y)
            || !mesh_positive(d.radius) || !is_finite(d.speed) { return false; }
        steps.push(ceil(tick) as i64);
        if d.speed != 0.0 { first = min(first,steps[steps.len-1]); }
    }
    let dx = p.width / (p.columns - 1);
    let dz = p.depth / (p.rows - 1);
    if dx <= 0.0 || dz <= 0.0 { return false; }
    s.pool = p;
    s.hz = hz;
    s.first_drop = first;
    s.drop_ticks = steps;
    s.dx = dx;
    s.dz = dz;
    // Centered time differences for h_tt + damping*h_t = c^2 Laplacian(h).
    let dt: f64 = 1.0 / hz;
    let half = 0.5 * p.damping * dt;
    let k = p.gravity * dt * p.mean_depth * dt / (1.0 + half);
    s.cx = (k / dx / dx) as f32;
    s.cz = (k / dz / dz) as f32;
    s.keep = ((1.0 - half) / (1.0 + half)) as f32;
    s.impulse_dt = (dt / (1.0 + half)) as f32;
    layout(s);
    s.even.clear();
    s.odd.clear();
    s.even.resize(p.rows * p.columns, 0.0);
    s.odd.resize(p.rows * p.columns, 0.0);
    s.tick = 0;
    return true;
}

// A compact pulse has a central lobe and a compensating annulus. Recompute
// their balance on the actual wet samples so a clipped drop adds no bulk
// vertical velocity to the pool. The pulse and its slope vanish at the rim.
fn disturb(s: const State&, dst: f32[:], d: Drop) {
    let p .= s.pool;
    if d.speed == 0.0 || !open(p, d.center.x, d.center.y) { return; }
    let x = d.center.x - (p.center.x - p.width * 0.5);
    let z = d.center.y - (p.center.z - p.depth * 0.5);
    let left = floor(clamp((x - d.radius) / s.dx, 0.0, p.columns - 1.0)) as i64;
    let right = ceil(clamp((x + d.radius) / s.dx, 0.0, p.columns - 1.0)) as i64;
    let top = floor(clamp((z - d.radius) / s.dz, 0.0, p.rows - 1.0)) as i64;
    let bottom = ceil(clamp((z + d.radius) / s.dz, 0.0, p.rows - 1.0)) as i64;
    var sum: f64 = 0.0;
    var moment: f64 = 0.0;
    var bias: f32 = 0.0;
    for pass in 2 {
        for row in top..bottom+1 {
            let v0 = (row * s.dz - z) / d.radius;
            for col in left..right+1 {
                let i = row * p.columns + col;
                let u = (col * s.dx - x) / d.radius;
                let q = u*u + v0*v0;
                if q >= 1.0 || !s.wet[i] { continue; }
                let w = (1.0 - q) * (1.0 - q) * (1.0 - q);
                if pass == 0 { sum += w; moment += w * q; }
                else { dst[i] += s.impulse_dt * d.speed * w * (bias - 5.0 * q); }
            }
        }
        if sum == 0.0 { return; }
        bias = (5.0 * moment / sum) as f32;
    }
}

fn step(s: const State&, h: const f32[:], out: f32[:]) {
    let n = s.pool.columns;
    let cx = s.cx;
    let cz = s.cz;
    let keep = s.keep;
    for span in s.spans {
        for i in span.first..span.end {
            let a = h[i];
            out[i] = a + keep * (a - out[i]) + cx * (h[i-1] + h[i+1] - 2.0*a)
                   + cz * (h[i-n] + h[i+n] - 2.0*a);
        }
    }
    for e in s.edges {
        let a = h[e.i];
        out[e.i] = a + keep * (a - out[e.i]) + cx * (h[e.left] + h[e.right] - 2.0*a)
                 + cz * (h[e.up] + h[e.down] - 2.0*a);
    }
    for tick,i in s.drop_ticks {
        if tick == s.tick { disturb(s,out,s.pool.drops[i]); }
    }
}

fn advance(s: State&) {
    if (s.tick & 1) == 0 { step(s, s.even, s.odd); }
    else { step(s, s.odd, s.even); }
    s.tick++;
}

fn solve(s: State&, p: const Pool&, time: f32) -> bool {
    if !is_finite(time) { return false; }
    if s.hz == 0 || p != s.pool { if !prepare(s, p) { return false; } }
    let ticks = sim::tick_at(max(0.0,time),s.hz);
    if !(ticks < 9.22e18) { return false; }
    let target = ceil(ticks) as i64;
    if target < s.tick {
        for &h in s.even { h = 0.0; }
        for &h in s.odd { h = 0.0; }
        s.tick = 0;
    }
    if s.tick < s.first_drop { s.tick = min(target, s.first_drop); }
    while s.tick < target { advance(s); }
    s.blend = (1.0 - (target - ticks)) as f32;
    return true;
}

inline fn elevation(s: const State&, i: i64) -> f32 {
    if (s.tick & 1) == 0 { lerp(s.odd[i], s.even[i], s.blend) }
    else { lerp(s.even[i], s.odd[i], s.blend) }
}

// Bilinear world-space height, useful for placing a small floating object.
// Return false outside the surface or on a cell cut away by a barrier.
fn height(s: const State&, xz: float2) -> f32, bool {
    let p .= s.pool;
    if s.hz <= 0 { return 0.0, false; }
    let x = xz.x - p.center.x + p.width * 0.5;
    let z = xz.y - p.center.z + p.depth * 0.5;
    if !(x >= 0.0 && x <= p.width && z >= 0.0 && z <= p.depth) { return p.center.y, false; }
    let u = min(x / s.dx, p.columns - 1.0);
    let v0 = min(z / s.dz, p.rows - 1.0);
    let col = min(p.columns - 2, floor(u) as i64);
    let row = min(p.rows - 2, floor(v0) as i64);
    let a = row * p.columns + col;
    let b = a + p.columns;
    if !s.wet[a] || !s.wet[a+1] || !s.wet[b] || !s.wet[b+1] { return p.center.y, false; }
    let lo = lerp(elevation(s, a), elevation(s, a + 1), u - col);
    let hi = lerp(elevation(s, b), elevation(s, b + 1), u - col);
    return p.center.y + lerp(lo, hi, v0 - row), true;
}

fn surface(m: Mesh&, s: State&, p: const Pool&, time: f32) -> bool {
    if p.columns < 2 || p.rows < 2 || p.columns > (2147483647 - m.positions.len) / p.rows
        || !solve(s, p, time) { return false; }
    let n = p.columns;
    let base = m.positions.len;
    let up = v(0, 1, 0);
    let x0 = p.center.x - 0.5 * p.width;
    let z0 = p.center.z - 0.5 * p.depth;
    for row in p.rows {
        let first = row * n;
        let y = (row as f32) / (p.rows - 1);
        for col in n {
            let x = (col as f32) / (n - 1);
            let pos = v(x0 + col * s.dx, p.center.y + elevation(s, first + col), z0 + row * s.dz);
            mesh_vertex(m, pos, up, float2 { x, 1.0 - y });
        }
        if row == 0 { continue; }
        if p.barriers.len == 0 { mesh_strip(m, base + first, base + first - n, n - 1); }
        else {
            for i in first..first+n-1 {
                if s.wet[i] && s.wet[i+1] && s.wet[i-n] && s.wet[i-n+1] {
                    mesh_strip(m, base+i, base+i-n, 1);
                }
            }
        }
    }
    let pos = m.positions[base..];
    let norm = m.normals[base..];
    let ix = 0.5 / s.dx;
    let iz = 0.5 / s.dz;
    for span in s.spans {
        for i in span.first..span.end {
            let a = (pos[i-1].y - pos[i+1].y) * ix;
            let b = (pos[i-n].y - pos[i+n].y) * iz;
            norm[i] = mesh_unit(v(a, 1, b), up);
        }
    }
    for e in s.edges {
        let a = (pos[e.left].y - pos[e.right].y) * ix;
        let b = (pos[e.up].y - pos[e.down].y) * iz;
        norm[e.i] = mesh_unit(v(a, 1, b), up);
    }
    return true;
}

fn surface(m: Mesh&, p: const Pool&, time: f32) -> bool {
    var s = State {};
    return surface(m, s, p, time);
}
