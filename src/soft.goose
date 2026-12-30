// One elastic shell per State. The render and simulation indices differ at
// UV seams. Constraints are built once and applied in source face order.
namespace soft;
import .sim;

struct Config {
    physics: sim::Physics = sim::Physics { ground: true, bounce: 0.1 },
    translation: float3 = float3_0,
    velocity: float3 = float3_0,
    angular_velocity: float3 = float3_0,
    stretch: f32 = 0.18,    // edge correction per pass
    volume: f32 = 0.9,      // enclosed-volume correction per pass
    shape: f32 = 0.018,     // attraction to the best rigid fit per tick
    radius: f32 = 0.0,      // contact skin around each point
    iterations: i64 = 4,
}

struct Particle {
    rest: float3,
    prior: float3 = float3_0,
    predicted: float3 = float3_0,
    velocity: float3 = float3_0,
    contact: float3 = float3_0,
    mass: f32 = 0.0,
    inverse: f32 = 0.0,
}

struct Edge { a: i32, b: i32, length: f32 }
root struct State {
    particles: Particle[>..] = [],
    edges: Edge[>..] = [],
    faces: int3[>..] = [],
    current: float3[>..] = [],
    sample: float3[>..] = [],
    gradients: float3[>..] = [],
    indices: i32[>..] = [],
    triangles: int3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    rest_center: float3 = float3_0,
    rest_six: f32 = 0.0,
    reach: f32 = 0.0,
    sampled_six: f32 = 0.0,
    orientation: floatq = floatq_identity,
    config: Config = Config {},
    tick: i64 = -1,
}

fn clear(s: State&) {
    s.particles.clear();
    s.edges.clear();
    s.faces.clear();
    s.current.clear();
    s.sample.clear();
    s.gradients.clear();
    s.indices.clear();
    s.triangles.clear();
    s.uvs.clear();
    s.uvs1.clear();
    s.colors.clear();
    s.tick = -1;
    s.rest_six = 0.0;
    s.reach = 0.0;
    s.sampled_six = 0.0;
}

struct Position { p: float3 }
fn hash(k: Position) -> u64 {
    hash_combine(hash_combine(::hash(k.p.x), ::hash(k.p.y)), ::hash(k.p.z))
}

struct Side { start: i32, face: i32 }

// Union adjacent faces so disconnected shells cannot share one pressure.
fn root_of(parent: i32[:], var i: i32) -> i32 {
    while parent[i] != i {
        parent[i] = parent[parent[i]];
        i = parent[i];
    }
    return i;
}

// Six times signed volume and its derivative at each particle. On a
// closed, oriented shell, summing the incident face cross products gives
// the gradient at each vertex. A local origin reduces cancellation.
fn gradients(x: const float3[:], faces: const int3[:], g: float3[:]) -> f32 {
    for &a in g { a = float3_0; }
    var six: f64 = 0.0;
    let base = x[0];
    for f in faces {
        let a = x[f.x];
        let normal = cross(x[f.y]-a, x[f.z]-a);
        six += dot(normal, a-base);
        g[f.x] += normal;
        g[f.y] += normal;
        g[f.z] += normal;
    }
    return six as f32;
}

fn centroid(x: const float3[:], particles: const Particle[:]) -> float3 {
    let base = x[0];
    var delta = float3_0;
    for &p,i in particles { delta += (x[i]-base)*p.mass; }
    return base+delta;
}

fn topology(s: State&, m: const Mesh&) -> bool {
    if m.faces.len < 4 || m.faces.len > 2147483647 || m.positions.len > 2147483647 ||
       (m.uvs.len != 0 && m.uvs.len != m.positions.len) { return false; }
    for uv in m.uvs { if !is_finite(uv.x) || !is_finite(uv.y) { return false; } }
    if !valid_mesh_colors(m) || (m.uvs1.len != 0 && m.uvs1.len != m.positions.len) { return false; }
    for uv in m.uvs1 { if !is_finite(uv.x) || !is_finite(uv.y) { return false; } }
    var welded = dictionary<Position,i32> {};
    for p in m.positions {
        if !mesh_finite(p) { return false; }
        let next = s.particles.len as i32;
        let id = get_or_insert(welded,Position { p },next);
        if id == next {
            s.particles.push(Particle { rest: p });
            s.current.push(p);
        }
        s.indices.push(id);
    }
    var sides = dictionary<i64,Side> {};
    var parent: i32[>..] = [];
    for f,i in m.faces {
        if min(f.x,min(f.y,f.z)) < 0 || max(f.x,max(f.y,f.z)) >= s.indices.len { return false; }
        let ids = [s.indices[f.x],s.indices[f.y],s.indices[f.z]];
        let a = s.current[ids[0]];
        let area = length(cross(s.current[ids[1]]-a,s.current[ids[2]]-a));
        if !mesh_positive(area) { return false; }
        let face = i as i32;
        parent.push(face);
        s.faces.push(int3 { ids[0],ids[1],ids[2] });
        for u,k in ids {
            let v = ids[(k+1)%3];
            s.particles[u].mass += area;
            let key = ((min(u,v) as i64) << 32) | max(u,v);
            let side .= get_or_insert(sides,key,Side { u,face });
            if side.face == face {
                let d = length(s.current[u]-s.current[v]);
                if !mesh_positive(d) { return false; }
                s.edges.push(Edge { u,v,d });
            } else {
                if side.face < 0 || side.start != v { return false; }
                let left = root_of(parent,side.face);
                let right = root_of(parent,face);
                parent[right] = left;
                side.face = -1;
            }
        }
    }
    if 2*s.edges.len != 3*m.faces.len { return false; }
    let component = root_of(parent,0);
    for f in parent { if root_of(parent,f) != component { return false; } }

    // Lump one third of each triangle's area onto each corner. Normalize
    // total mass to one so dense poles and UV seams do not add weight.
    var total: f64 = 0.0;
    for &p in s.particles { total += p.mass; }
    for &p in s.particles {
        p.mass = (p.mass/total) as f32;
        if !mesh_positive(p.mass) { return false; }
        p.inverse = 1.0/p.mass;
        if !is_finite(p.inverse) { return false; }
    }
    s.rest_center = centroid(s.current,s.particles);
    for x in s.current { s.reach = max(s.reach,distance(x,s.rest_center)); }
    if !mesh_positive(s.reach) { return false; }
    s.gradients.resize(s.current.len,float3_0);
    s.rest_six = gradients(s.current,s.faces,s.gradients);
    if !mesh_positive(abs(s.rest_six)) || !mesh_finite(s.rest_center) { return false; }
    s.sample.append(s.current);
    s.sampled_six = s.rest_six;
    s.triangles.append(m.faces);
    if m.uvs.len == 0 { s.uvs.resize(m.positions.len,float2_0); }
    else { s.uvs.append(m.uvs); }
    s.uvs1.append(m.uvs1);
    s.colors.append(m.colors);
    return true;
}

fn bind(s: State&, rest: const Mesh&) -> bool {
    clear(s);
    if topology(s,rest) { return true; }
    clear(s);
    return false;
}

fn fraction(k: f32) -> bool { k >= 0.0 && k <= 1.0 }

fn valid(c: const Config&) -> bool {
    let w .= c.physics;
    if w.hz < 1 || c.iterations < 1 || !fraction(c.shape) || !fraction(c.volume) ||
       !fraction(c.stretch) || !fraction(w.friction) || !fraction(w.bounce) ||
       !is_finite(w.drag) || w.drag < 0.0 || !is_finite(w.floor_y) || !mesh_finite(w.gravity) ||
       !mesh_finite(w.wind) || !mesh_finite(c.translation) || !mesh_finite(c.velocity) ||
       !mesh_finite(c.angular_velocity) || !is_finite(c.radius) || c.radius < 0.0 { return false; }
    for b in w.spheres {
        if !mesh_finite(b.center) || !mesh_positive(b.radius) { return false; }
    }
    return true;
}

fn reset(s: State&, c: const Config&) -> bool {
    s.config = c;
    s.tick = -1;
    s.orientation = floatq_identity;
    for &p,i in s.particles {
        var x = p.rest+c.translation;
        sim::project(c.physics,x,c.radius);
        p.prior = x;
        p.predicted = x;
        p.contact = float3_0;
        s.current[i] = x;
        p.velocity = c.velocity+cross(c.angular_velocity,p.rest-s.rest_center);
        if !mesh_finite(x) || !mesh_finite(p.velocity) { return false; }
    }
    s.tick = 0;
    return true;
}

// Fit a proper rotation to the mass-weighted covariance, warm-starting
// from the preceding tick. The small rotation update uses a normalized
// quaternion, so no inverse of a flattened shape is needed.
fn match_shape(s: State&) {
    let center = centroid(s.current,s.particles);
    var a = float3_0;
    var b = float3_0;
    var c = float3_0;
    for &p,i in s.particles {
        let r = p.rest-s.rest_center;
        let d = (s.current[i]-center)*p.mass;
        a += d*r.x;
        b += d*r.y;
        c += d*r.z;
    }
    var q = s.orientation;
    for pass in 12 {
        let x = rotate(q,v(1,0,0));
        let y = rotate(q,v(0,1,0));
        let z = rotate(q,v(0,0,1));
        let torque = cross(x,a)+cross(y,b)+cross(z,c);
        let omega = torque/(abs(dot(x,a)+dot(y,b)+dot(z,c))+1.0e-20);
        if length_sq(omega) < 1.0e-14 { break; }
        q = normalize(mul(floatq { omega.x,omega.y,omega.z,2.0 },q));
    }
    s.orientation = q;
    for &p,i in s.particles {
        let target = center+rotate(q,p.rest-s.rest_center);
        s.current[i] += (target-s.current[i])*s.config.shape;
    }
}

fn stretch(x: float3[:], p: const Particle[:], edges: const Edge[:], amount: f32, reverse: bool) {
    for i in edges.len {
        let e = edges[if reverse { edges.len-1-i } else { i }];
        let d = x[e.b]-x[e.a];
        let square = length_sq(d);
        if square <= 0.0 { continue; }
        let a = p[e.a].inverse;
        let b = p[e.b].inverse;
        let dx = d*(amount*(1.0-e.length/sqrt(square))/(a+b));
        x[e.a] += dx*a;
        x[e.b] -= dx*b;
    }
}

fn pressure(s: State&) {
    let six = gradients(s.current,s.faces,s.gradients);
    var scale: f32 = 0.0;
    var peak: f32 = 0.0;
    for &p,i in s.particles {
        let term = p.inverse*length_sq(s.gradients[i]);
        scale += term;
        peak = max(peak,term*p.inverse);
    }
    if scale <= 0.0 || peak <= 0.0 { return; }
    // A nearly collapsed shell has a tiny gradient. Limit each pass
    // to a fraction of the body's size instead of launching a vertex.
    let bound = 0.2*s.reach/sqrt(peak);
    let k = clamp((s.rest_six-six)*s.config.volume/scale,-bound,bound);
    for &p,i in s.particles { s.current[i] += s.gradients[i]*(k*p.inverse); }
}

fn step(s: State&, motion: sim::Motion) -> bool {
    let c .= s.config;
    let w .= c.physics;
    let collisions = w.ground || w.spheres.len != 0;
    for &p,i in s.particles {
        p.prior = s.current[i];
        let move = p.velocity*motion.travel + motion.dp;
        p.predicted = p.prior+move;
        p.velocity = p.velocity*motion.keep+motion.dv;
        p.contact = float3_0;
        var x = p.predicted;
        if collisions {
            let hit = sim::contact(w,p.prior,move,c.radius);
            if hit.normal != float3_0 {
                p.contact = hit.normal;
                x -= hit.normal*(dot(move,hit.normal)*(1.0-hit.fraction));
            }
        }
        s.current[i] = x;
    }
    if c.shape > 0.0 { match_shape(s); }
    for pass in c.iterations {
        if c.stretch > 0.0 { stretch(s.current,s.particles,s.edges,c.stretch,(pass & 1) != 0); }
        if c.volume > 0.0 { pressure(s); }
        if collisions {
            for &p,i in s.particles {
                let n = sim::project(w,s.current[i],c.radius);
                if n != float3_0 { p.contact = n; }
            }
        }
    }
    for &p,i in s.particles {
        // Add only constraint impulses to the analytically integrated
        // velocity. Do not lose half a gravity step during free flight.
        var speed = p.velocity+(s.current[i]-p.predicted)*w.hz;
        if p.contact != float3_0 {
            let n = p.contact;
            let incoming = dot(p.velocity,n);
            let impact = max(0.0,-incoming);
            let bounce = if impact > 1.1*abs(dot(motion.dv,n)) { w.bounce*impact } else { 0.0 };
            let vn = dot(speed,n);
            let tangent = speed-n*vn;
            let slip = length(tangent);
            let push = max(0.0,max(vn,bounce)-incoming);
            speed += n*max(0.0,bounce-vn);
            if slip > 0.0 { speed -= tangent*min(1.0,w.friction*push/slip); }
        }
        if !mesh_finite(s.current[i]) || !mesh_finite(speed) { return false; }
        p.velocity = speed;
    }
    s.tick++;
    return true;
}

// Keep integer ticks distinct from display samples. Seeking within the
// last interval never changes the next tick's position or velocity.
fn solve(s: State&, c: Config, seconds: f32) -> bool {
    if s.particles.len == 0 || !valid(c) || !is_finite(seconds) { return false; }
    let ticks = max(seconds,0.0)*c.physics.hz;
    if !(ticks < 9.22e18) { return false; }
    let target = ceil(ticks) as i64;
    if s.tick < 0 || s.tick > target || s.config != c {
        if !reset(s,c) { return false; }
    }
    let motion = sim::motion(c.physics,1.0/c.physics.hz);
    while s.tick < target {
        if !step(s,motion) { s.tick = -1; return false; }
    }
    let t = 1.0-(target-ticks);
    for &p,i in s.particles {
        var x = s.current[i];
        if t < 1.0 {
            x = lerp(p.prior,x,t);
            sim::project(c.physics,x,c.radius);
        }
        s.sample[i] = x;
    }
    s.sampled_six = gradients(s.sample,s.faces,s.gradients);
    return is_finite(s.sampled_six);
}

fn center(s: const State&) -> float3 {
    if s.sample.len == 0 { return float3_0; }
    centroid(s.sample,s.particles)
}
fn volume(s: const State&) -> f32 { abs(s.sampled_six)/6.0 }

// Recreate original render indices and UVs. Smooth normals use the welded
// surface. The alternate mode smooths only within each original chart.
fn surface(m: Mesh&, s: const State&, smooth: bool = true) -> bool {
    if s.particles.len == 0 { return false; }
    m.positions.clear();
    m.normals.clear();
    m.uvs.clear();
    m.uvs1.clear();
    m.colors.clear();
    m.faces.clear();
    for i in s.indices {
        m.positions.push(s.sample[i]);
        m.normals.push(mesh_unit(s.gradients[i],v(0,1,0)));
    }
    m.uvs.append(s.uvs);
    m.uvs1.append(s.uvs1);
    m.colors.append(s.colors);
    m.faces.append(s.triangles);
    if !smooth { recompute_normals(m); }
    return true;
}
