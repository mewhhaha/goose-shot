// Fixed-time effects. Every sample is a function of scene controls and time.
// No global random stream or previous frame is required.
namespace sim;
import .mesh;

struct Sphere { center: float3, radius: f32 }

struct Physics {
    gravity: float3 = float3 { 0, -9.81, 0 },
    wind: float3 = float3_0,    // air velocity for linear drag
    drag: f32 = 0.0,             // inverse seconds
    ground: bool = false,
    floor_y: f32 = 0.0,
    spheres: Sphere[..8] = [],
    bounce: f32 = 0.35,
    friction: f32 = 0.15,
    hz: i64 = 120,
}

struct Emitter {
    count: i64 = 100,
    seed: u64 = 1,
    origin: float3 = float3_0,
    jitter: float3 = float3_0,   // independent position half-ranges
    velocity: float3 = float3 { 0, 3, 0 },
    spread: float3 = float3 { 1, 1, 1 },
    start: f32 = 0.0,
    duration: f32 = 1.0,         // zero gives a simultaneous burst
    lifetime: f32 = 2.0,
    radius: f32 = 0.02,
}

struct Particle {
    id: i64,
    position: float3,
    velocity: float3,
    age: f32,
    lifetime: f32,
    radius: f32,
}

// Exact free flight under gravity and linear drag toward a constant wind.
// Integrating both position and velocity makes the collision-free case
// independent of frame rate. A series avoids cancellation near zero drag.
struct Motion {
    keep: f32,
    travel: f32,
    dv: float3,
    dp: float3,
}

fn motion(w: const Physics&, dt: f32) -> Motion {
    let drag = max(w.drag, 0.0);
    let z = drag * dt;
    let accel = w.gravity + w.wind * drag;
    var travel: f32 = 0.0;
    var fall: f32 = 0.0;
    var keep: f32 = 1.0;
    if z < 0.05 {
        travel = dt * (1.0 + z * (-0.5 + z * (1.0 / 6.0 + z * (-1.0 / 24.0 + z / 120.0))));
        fall = dt * dt * (0.5 + z * (-1.0 / 6.0 + z * (1.0 / 24.0 - z / 120.0)));
        keep = 1.0 - drag * travel;
    } else {
        keep = trig::exp2(-z * 1.44269504089);
        travel = (1.0 - keep) / drag;
        fall = (dt - travel) / drag;
    }
    Motion { keep, travel, accel * travel, accel * fall }
}

struct Contact {
    fraction: f32 = 1.0,
    normal: float3 = float3_0,
}

// First impact along the step. Testing the whole chord catches fast particles
// even when both sampled endpoints lie outside a small sphere.
fn contact(w: const Physics&, p: float3, move: float3, r: f32) -> Contact {
    var hit = Contact {};
    if w.ground && move.y < 0.0 && p.y + move.y <= w.floor_y + r {
        hit = Contact { max(0.0, (w.floor_y + r - p.y) / move.y), v(0, 1, 0) };
    }
    let speed2 = length_sq(move);
    if speed2 == 0.0 { return hit; }
    for body in w.spheres {
        if body.radius <= 0.0 { continue; }
        let d = p - body.center;
        let approach = -dot(d, move);
        if approach <= 0.0 { continue; }
        let radius = body.radius + r;
        let c = length_sq(d) - radius * radius;
        let discriminant = approach * approach - speed2 * c;
        if discriminant <= 0.0 { continue; }
        let t = max(0.0, c / (approach + sqrt(discriminant)));
        if t <= hit.fraction {
            hit = Contact { t, mesh_unit(d + move * t, v(0, 1, 0)) };
        }
    }
    return hit;
}

// Project overlaps, including points emitted inside an obstacle. A point at
// the exact center of a sphere takes a deterministic upward escape direction.
fn project(w: const Physics&, p: float3&, radius: f32) -> float3 {
    var normal = float3_0;
    for body in w.spheres {
        if body.radius <= 0.0 { continue; }
        let delta = p - body.center;
        let r = body.radius + radius;
        if length_sq(delta) < r * r {
            normal = mesh_unit(delta, v(0, 1, 0));
            p = body.center + normal * r;
        }
    }
    if w.ground && p.y < w.floor_y + radius {
        p.y = w.floor_y + radius;
        normal = v(0, 1, 0);
    }
    return normal;
}

fn deflect(value: float3, normal: float3, bounce: f32, friction: f32) -> float3 {
    let incoming = dot(value, normal);
    if incoming >= 0.0 { return value; }
    let along = normal * incoming;
    (value - along) * (1.0 - friction) - along * bounce
}

fn particle_step(p: Particle&, w: const Physics&, step: Motion) {
    var move = p.velocity * step.travel + step.dp;
    p.velocity = p.velocity * step.keep + step.dv;
    for impact in 4 {
        let hit = contact(w, p.position, move, p.radius);
        p.position += move * hit.fraction;
        if hit.normal == float3_0 { break; }
        let incoming = -dot(p.velocity, hit.normal);
        // Suppress tiny gravity-driven rebounds at rest.
        let settle = 1.1 * abs(dot(step.dv, hit.normal));
        let bounce = if incoming < settle { 0.0 } else { clamp(w.bounce, 0.0, 1.0) };
        let friction = clamp(w.friction, 0.0, 1.0);
        move = deflect(move * (1.0 - hit.fraction), hit.normal, bounce, friction);
        p.velocity = deflect(p.velocity, hit.normal, bounce, friction);
        if length_sq(move) < 1e-16 { break; }
    }
    project(w, p.position, p.radius);
}

fn random_offset(r: rng&, half: float3) -> float3 {
    let x = rand_f32(r);
    let y = rand_f32(r);
    let z = rand_f32(r);
    (v(x, y, z) * 2.0 - float3_1) * half
}

// Return live particles in stable ID order. Lifetime and emission windows
// are half-open. ID determines both random offsets, even on a direct seek.
fn particles(e: Emitter, w: Physics, time: f32) -> Particle[>..] {
    var out: Particle[>..] = [];
    let elapsed = time - e.start;
    if !is_finite(elapsed) || e.count <= 0 || !mesh_positive(e.lifetime) || e.duration < 0.0
        || !is_finite(e.duration) || elapsed < 0.0 || elapsed >= e.duration + e.lifetime { return out; }
    let collide = w.ground || w.spheres.len > 0;
    let hz = max(w.hz, 1);
    let dt: f32 = 1.0 / hz;
    let full = motion(w, dt);
    var first = 0;
    var last = e.count;
    if e.duration > 0.0 {
        // Conservative bounds leave one ID of margin for rounded birth times.
        let low: f64 = max(elapsed - e.lifetime, 0.0);
        let high: f64 = min(elapsed, e.duration);
        first = max(0, floor(low * e.count / e.duration) as i64 - 1);
        last = min(e.count, floor(high * e.count / e.duration) as i64 + 2);
    }
    for i in first..last {
        let age = elapsed - e.duration * i / e.count;
        if age < 0.0 || age >= e.lifetime { continue; }
        var r = rng { hash_combine(hash(e.seed), hash(i)) };
        let start = e.origin + random_offset(r, e.jitter);
        let velocity = e.velocity + random_offset(r, e.spread);
        var p = Particle { i, start, velocity, age, e.lifetime, max(0.0, e.radius) };
        if collide {
            project(w, p.position, p.radius);
            let steps = floor(age * hz) as i64;
            for k in steps { particle_step(p, w, full); }
            let tail = age - dt * steps;
            if tail > 0.0 { particle_step(p, w, motion(w, tail)); }
        } else {
            let step = motion(w, age);
            p.position += p.velocity * step.travel + step.dp;
            p.velocity = p.velocity * step.keep + step.dv;
        }
        out.push(p);
    }
    return out;
}

// A parametric rectangle with row zero along the top. Across and down are
// full span vectors. Pin the entire top row, selected (column,row) pairs,
// or both. Stiffness is the fraction corrected per solver iteration.
struct Cloth {
    origin: float3 = float3 { -1.0, 1.8, 0 },
    across: float3 = float3 { 2, 0, 0 },
    down: float3 = float3 { 0, -1.5, 0 },
    columns: i64 = 17,
    rows: i64 = 13,
    pin_top: bool = true,
    pins: int2[..32] = [],
    iterations: i64 = 5,
    structural: f32 = 0.95,
    shear: f32 = 0.6,
    bend: f32 = 0.12,
    radius: f32 = 0.01,
}

struct Link {
    a: i32, b: i32,
    rest: f32,
    weight_a: f32,
    weight_b: f32,
}

// An optional caller-owned cache for sampling a forward run of frames.
root struct ClothState {
    spec: Cloth = Cloth {},
    physics: Physics = Physics {},
    tick: i64 = 0,
    positions: float3[>..] = [],
    previous: float3[>..] = [],
    velocity: float3[>..] = [],
    contacts: float3[>..] = [],
    pinned: bool[>..] = [],
    links: Link[>..] = [],
}

fn link(state: ClothState&, a: i64, b: i64, strength: f32) {
    if strength <= 0.0 || (state.pinned[a] && state.pinned[b]) { return; }
    let rest = distance(state.positions[a], state.positions[b]);
    let amount = clamp(strength, 0.0, 1.0);
    let movable = if state.pinned[a] || state.pinned[b] { amount } else { amount * 0.5 };
    let wa = if state.pinned[a] { 0.0 } else { movable };
    let wb = if state.pinned[b] { 0.0 } else { movable };
    state.links.push(Link { a as i32, b as i32, rest, wa, wb });
}

fn reset(state: ClothState&, c: const Cloth&, w: const Physics&) {
    state.spec = c;
    state.physics = w;
    state.tick = 0;
    state.positions.clear();
    state.previous.clear();
    state.velocity.clear();
    state.contacts.clear();
    state.pinned.clear();
    state.links.clear();
    let cols = c.columns;
    for y in c.rows {
        let row = c.origin + c.down * ((y as f32) / (c.rows - 1));
        for x in cols {
            let p = row + c.across * ((x as f32) / (cols - 1));
            state.positions.push(p);
            state.previous.push(p);
            state.pinned.push(c.pin_top && y == 0);
        }
    }
    for pin in c.pins {
        if pin.x >= 0 && pin.y >= 0 && pin.x < cols && pin.y < c.rows {
            state.pinned[pin.y * cols + pin.x] = true;
        }
    }
    state.velocity.resize(cols * c.rows, float3_0);
    state.contacts.resize(cols * c.rows, float3_0);
    for y in c.rows {
        for x in cols {
            let i = y * cols + x;
            if x > 0 { link(state, i - 1, i, c.structural); }
            if y > 0 { link(state, i - cols, i, c.structural); }
            if x > 0 && y > 0 {
                link(state, i - cols - 1, i, c.shear);
                link(state, i - cols, i - 1, c.shear);
            }
            if x > 1 { link(state, i - 2, i, c.bend); }
            if y > 1 { link(state, i - cols * 2, i, c.bend); }
        }
    }
}

fn relax(points: float3[:], constraint: Link) {
    let edge = points[constraint.b] - points[constraint.a];
    let len2 = length_sq(edge);
    if len2 < 1e-20 { return; }
    let delta = edge * (1.0 - constraint.rest / sqrt(len2));
    points[constraint.a] += delta * constraint.weight_a;
    points[constraint.b] -= delta * constraint.weight_b;
}

fn advance(state: ClothState&, step: Motion) {
    let c .= state.spec;
    let w .= state.physics;
    let hz = max(w.hz, 1);
    let r = max(0.0, c.radius);
    let collide = w.ground || w.spheres.len > 0;
    let points = state.positions[..];
    for &p, i in points {
        if state.pinned[i] { continue; }
        state.previous[i] = p;
        let delta = state.velocity[i] * step.travel + step.dp;
        if collide {
            let hit = contact(w, p, delta, r);
            state.contacts[i] = hit.normal;
            // Keep tangential travel after contact to let the cloth slide.
            p += delta * hit.fraction;
            p += deflect(delta * (1.0 - hit.fraction), hit.normal, 0.0, 0.0);
        } else {
            p += delta;
        }
    }

    // Alternate sweep direction to limit directional bias. Project contacts
    // after each solve so stretching a link cannot undo collision response.
    let n = state.links.len;
    for iteration in max(1, c.iterations) {
        let reverse = ((state.tick + iteration) & 1) != 0;
        for i in n {
            let index = if reverse { n - 1 - i } else { i };
            relax(points, state.links[index]);
        }
        if collide {
            for &p, i in points {
                if state.pinned[i] { continue; }
                let normal = project(w, p, r);
                if normal != float3_0 { state.contacts[i] = normal; }
            }
        }
    }

    for p, i in points {
        if state.pinned[i] { continue; }
        // The chord velocity alone would discard half of each gravity
        // increment. Apply only the constraint displacement to free flight.
        let free = state.velocity[i] * step.keep + step.dv;
        let expected = state.previous[i] + (state.velocity[i] * step.travel + step.dp);
        var speed = free + (p - expected) * hz;
        let normal = state.contacts[i];
        if normal != float3_0 {
            let incoming = -dot(free, normal);
            let settle = 1.1 * abs(dot(step.dv, normal));
            let rebound = if incoming > settle { incoming * clamp(w.bounce, 0.0, 1.0) } else { 0.0 };
            let tangent = speed - normal * dot(speed, normal);
            speed = tangent * (1.0 - clamp(w.friction, 0.0, 1.0))
                    + normal * max(rebound, dot(speed, normal));
        }
        state.velocity[i] = speed;
    }
    state.tick += 1;
}

// Exact pins, two-sided geometry with front normal down cross across,
// and a [0,1] UV chart. Only the newly appended grid receives new normals.
fn cloth_mesh(m: Mesh&, state: ClothState&, blend: f32) {
    let c .= state.spec;
    let cols = c.columns;
    let base = m.positions.len;
    let front = mesh_unit(cross(c.down, c.across), v(0, 0, 1));
    for y in c.rows {
        for x in cols {
            let i = y * cols + x;
            var p = state.positions[i];
            if blend < 1.0 && !state.pinned[i] {
                p = lerp(state.previous[i], p, blend);
                project(state.physics, p, max(c.radius, 0.0));
            }
            let u = (x as f32) / (cols - 1);
            let w = (y as f32) / (c.rows - 1);
            mesh_vertex(m, p, front, float2 { u, 1.0 - w });
        }
        if y != 0 {
            let row = base + y * cols;
            mesh_strip(m, row, row - cols, cols - 1);
        }
    }
    let pos = m.positions[base..];
    for y in c.rows {
        for x in cols {
            let i = y * cols + x;
            let right = pos[y * cols + min(x + 1, cols - 1)] - pos[y * cols + max(0, x - 1)];
            let down = pos[min(y + 1, c.rows - 1) * cols + x] - pos[max(0, y - 1) * cols + x];
            m.normals[base + i] = mesh_unit(cross(down, right), front);
        }
    }
}

fn cloth(m: Mesh&, state: ClothState&, c: Cloth, w: Physics, time: f32) {
    if c.columns < 2 || c.rows < 2 || !mesh_positive(length_sq(cross(c.across, c.down)))
        || !mesh_finite(c.origin) || !is_finite(time) { return; }
    let hz = max(w.hz, 1);
    let ticks = max(time, 0.0) * hz;
    let target = ceil(ticks) as i64;
    if state.positions.len == 0 || state.tick > target || state.spec != c || state.physics != w {
        reset(state, c, w);
    }
    if target > state.tick {
        let step = motion(w, 1.0 / hz);
        while state.tick < target { advance(state, step); }
    }
    cloth_mesh(m, state, 1.0 - (target - ticks));
}

fn cloth(m: Mesh&, c: Cloth, w: Physics, time: f32) {
    var state = ClothState {};
    cloth(m, state, c, w, time);
}
