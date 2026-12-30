// Rigid spheres and oriented boxes. A fixed animation clock owns the
// substeps, contact history and interpolation, independent of render order.
namespace rigid;
import .world;
import .rigid_balance;
import .sim_clock;

enum Shape {
    Sphere { radius: f32 },
    Box { half: float3 },
}

struct Body {
    shape: Shape,
    position: float3 = float3_0,
    rotation: floatq = floatq_identity,
    velocity: float3 = float3_0,
    angular_velocity: float3 = float3_0, // radians per second in world space
    mass: f32 = 1.0,                    // zero fixes the body in place
    friction: f32 = 0.6,
    restitution: f32 = 0.0,
}

struct Plane {
    normal: float3 = float3 { 0, 1, 0 },
    offset: f32 = 0.0, // dot(unit(normal), position) >= offset
    friction: f32 = 0.6,
    restitution: f32 = 0.0,
}

struct Impact {
    time: f32,
    body: i64,
    impulse: float3,               // world momentum change
    offset: float3 = float3_0,     // application point relative to the body, local axes
}

struct Config {
    gravity: float3 = float3 { 0, -9.81, 0 },
    hz: i64 = 120,
    max_substeps: i64 = 8,
    iterations: i64 = 20,
    position_iterations: i64 = 5,
    damping: f32 = 0.0,
    angular_damping: f32 = 0.0,
    bounce_threshold: f32 = 0.35,
    tolerance: f32 = 0.0001,
    planes: Plane[..8] = [Plane {}],
    impacts: Impact[..64] = [],
}

struct Pose {
    position: float3 = float3_0,
    rotation: floatq = floatq_identity,
    velocity: float3 = float3_0,
    angular_velocity: float3 = float3_0,
}

struct Part {
    now: Pose = Pose {},
    prior: Pose = Pose {},
    axes: float3[3] = [float3_0; 3],
    half: f32[3] = [0.0; 3],
    radius: f32 = 0.0,             // positive for a sphere
    reach: f32 = 0.0,
    thickness: f32 = 0.0,
    inv_mass: f32 = 0.0,
    inertia: float3 = float3_0,
    inv_inertia: float3 = float3_0,
    friction: f32 = 0.0,
    restitution: f32 = 0.0,
    lo: float3 = float3_0,
    hi: float3 = float3_0,
    shift: float3 = float3_0,      // position-only correction
    turn: float3 = float3_0,
    head: i64 = -1,
    blocked: i64 = -1,
    extra: float3 = float3_0,
}

// A unit impulse in this direction changes each body's spin by its own
// world inverse inertia times the moment arm. Body B receives the opposite.
struct Response { d: float3, a: float3, b: float3, k: f32 }

struct Contact {
    a: i64, b: i64,
    ra: float3, rb: float3,
    n: Response, u: Response, t: Response,
    mass: f32,
    tangent: f32,                // reciprocal largest tangent eigenvalue
    friction: f32,
    bounce: f32,
    distance: f32,
    push: f32 = 0.0,
    slide: float2 = float2_0,
    correction: f32 = 0.0,
}

struct Warm {
    other: i64, next: i64,
    ra: float3, rb: float3,
    normal: float3, push: f32, slide: float3,
    used: bool = false,
}

root struct State {
    joints: Joint[>..] = [],
    bonds: Bond[>..] = [],
    loads: Load[>..] = [],
    history: Break[>..] = [],
    visible: i64 = 0,
    emitted: i64 = 0,
    saved: Unconstrained[>..] = [],
    stations: Station[>..] = [],
    interfaces: Interface[>..] = [],
    cyclic: bool = false,
    fallback: bool = false,
    rows: Row[>..] = [],
    excluded: Exclusion[>..] = [],
    config: Config = Config {},
    source: Body[>..] = [],
    parts: Part[>..] = [],
    order: i64[>..] = [],
    contacts: Contact[>..] = [],
    cache: Warm[>..] = [],
    tick: i64 = 0,
    blend: f32 = 1.0,
    substeps: i64 = 1,
    ready: bool = false,
}

fn positive(x: f32) -> bool { is_finite(x) && x > 0.0 }
fn valid_surface(f: f32, r: f32) -> bool { is_finite(f) && f >= 0.0 && r >= 0.0 && r <= 1.0 }

fn reset(s: State&, bodies: const Body[:], c: const Config&, joints: const Joint[:] = [],
         bonds: const Bond[:] = []) -> bool {
    s.ready = false;
    if c.hz < 1 || c.iterations < 1 || c.position_iterations < 1 || c.max_substeps < 1
        || !finite3(c.gravity) || !is_finite(c.damping) || c.damping < 0.0
        || !is_finite(c.angular_damping) || c.angular_damping < 0.0
        || !is_finite(c.bounce_threshold) || c.bounce_threshold < 0.0 || !positive(c.tolerance) {
        return false;
    }
    for hit in c.impacts {
        if hit.body < 0 || hit.body >= bodies.len || hit.time < 0.0 || !(hit.time * c.hz < 9.22e18)
            || !finite3(hit.offset) || !finite3(hit.impulse) { return false; }
    }
    s.parts.clear();
    s.order.clear();
    s.contacts.clear();
    s.cache.clear();
    for &b, i in bodies {
        if !is_finite(b.mass) || b.mass < 0.0 || !valid_surface(b.friction, b.restitution)
            || !finite3(b.position) || !positive(length_sq(b.rotation))
            || !finite3(b.velocity) || !finite3(b.angular_velocity) { return false; }
        var p = Part { friction: b.friction, restitution: b.restitution };
        p.now.position = b.position;
        p.now.rotation = normalize(b.rotation);
        p.axes = mat3_cast(p.now.rotation);
        match b.shape {
            Sphere ball => {
                let r = ball.radius;
                if !positive(r) { return false; }
                p.radius = r;
                p.thickness = r;
                p.reach = r;
                p.inertia = rgb(0.4 * b.mass * r * r);
            },
            Box box => {
                let h = box.half;
                if !positive(h.x) || !positive(h.y) || !positive(h.z) { return false; }
                p.half = [h.x, h.y, h.z];
                p.thickness = min(h.x, min(h.y, h.z));
                p.reach = length(h);
                let q = h * h;
                p.inertia = v(q.y + q.z, q.z + q.x, q.x + q.y) * (b.mass / 3.0);
            },
        }
        if b.mass > 0.0 {
            p.inv_mass = 1.0 / b.mass;
            p.inv_inertia = float3_1 / p.inertia;
            if !finite3(p.inv_inertia) || !finite3(p.inertia) || !positive(p.inv_mass) { return false; }
            p.now.velocity = b.velocity;
            p.now.angular_velocity = b.angular_velocity;
        }
        p.prior = p.now;
        s.parts.push(p);
        s.order.push(i);
    }
    // Each plane has its own static endpoint for contact materials and caching.
    for p in c.planes {
        if !positive(length_sq(p.normal)) || !is_finite(p.offset)
            || !valid_surface(p.friction, p.restitution) { return false; }
        s.parts.push(Part { friction: p.friction, restitution: p.restitution });
    }
    s.joints.clear();
    s.rows.clear();
    s.excluded.clear();
    for &j in joints {
        if !valid_joint(j,bodies.len) || (bodies[j.a].mass == 0 && bodies[j.b].mass == 0) { return false; }
        if !j.collide { exclude(s,j.a,j.b); exclude(s,j.b,j.a); }
        s.joints.push(j);
    }
    s.bonds.clear();
    s.loads.clear();
    s.history.clear();
    s.saved.clear();
    s.stations.clear();
    s.interfaces.clear();
    s.fallback = false;
    s.visible = 0;
    s.emitted = 0;
    for &b,i in bonds {
        let j = weld(b);
        if !valid_joint(j,bodies.len) || b.first < 0 || min(b.a,b.b) < b.first ||
           !positive(b.area) || !positive(b.strength) || !positive(b.area*b.strength) ||
           (bodies[b.a].mass == 0 && bodies[b.b].mass == 0) || excluded(s,b.a,b.b) { return false; }
        for &permanent in joints {
            if (permanent.a == b.a && permanent.b == b.b) ||
               (permanent.a == b.b && permanent.b == b.a) { return false; }
        }
        s.bonds.push(b);
        s.loads.push(Load {});
        exclude(s,b.a,b.b,i);
        exclude(s,b.b,b.a,i);
    }
    s.cyclic = has_cycles(bodies.len,s.bonds[..],s.loads[..]);
    s.config = c;
    s.source.clear();
    s.source.append(bodies);
    s.tick = 0;
    s.blend = 1;
    s.substeps = 1;
    s.ready = true;
    return true;
}

// Rotate a diagonal tensor into world space without forming a matrix.
inline fn tensor(q: floatq, diag: float3, x: float3) -> float3 {
    rotate(q, rotate(conjugate(q), x) * diag)
}

fn orientation(q: floatq, angle: float3) -> floatq {
    let theta = length(angle);
    if theta == 0.0 { return q; }
    let h = if theta < 0.0001 { 0.5 } else { trig::sin(theta * 0.5) / theta };
    let r = angle * h;
    normalize(mul(floatq { r.x, r.y, r.z, trig::cos(theta * 0.5) }, q))
}

fn integrate(p: Part&, gravity: float3, dt: f32, linear_keep: f32, angular_keep: f32) {
    p.shift = float3_0;
    p.turn = float3_0;
    if p.inv_mass == 0.0 { return; }
    let vel = (p.now.velocity + gravity * dt) * linear_keep;
    // Drift before the gravity kick. Add the ballistic half-acceleration
    // only in free flight. Supported bodies cancel gravity at the contact.
    p.extra = (vel - p.now.velocity) * (0.5 * dt);
    p.now.position += p.now.velocity * dt;
    p.now.velocity = vel;
    let w = p.now.angular_velocity * angular_keep;
    let q = p.now.rotation;
    if p.inertia.x == p.inertia.y && p.inertia.y == p.inertia.z {
        p.now.rotation = orientation(q, w * dt);
        p.now.angular_velocity = w;
    } else {
        // Torque-free asymmetric bodies keep world angular momentum. Evaluate
        // angular velocity at the midpoint before updating orientation.
        let momentum = tensor(q, p.inertia, w);
        let mid = orientation(q, w * (0.5 * dt));
        let wm = tensor(mid, p.inv_inertia, momentum);
        p.now.rotation = orientation(q, wm * dt);
        p.now.angular_velocity = tensor(p.now.rotation, p.inv_inertia, momentum);
    }
    p.axes = mat3_cast(p.now.rotation);
}

fn response(a: const Part&, b: const Part&, ra: float3, rb: float3, d: float3) -> Response {
    let ca = cross(ra, d);
    let cb = cross(rb, d);
    let wa = tensor(a.now.rotation, a.inv_inertia, ca);
    let wb = tensor(b.now.rotation, b.inv_inertia, cb);
    Response { d, wa, wb, a.inv_mass + b.inv_mass + dot(ca, wa) + dot(cb, wb) }
}

inline fn relative(a: const Part&, b: const Part&, ra: float3, rb: float3) -> float3 {
    a.now.velocity - b.now.velocity + cross(a.now.angular_velocity, ra) - cross(b.now.angular_velocity, rb)
}

fn contact(s: State&, i: i64, j: i64, n: float3, point: float3, depth: f32) {
    let a .= s.parts[i];
    let b .= s.parts[j];
    let ra = point - a.now.position;
    let rb = if j >= s.source.len { float3_0 } else { point - b.now.position };
    let axis = if abs(n.y) < 0.8 { v(0, 1, 0) } else { v(1, 0, 0) };
    let u = unit(cross(n, axis));
    let t = cross(n, u);
    let normal = response(a, b, ra, rb, n);
    let along = response(a, b, ra, rb, u);
    let across = response(a, b, ra, rb, t);
    let coupling = dot(cross(ra, u), across.a) + dot(cross(rb, u), across.b);
    let delta = along.k - across.k;
    let inv = 2.0 / (along.k + across.k + sqrt(delta*delta + 4.0*coupling*coupling));
    let speed = dot(relative(a, b, ra, rb), n);
    let bounce = if speed < -s.config.bounce_threshold { -speed * max(a.restitution, b.restitution) } else { 0.0 };
    let correction = 0.9 * max(0.0, depth - s.config.tolerance);
    var c = Contact {
        a: i, b: j, ra: ra, rb: rb, n: normal, u: along, t: across, mass: 1.0 / normal.k,
        tangent: inv, friction: sqrt(a.friction * b.friction), bounce: bounce, distance: correction
    };
    // Reuse a nearby previous contact only once. Never replay a separating
    // impact or an old normal after an edge has turned into a face.
    var at = a.head;
    var best = -1;
    var limit = 0.04 * a.thickness * a.thickness;
    if speed > s.config.bounce_threshold || bounce > 0.0 { at = -1; }
    while at >= 0 {
        let old .= s.cache[at];
        if !old.used && old.other == j && dot(old.normal, n) > 0.97 {
            let error = length_sq(old.ra - ra) + length_sq(old.rb - rb);
            if error < limit { limit = error; best = at; }
        }
        at = old.next;
    }
    if best >= 0 {
        let old .= s.cache[best];
        c.push = old.push;
        c.slide = float2 { dot(old.slide, u), dot(old.slide, t) };
        s.cache[best].used = true;
    }
    s.contacts.push(c);
}

inline fn apply(a: Part&, b: Part&, d: const Response&, amount: f32) {
    a.now.velocity += d.d * (a.inv_mass * amount);
    b.now.velocity -= d.d * (b.inv_mass * amount);
    a.now.angular_velocity += d.a * amount;
    b.now.angular_velocity -= d.b * amount;
}

fn velocity(a: Part&, b: Part&, c: Contact&) {
    let vn = dot(relative(a, b, c.ra, c.rb), c.n.d);
    let next = max(0.0, c.push + (c.bounce - vn) * c.mass);
    apply(a, b, c.n, next - c.push);
    c.push = next;
    // One scalar step in the tangent plane preserves the slip direction
    // at the friction limit even for an anisotropic inverse inertia.
    let dv = relative(a, b, c.ra, c.rb);
    let x = dot(dv, c.u.d);
    let y = dot(dv, c.t.d);
    var slide = c.slide - float2 { x, y } * c.tangent;
    let max_slide = c.friction * next;
    let len2 = length_sq(slide);
    if len2 > max_slide * max_slide { slide *= max_slide / sqrt(len2); }
    apply(a, b, c.u, slide.x - c.slide.x);
    apply(a, b, c.t, slide.y - c.slide.y);
    c.slide = slide;
}

// Solve residual penetration separately, so a positional repair cannot
// launch resting bodies upward or create a spurious rebound.
fn separate(a: Part&, b: Part&, c: Contact&) {
    let d = a.shift - b.shift + cross(a.turn, c.ra) - cross(b.turn, c.rb);
    let next = max(0.0, c.correction + (c.distance - dot(d, c.n.d)) * c.mass);
    let scale = next - c.correction;
    a.shift += c.n.d * (a.inv_mass * scale);
    b.shift -= c.n.d * (b.inv_mass * scale);
    a.turn += c.n.a * scale;
    b.turn -= c.n.b * scale;
    c.correction = next;
}

// Keep the contact band wider than the permitted penetration so the
// corners of a settled face stay in the same manifold through roundoff.
inline fn margin(c: const Config&) -> f32 { 6.0 * c.tolerance }

fn plane_contacts(s: State&, i: i64, j: i64, plane: Plane) {
    let p .= s.parts[i];
    let n = unit(plane.normal);
    let center = p.now.position;
    let gap = dot(n, center) - plane.offset;
    let eps = margin(s.config);
    if gap > p.reach + eps { return; }
    if p.radius > 0.0 {
        contact(s, i, j, n, center - n*p.radius, p.radius - gap);
        return;
    }
    // All supporting corners participate. A single extreme corner would
    // introduce torque even on a level, uniformly loaded box.
    for mask in 8 {
        var vertex = center;
        for k in 3 {
            let h = p.half[k];
            vertex += p.axes[k] * (if (mask & (1 << k)) != 0 { h } else { -h });
        }
        let depth = plane.offset - dot(vertex, n);
        if depth >= -eps { contact(s, i, j, n, vertex, depth); }
    }
}

fn balls(s: State&, i: i64, j: i64) {
    let a .= s.parts[i];
    let b .= s.parts[j];
    let delta = a.now.position - b.now.position;
    let dist = length(delta);
    let depth = a.radius + b.radius - dist;
    if depth < -margin(s.config) { return; }
    let normal = if dist > 1e-10 { delta / dist } else { v(1, 0, 0) };
    let point = a.now.position - normal * (a.radius - 0.5 * depth);
    contact(s, i, j, normal, point, depth);
}

fn ball_box(s: State&, i: i64, j: i64) {
    let a .= s.parts[i];
    let b .= s.parts[j];
    let delta = a.now.position - b.now.position;
    var closest = b.now.position;
    var face = float3_0;
    var inside: f32 = 3.4028234e38;
    for k in 3 {
        let h = b.half[k];
        let u = b.axes[k];
        let x = dot(delta, u);
        closest += u * clamp(x, -h, h);
        if h - abs(x) < inside {
            inside = h - abs(x);
            face = if x < 0.0 { -u } else { u };
        }
    }
    if inside >= 0.0 {
        contact(s, i, j, face, a.now.position + face * inside, a.radius + inside);
    } else {
        let corner = a.now.position - closest;
        let dist = length(corner);
        if dist > a.radius + margin(s.config) { return; }
        let normal = if dist > 1e-10 { corner / dist } else { face };
        contact(s, i, j, normal, closest, a.radius - dist);
    }
}

inline fn radius(p: const Part&, n: float3) -> f32 {
    abs(dot(n, p.axes[0])) * p.half[0] + abs(dot(n, p.axes[1])) * p.half[1]
        + abs(dot(n, p.axes[2])) * p.half[2]
}

struct Axis {
    depth: f32 = 3.4028234e38,
    normal: float3 = float3_0,
    kind: i64 = 0, // A face, B face, or edge pair
    i: i64 = 0,
    j: i64 = 0,
}

fn overlap(a: const Part&, b: const Part&, n: float3, kind: i64, i: i64, j: i64,
           eps: f32, best: Axis&) -> bool {
    let d = dot(a.now.position - b.now.position, n);
    let depth = radius(a, n) + radius(b, n) - abs(d);
    if depth < -eps { return false; }
    // Prefer a stable face manifold over a nearly tied edge axis.
    let bias = if kind == 2 && best.kind != 2 { eps } else { 0.0 };
    if depth + bias < best.depth {
        best = Axis { depth, if d < 0.0 { -n } else { n }, kind, i, j };
    }
    return true;
}

fn edge_center(p: const Part&, axis: i64, toward: float3) -> float3 {
    var center = p.now.position;
    for k in 3 {
        if k == axis { continue; }
        let h = p.half[k];
        center += p.axes[k] * (if dot(p.axes[k], toward) >= 0.0 { h } else { -h });
    }
    return center;
}

// Closest points on the two finite supporting segments. The cross-axis
// test has already ruled out parallel edges.
fn edge_point(a: const Part&, b: const Part&, axis: Axis) -> float3 {
    let x = edge_center(a, axis.i, -axis.normal);
    let y = edge_center(b, axis.j, axis.normal);
    let u = a.axes[axis.i];
    let v0 = b.axes[axis.j];
    let h = a.half[axis.i];
    let r = b.half[axis.j];
    let du = dot(u, x-y);
    let dv = dot(v0, x-y);
    let uv = dot(u, v0);
    var s = clamp((uv*dv - du) / max(1e-9, length_sq(cross(u, v0))), -h, h);
    let t = clamp(dv + s*uv, -r, r);
    s = clamp(uv*t - du, -h, h);
    (x + u*s + y + v0*t) * 0.5
}

type Polygon = float3[..12];

fn clip(poly: const Polygon&, center: float3, n: float3, half: f32) -> Polygon {
    var out: Polygon = [];
    if poly.len == 0 { return out; }
    var prev = poly[poly.len - 1];
    var d = dot(prev - center, n) - half;
    for p in poly {
        let t = dot(p - center, n) - half;
        if (d < 0.0 && t > 0.0) || (d > 0.0 && t < 0.0) {
            out.push(lerp(prev, p, d / (d - t)));
        }
        if t <= 0.0 { out.push(p); }
        prev = p;
        d = t;
    }
    return out;
}

// Clip the incident face against the four side planes of the reference
// face. The resulting points preserve the support area under a tilted box.
fn faces(s: State&, i: i64, j: i64, axis: Axis) {
    let ref .= s.parts[if axis.kind == 0 { i } else { j }];
    let other .= s.parts[if axis.kind == 0 { j } else { i }];
    let outward = if axis.kind == 0 { -axis.normal } else { axis.normal };
    let center = ref.now.position + outward * ref.half[axis.i];
    var best = 0;
    for k in 1..3 {
        if abs(dot(outward, other.axes[k])) > abs(dot(outward, other.axes[best])) { best = k; }
    }
    let d = other.axes[best];
    let sign: f32 = if dot(outward, d) > 0.0 { -1.0 } else { 1.0 };
    let p = other.now.position + d * (other.half[best] * sign);
    let x = (best + 1) % 3;
    let y = (best + 2) % 3;
    let u = other.axes[x] * other.half[x];
    let w = other.axes[y] * other.half[y];
    var poly: Polygon = [p-u-w, p+u-w, p+u+w, p-u+w];
    for r in 1..3 {
        let k = (axis.i + r) % 3;
        poly = clip(poly, center, ref.axes[k], ref.half[k]);
        poly = clip(poly, center, -ref.axes[k], ref.half[k]);
    }
    for q in poly {
        let depth = dot(center - q, outward);
        if depth >= -margin(s.config) {
            contact(s, i, j, axis.normal, q + outward * (0.5 * depth), depth);
        }
    }
}

fn boxes(s: State&, i: i64, j: i64) {
    let a .= s.parts[i];
    let b .= s.parts[j];
    let eps = margin(s.config);
    var axis = Axis {};
    for k in 3 {
        if !overlap(a, b, a.axes[k], 0, k, 0, eps, axis) { return; }
        if !overlap(a, b, b.axes[k], 1, k, 0, eps, axis) { return; }
    }
    for x in 3 {
        for y in 3 {
            let n = cross(a.axes[x], b.axes[y]);
            if length_sq(n) > 1e-10 && !overlap(a, b, unit(n), 2, x, y, eps, axis) { return; }
        }
    }
    if axis.kind == 2 { contact(s, i, j, axis.normal, edge_point(a, b, axis), axis.depth); }
    else { faces(s, i, j, axis); }
}

fn bounds(p: Part&, tolerance: f32) {
    var h = rgb(p.radius);
    if p.radius == 0.0 {
        for k in 3 {
            let x = p.axes[k] * p.half[k];
            h += v(abs(x.x), abs(x.y), abs(x.z));
        }
    }
    h += rgb(tolerance);
    p.lo = p.now.position - h;
    p.hi = p.now.position + h;
}

// Reuse the previous X order. Break equal bounds by body index and emit
// each pair in a canonical order so contact identity survives crossings.
fn detect(s: State&) {
    s.contacts.clear();
    for i in s.source.len {
        bounds(s.parts[i], margin(s.config));
        if s.parts[i].inv_mass == 0.0 { continue; }
        for plane, k in s.config.planes { plane_contacts(s, i, s.source.len + k, plane); }
    }
    let parts = s.parts[..];
    for i in s.order.len {
        let id = s.order[i];
        let x = parts[id].lo.x;
        var j = i;
        while j > 0 {
            let prev = s.order[j - 1];
            if parts[prev].lo.x < x || (parts[prev].lo.x == x && prev < id) { break; }
            s.order[j] = prev;
            j--;
        }
        s.order[j] = id;
    }
    for a, k in s.order {
        let p .= parts[a];
        for b in s.order[k+1..] {
            let q .= parts[b];
            if q.lo.x > p.hi.x { break; }
            if p.inv_mass + q.inv_mass == 0.0 || p.hi.y < q.lo.y || q.hi.y < p.lo.y
                || p.hi.z < q.lo.z || q.hi.z < p.lo.z { continue; }
            if p.blocked >= 0 && excluded(s,a,b) { continue; }
            if p.radius > 0.0 && q.radius > 0.0 { balls(s, min(a,b), max(a,b)); }
            else if p.radius > 0.0 { ball_box(s, a, b); }
            else if q.radius > 0.0 { ball_box(s, b, a); }
            else { boxes(s, min(a,b), max(a,b)); }
        }
    }
}

fn clear_cache(s: State&) {
    s.cache.clear();
    for &p in s.parts { p.head = -1; }
}

// Each row describes a relative velocity (or split position change)
// along one world axis. Accumulate impulse for the entire sweep so
// damping is independent of the number of constraint iterations.
struct Row {
    a: i64, b: i64,
    ra: float3, rb: float3,
    direction: Response,
    angular: bool,
    position_min: f32, position_max: f32,
    speed_min: f32 = 0, speed_max: f32 = 0,
    keep: f32 = 0,
    impulse: f32 = 0,
    correction: f32 = 0,
}
struct Exclusion { other: i64, next: i64, bond: i64 = -1 }

fn exclude(s: State&, a: i64, b: i64, bond: i64 = -1) {
    s.excluded.push(Exclusion { b,s.parts[a].blocked,bond });
    s.parts[a].blocked = s.excluded.len-1;
}

fn excluded(s: const State&, a: i64, b: i64) -> bool {
    var cursor = s.parts[a].blocked;
    while cursor >= 0 {
        let pair = s.excluded[cursor];
        if pair.other == b && (pair.bond < 0 || s.loads[pair.bond].release < 0) { return true; }
        cursor = pair.next;
    }
    false
}

fn assemble(s: State&, dt: f32) -> bool {
    s.rows.clear();
    for index in s.joints.len+s.bonds.len {
        let permanent = index < s.joints.len;
        let id = index-s.joints.len;
        if !permanent {
            if s.loads[id].release >= 0 { continue; }
            s.loads[id].row = s.rows.len;
        }
        let j = if permanent { s.joints[index] } else { weld(s.bonds[id]) };
        let a .= s.parts[j.a];
        let b .= s.parts[j.b];
        var ra = rotate(a.now.rotation,j.local_a.offset);
        var rb = rotate(b.now.rotation,j.local_b.offset);
        let gap = b.now.position+rb-(a.now.position+ra);
        if !permanent {
            // Equal and opposite impulses must act through the same point
            // even while the split solve is closing a small positional gap.
            ra += gap*0.5;
            rb -= gap*0.5;
        }
        let qa = mul(a.now.rotation,j.local_a.frame);
        let qb = mul(b.now.rotation,j.local_b.frame);
        let axes = mat3_cast(qa);
        for d in axes {
            let r = response(a,b,ra,rb,d);
            if !positive(r.k) { return false; }
            let target = dot(gap,d);
            s.rows.push(Row { j.a,j.b,ra,rb,r,false,target,target });
        }
        let error,angle = alignment(j,qa,qb);
        let keep = trig::exp2(-j.damping*dt*1.44269504);
        let stop = j.lower > -HALF_TURN || j.upper < HALF_TURN;
        for d,i in axes {
            let free = j.kind == Kind.Ball || (j.kind == Kind.Hinge && i == 2);
            if free && !stop && j.damping == 0 { continue; }
            let wa = tensor(a.now.rotation,a.inv_inertia,d);
            let wb = tensor(b.now.rotation,b.inv_inertia,d);
            let r = Response { d,wa,wb,dot(d,wa+wb) };
            if !positive(r.k) { return false; }
            let target = if i == 0 { error.x } else if i == 1 { error.y } else { error.z };
            var row = Row { j.a,j.b,ra,rb,r,true,target,target };
            if free {
                row.keep = keep;
                if stop {
                    // Relative velocity is A minus B. Predict motion
                    // toward a stop but never inject a rebound to fix a
                    // limit violation. The split solve repairs positions.
                    row.position_min = angle-j.upper;
                    row.position_max = angle-j.lower;
                    row.speed_min = min(0,row.position_min/dt);
                    row.speed_max = max(0,row.position_max/dt);
                } else {
                    row.position_min = -1e30;
                    row.position_max = 1e30;
                    row.speed_min = -1e30;
                    row.speed_max = 1e30;
                }
            }
            s.rows.push(row);
        }
    }
    true
}

inline fn constrain(a: Part&, b: Part&, row: Row&) {
    let r .= row.direction;
    let motion = if row.angular { a.now.angular_velocity-b.now.angular_velocity }
                 else { relative(a,b,row.ra,row.rb) };
    let speed = dot(motion,r.d);
    let wanted = clamp((speed-row.impulse*r.k)*row.keep,row.speed_min,row.speed_max);
    let amount = (wanted-speed)/r.k;
    row.impulse += amount;
    if row.angular {
        a.now.angular_velocity += r.a*amount;
        b.now.angular_velocity -= r.b*amount;
    } else { apply(a,b,r,amount); }
}

inline fn align(a: Part&, b: Part&, row: Row&) {
    let r .= row.direction;
    let move = if row.angular { a.turn-b.turn }
               else { (a.shift+a.extra)-(b.shift+b.extra)+cross(a.turn,row.ra)-cross(b.turn,row.rb) };
    let actual = dot(move,r.d);
    let target = clamp(actual-row.correction*r.k,row.position_min,row.position_max);
    let amount = (target-actual)/r.k;
    row.correction += amount;
    if !row.angular {
        a.shift += r.d*(amount*a.inv_mass);
        b.shift -= r.d*(amount*b.inv_mass);
    }
    a.turn += r.a*amount;
    b.turn -= r.b*amount;
}

fn velocities(s: State&) {
    let p = s.parts[..];
    for &c in s.contacts {
        if c.push == 0.0 { continue; }
        apply(p[c.a], p[c.b], c.n, c.push);
        apply(p[c.a], p[c.b], c.u, c.slide.x);
        apply(p[c.a], p[c.b], c.t, c.slide.y);
    }
    // Alternate sweep direction to reduce bias across a stack.
    let n = s.contacts.len;
    for iteration in s.config.iterations {
        let reverse = (iteration & 1) != 0;
        for k in n {
            var c .= s.contacts[if reverse { n - k - 1 } else { k }];
            velocity(p[c.a], p[c.b], c);
        }
        for k in s.rows.len {
            var row .= s.rows[if reverse { s.rows.len-1-k } else { k }];
            constrain(p[row.a],p[row.b],row);
        }
    }
}

fn positions(s: State&) {
    let p = s.parts[..];
    for &c in s.contacts {
        if c.push > 0.0 { p[c.a].extra = float3_0; p[c.b].extra = float3_0; }
    }
    for iteration in s.config.position_iterations {
        for &c in s.contacts { separate(p[c.a], p[c.b], c); }
        for k in s.rows.len {
            var row .= s.rows[if (iteration & 1) != 0 { s.rows.len-1-k } else { k }];
            align(p[row.a],p[row.b],row);
        }
    }
    for &body in p {
        if body.inv_mass == 0.0 { continue; }
        body.now.position += body.shift + body.extra;
        let angle = length(body.turn);
        if angle > 0.0 {
            body.now.rotation = orientation(body.now.rotation, body.turn * min(1.0, 0.25 / angle));
        }
    }
    clear_cache(s);
    for &c in s.contacts {
        if c.push <= 0.0 || c.bounce > 0.0 { continue; }
        let next = p[c.a].head;
        p[c.a].head = s.cache.len;
        s.cache.push(Warm { other: c.b, next: next, ra: c.ra, rb: c.rb,
                            normal: c.n.d, push: c.push, slide: c.u.d*c.slide.x + c.t.d*c.slide.y });
    }
}

// Inspect accumulated velocity impulses only. Penetration repair is a
// separate numerical correction and cannot break a face. Convert the
// angular impulse to an equivalent force impulse at a disk of equal area.
fn failures(s: State&, time: f32) -> bool {
    s.interfaces.clear();
    for &bond,i in s.bonds {
        let load .= s.loads[i];
        if load.release >= 0 { continue; }
        var linear = float3_0;
        var couple = float3_0;
        for &row in s.rows[load.row..load.row+6] {
            let dv = row.direction.d*row.impulse;
            if row.angular { couple += dv; } else { linear += dv; }
        }
        let row .= s.rows[load.row];
        let area = bond.area as f64;
        s.interfaces.push(Interface { bond.a,bond.b,wide(row.ra),wide(row.rb),area,area*area/3.14159265359,
                                     Wrench { wide(linear),wide(couple) } });
    }
    if s.cyclic {
        s.stations.resize(s.source.len,Station {});
        if !balance(s.stations[..],s.interfaces[..]) { s.fallback = true; }
    }
    var k: i64 = 0;
    for &bond,i in s.bonds {
        let load .= s.loads[i];
        if load.release >= 0 { continue; }
        let face .= s.interfaces[k];
        k++;
        let w .= face.reaction;
        let linear = narrow(w.linear);
        let couple = narrow(w.angular);
        let demand = sqrt(length_sq(w.linear)+length_sq(w.angular)*face.area/face.polar) as f32;
        let limit = bond.area*bond.strength;
        if !is_finite(demand) { return false; }
        load.peak = max(load.peak,demand);
        // A rigid rotation can perturb the f32 row impulses by several
        // ulps. Treat loads within one part per million as equal.
        if demand <= limit || demand-limit <= limit*1e-6 { continue; }
        let point = s.parts[bond.a].now.position+s.rows[load.row].ra;
        load.release = s.history.len;
        s.history.push(Break { time,i,bond.a-bond.first,bond.b-bond.first,point,linear,couple,demand,limit });
    }
    true
}

// Solve a brittle interface as a trial. If faces fail, discard all trial
// velocity changes and run the same substep with their contacts enabled.
// Every retry removes at least one bond and each bond releases only once.
fn resolve(s: State&, dt: f32, time: f32) -> bool {
    let active = s.history.len < s.bonds.len;
    if active {
        s.saved.clear();
        for &p in s.parts { s.saved.push(Unconstrained { p.now.velocity,p.now.angular_velocity }); }
    }
    while true {
        if (s.joints.len > 0 || s.bonds.len > 0) && !assemble(s,dt) { return false; }
        detect(s);
        velocities(s);
        if s.history.len == s.bonds.len { break; }
        let before = s.history.len;
        if !failures(s,time) { return false; }
        if s.history.len == before { break; }
        if s.cyclic { s.cyclic = has_cycles(s.source.len,s.bonds[..],s.loads[..]); }
        for &p,i in s.parts {
            p.now.velocity = s.saved[i].velocity;
            p.now.angular_velocity = s.saved[i].angular;
        }
        for &entry in s.cache { entry.used = false; }
    }
    positions(s);
    true
}

fn strike(p: Part&, hit: Impact) {
    let r = rotate(p.now.rotation, hit.offset);
    p.now.velocity += hit.impulse * p.inv_mass;
    p.now.angular_velocity += tensor(p.now.rotation, p.inv_inertia, cross(r, hit.impulse));
}

fn advance(s: State&) -> bool {
    let c .= s.config;
    for &p in s.parts { p.prior = p.now; }
    for hit in c.impacts {
        if ceil(sim::tick_at(hit.time,c.hz)) as i64 == s.tick { strike(s.parts[hit.body], hit); }
    }
    // Limit linear and angular sweep to half the smallest half-extent
    // whenever the configured substep budget permits.
    let tick: f32 = 1.0 / c.hz;
    let fall = length(c.gravity) * tick;
    var count = 1;
    for &p in s.parts {
        if p.inv_mass == 0.0 { continue; }
        let speed = length(p.now.velocity) + p.reach * length(p.now.angular_velocity) + fall;
        let needed = ceil(2.0 * tick * speed / p.thickness);
        if needed >= c.max_substeps { count = c.max_substeps; break; }
        count = max(count, needed as i64);
    }
    if count != s.substeps { clear_cache(s); s.substeps = count; }
    let dt = tick / count;
    let keep = trig::exp2(-c.damping * dt * 1.44269504);
    let angular_keep = trig::exp2(-c.angular_damping * dt * 1.44269504);
    for step in count {
        for &p in s.parts { integrate(p, c.gravity, dt, keep, angular_keep); }
        let time = ((s.tick+((step+1) as f64)/count)/c.hz) as f32;
        if !resolve(s,dt,time) { return false; }
        for &p in s.parts {
            if !finite3(p.now.position) || !finite3(p.now.velocity) || !finite3(p.now.angular_velocity)
                || !positive(length_sq(p.now.rotation)) { return false; }
        }
    }
    s.tick++;
    return true;
}

// A fresh seek and an ordered run visit exactly the same simulation ticks.
// A shutter subsample only changes interpolation between the two poses.
fn solve(s: State&, bodies: const Body[:], c: Config, time: f32, joints: const Joint[:] = [],
         bonds: const Bond[:] = []) -> bool {
    if !is_finite(time) || c.hz <= 0 { return false; }
    let ticks = sim::tick_at(max(0.0,time),c.hz);
    if !(ticks < 9.22e18) { return false; }
    let target = ceil(ticks) as i64;
    let changed = !s.ready || s.config != c || s.source != bodies || s.joints != joints || s.bonds != bonds;
    if changed || s.tick > target {
        let consumed = s.emitted;
        if !reset(s, bodies, c, joints, bonds) { return false; }
        if !changed { s.emitted = consumed; }
    }
    while s.tick < target {
        if !advance(s) { s.ready = false; return false; }
    }
    s.blend = (1.0 - (target - ticks)) as f32;
    // The last tick may have simulated past the shutter sample.
    s.visible = s.history.len;
    while s.visible > 0 && s.history[s.visible-1].time > time { s.visible--; }
    s.emitted = min(s.emitted,s.visible);
    return true;
}

fn broken(s: const State&, bond: i64) -> bool {
    s.ready && bond >= 0 && bond < s.loads.len &&
    s.loads[bond].release >= 0 && s.loads[bond].release < s.visible
}

// Drain only the newly visible events. A fresh seek includes every break
// up to the sample. Replay across the same break emits it again.
fn drain(out: Break[>..]&, s: State&) {
    out.clear();
    if !s.ready { return; }
    out.append(s.history[s.emitted..s.visible]);
    s.emitted = s.visible;
}

fn pose(s: const State&, i: i64) -> Pose {
    assert(s.ready && i >= 0 && i < s.source.len);
    let p .= s.parts[i];
    let t = s.blend;
    if t >= 1.0 { return p.now; }
    Pose { lerp(p.prior.position, p.now.position, t), nlerp(p.prior.rotation, p.now.rotation, t),
           lerp(p.prior.velocity, p.now.velocity, t), lerp(p.prior.angular_velocity, p.now.angular_velocity, t) }
}

fn transform(s: const State&, i: i64) -> Transform {
    let p = pose(s, i);
    Transform { translation: p.position, rotation: p.rotation }
}

// Diagnostics use the pose shown to the caller, including interpolation.
fn measure(s: const State&, index: i64) -> Error {
    let j .= s.joints[index];
    let a = pose(s,j.a);
    let b = pose(s,j.b);
    let pa = a.position+rotate(a.rotation,j.local_a.offset);
    let pb = b.position+rotate(b.rotation,j.local_b.offset);
    let axis,angle = alignment(j,mul(a.rotation,j.local_a.frame),mul(b.rotation,j.local_b.frame));
    Error { distance(pa,pb),length(axis),angle,abs(angle-clamp(angle,j.lower,j.upper)) }
}
