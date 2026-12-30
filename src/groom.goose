// A groom stores guide curves. Only guides take simulation steps.
// Child strands are generated directly in the output mesh at sample time.
namespace groom;
import .sim;
import .sim_clock;

struct Brush {
    count: i64 = 128,
    seed: u64 = 1,
    segments: i64 = 6,
    length: f32 = 0.18,
    variation: f32 = 0.2,
    comb: float3 = float3_0,
    splay: f32 = 0.12,
    curl: f32 = 0.0,
    turns: f32 = 1.0,
}

// Optional vertex attributes for partings, cowlicks and shaped cuts.
struct Stroke { comb: float3 = float3_0, length_scale: f32 = 1.0 }

struct Style {
    children: i64 = 4,
    sides: i64 = 3,
    radius: f32 = 0.003,
    tip: f32 = 0.15,
    spread: f32 = 0.015,
    clump: f32 = 0.55,
    frizz: f32 = 0.08,
    trim: f32 = 0.08,
    dye: bool = false,
}

struct Dynamics {
    physics: sim::Physics = sim::Physics { drag: 6.0 },
    bend_hz: f32 = 8.0,
    root_hz: f32 = 16.0,
    radius: f32 = 0.0,
    gust: float3 = float3_0,
    gust_hz: f32 = 1.0,
    wave: float3 = float3_0,
    sway: float3 = float3_0,
    sway_hz: f32 = 1.0,
}

struct Guide { first: i64, count: i64, seed: u64, axis: float3, side: float3 }
struct Knot {
    rest: float3,
    span: f32,
    local: float3,  // unit rest direction in the preceding segment's frame
    current: float3,
    previous: float3,
    velocity: float3 = float3_0,
    point: float3,  // final interpolated sample
}

root struct State {
    guides: Guide[>..] = [],
    knots: Knot[>..] = [],
    settings: Dynamics = Dynamics {},
    tick: i64 = 0,
    driven: bool = false,
    revision: u64 = 0,
    sample_time: f32 = 0,
}

fn clear(s: State&) {
    s.guides.clear();
    s.knots.clear();
    s.tick = 0;
    s.driven = false;
    s.revision = 0;
    s.sample_time = 0;
}

fn reset(s: State&) {
    for &k in s.knots {
        k.current = k.rest;
        k.previous = k.rest;
        k.velocity = float3_0;
        k.point = k.rest;
    }
    s.tick = 0;
    s.driven = false;
    s.revision = 0;
    s.sample_time = 0;
}

fn transverse(n: float3) -> float3 {
    let a = if abs(n.y) < 0.9 { v(0,1,0) } else { v(1,0,0) };
    normalize(cross(n,a))
}

// Append an authored curve. The optional scalp normal orients the disk
// of child roots. Use a distinct seed per guide for independent children.
fn guide(s: State&, points: const float3[:], seed: u64, normal: float3 = float3_0) -> bool {
    if points.len < 2 || !mesh_finite(normal) || !mesh_finite(points[0]) { return false; }
    for i in 1..points.len {
        if !mesh_positive(length_sq(points[i]-points[i-1])) { return false; }
    }
    if s.tick != 0 || s.driven { reset(s); }
    var axis = mesh_unit(normal, normalize(points[1]-points[0]));
    var side = transverse(axis);
    s.guides.push(Guide { s.knots.len, points.len, seed, axis, side });
    for p,i in points {
        var span: f32 = 0.0;
        var local = float3_0;
        if i > 0 {
            let d = p-points[i-1];
            span = length(d);
            let dir = d/span;
            local = v(dot(dir,side), dot(dir,cross(axis,side)), dot(dir,axis));
            side = mesh_transport(side,axis,dir);
            axis = dir;
        }
        s.knots.push(Knot { rest: p, span: span, local: local, current: p, previous: p, point: p });
    }
    return true;
}

fn unit_range(x: f32) -> bool { x >= 0.0 && x <= 1.0 }

// Split a uniform simplex sample into four pieces, then combine the
// fourth with one chosen vertex. The resulting density is proportional
// to the linearly interpolated vertex weights, with no rejection loop.
fn barycentric(r: rng&, weights: float3) -> float3 {
    var a = rand_f32(r);
    var b = rand_f32(r);
    var c = rand_f32(r);
    if b < a { swap(a,b); }
    if c < b { swap(b,c); }
    if b < a { swap(a,b); }
    var q = v(a,b-a,c-b);
    let pick = rand_f32(r) * (weights.x+weights.y+weights.z);
    if pick < weights.x { q.x += 1.0-c; }
    else if pick < weights.x+weights.y { q.y += 1.0-c; }
    else { q.z += 1.0-c; }
    return q;
}

fn mask(density: const f32[:], f: int3) -> float3 {
    if density.len == 0 { return float3_1; }
    return v(density[f.x],density[f.y],density[f.z]);
}

// Replace the guides with an area-weighted sample of a triangle mesh.
// Skip degenerate and zero-density faces. Sample IDs own their RNG streams.
fn scatter(s: State&, scalp: const Mesh&, b: Brush, density: const f32[:] = [],
           strokes: const Stroke[:] = []) -> bool {
    let n = scalp.positions.len;
    if n < 3 || (scalp.normals.len != 0 && scalp.normals.len != n) ||
       (density.len != 0 && density.len != n) || (strokes.len != 0 && strokes.len != n) ||
       b.count < 1 || b.segments < 1 ||
       b.segments >= 2147483647 || b.count > 2147483647/(b.segments+1) ||
       !mesh_positive(b.length) || !unit_range(b.variation) || b.variation == 1.0 ||
       !mesh_finite(b.comb) || !is_finite(b.splay) || b.splay < 0.0 ||
       !is_finite(b.curl) || !is_finite(b.turns) { return false; }
    for d in density { if d < 0.0 || !is_finite(d) { return false; } }
    for stroke in strokes {
        if !mesh_finite(stroke.comb) || !mesh_positive(stroke.length_scale) { return false; }
    }
    var cdf: f64[>..] = [];
    var total: f64 = 0.0;
    let pos = scalp.positions[..];
    for f in scalp.faces {
        if f.x < 0 || f.y < 0 || f.z < 0 || f.x >= n || f.y >= n || f.z >= n { return false; }
        let area = length(cross(pos[f.y]-pos[f.x],pos[f.z]-pos[f.x]));
        let d = mask(density,f);
        total += (area as f64) * (d.x+d.y+d.z);
        cdf.push(total);
    }
    if !is_finite(total) || total <= 0.0 { return false; }
    clear(s);
    var points: float3[>..] = [];
    for i in b.count {
        let seed = hash_combine(hash(b.seed),hash(i));
        var r = rng { seed };
        let pick = rand_f32(r)*total;
        var lo = 0;
        var hi = cdf.len-1;
        while lo < hi {
            let mid = (lo+hi)/2;
            if cdf[mid] <= pick { lo = mid+1; } else { hi = mid; }
        }
        let f = scalp.faces[lo];
        let q = barycentric(r, mask(density,f));
        var p = pos[f.x]*q.x + pos[f.y]*q.y + pos[f.z]*q.z;
        var normal = normalize(cross(pos[f.y]-pos[f.x],pos[f.z]-pos[f.x]));
        if scalp.normals.len == n {
            let ns = scalp.normals[..];
            normal = mesh_unit(ns[f.x]*q.x + ns[f.y]*q.y + ns[f.z]*q.z, normal);
        }
        let side = transverse(normal);
        let up = cross(normal,side);
        var direction = b.comb;
        var scale: f32 = 1.0;
        if strokes.len != 0 {
            let a = strokes[f.x];
            let b0 = strokes[f.y];
            let c = strokes[f.z];
            direction += a.comb*q.x + b0.comb*q.y + c.comb*q.z;
            scale = a.length_scale*q.x + b0.length_scale*q.y + c.length_scale*q.z;
        }
        let comb = direction - normal*dot(direction,normal);
        let tilt = sim::random_offset(r,float3_1*b.splay);
        let spread = side*tilt.x + up*tilt.y;
        let phase = rand_f32(r)*6.283185307;
        let span = scale*b.length*(1.0 + b.variation*(2.0*rand_f32(r)-1.0))/b.segments;
        points.clear();
        points.push(p);
        for j in b.segments {
            let t: f32 = (j+0.5)/b.segments;
            let turn = phase+6.283185307*b.turns*t;
            var dir = normal + spread + comb*t;
            if b.curl != 0.0 { dir += (side*trig::cos(turn)+up*trig::sin(turn))*b.curl; }
            p += mesh_unit(dir,normal)*span;
            points.push(p);
        }
        if !guide(s,points,seed,normal) { clear(s); return false; }
    }
    return true;
}

// Restrict a direction to a spherical cap. The nearest point on the
// boundary retains the old azimuth. A head-on hit uses the guide frame.
fn limit(dir: float3, normal: float3, lower: f32, hint: float3) -> float3 {
    let c = dot(dir,normal);
    if c >= lower { return dir; }
    var tangent = dir-normal*c;
    if length_sq(tangent) < 1e-12 { tangent = hint-normal*dot(hint,normal); }
    if length_sq(tangent) < 1e-12 { tangent = transverse(normal); }
    let h = min(lower,1.0);
    return normal*h + normalize(tangent)*sqrt(max(0.0,1.0-h*h));
}

// The allowed cone depends on whether the closest point on the link
// would be its end or an interior tangent. Test the complete segment.
fn constrain(d: const Dynamics&, start: float3, span: f32, var dir: float3, side: float3) -> float3 {
    let w .= d.physics;
    for pass in 2 {
        let before = dir;
        for ball in w.spheres {
            let r = ball.radius+d.radius;
            let v0 = start-ball.center;
            let d2 = length_sq(v0);
            if d2 >= (r+span)*(r+span) || d2 == 0.0 { continue; }
            let dist = sqrt(d2);
            let sq = max(0.0, (dist-r)*(dist+r));
            let bound = if span*span >= sq { -sqrt(sq)/dist }
                        else { -(sq+span*span)/(2.0*dist*span) };
            dir = limit(dir,v0/dist,bound,side);
        }
        if w.ground { dir = limit(dir,v(0,1,0),(w.floor_y+d.radius-start.y)/span,side); }
        if dir == before || w.spheres.len == 0 { break; }
    }
    return dir;
}

fn spring(hz: f32, dt: f32) -> f32 {
    let a = 6.283185307*hz*dt;
    1.0-1.0/(1.0+a*a)
}

// A backward spring update toward local rest curvature, followed by
// inextensible root-to-tip reconstruction. Guide count drives solve cost.
fn step(s: State&, motion: sim::Motion, root: f32, bend: f32) {
    let d .= s.settings;
    let w .= d.physics;
    let dt: f32 = 1.0/w.hz;
    let t: f32 = (s.tick+1)*dt;
    let phase = 6.283185307*t;
    let move = d.sway*trig::sin(phase*d.sway_hz);
    let collide = w.ground || w.spheres.len > 0;
    for g in s.guides {
        let points = s.knots[g.first..g.first+g.count];
        let anchor .= points[0];
        anchor.previous = anchor.current;
        anchor.current = anchor.rest+move;
        var dv = motion.dv;
        if d.gust != float3_0 {
            let pulse = trig::sin(phase*d.gust_hz + dot(d.wave,anchor.rest));
            dv += d.gust*(pulse*(1.0-motion.keep));
        }
        var axis = g.axis;
        var side = g.side;
        var parent = anchor.current;
        for j in 1..g.count {
            let k .= points[j];
            let u = k.local;
            let rest = side*u.x + cross(axis,side)*u.y + axis*u.z;
            let hold = if j == 1 { root } else { bend };
            let free = k.current + (k.velocity*motion.keep + dv)*dt;
            let delta = lerp(free-parent, rest*k.span, hold);
            var dir = mesh_unit(delta,rest);
            var drag: f32 = 1.0;
            if collide {
                let allowed = constrain(d,parent,k.span,dir,side);
                if allowed != dir { drag = 1.0-w.friction; }
                dir = allowed;
            }
            k.previous = k.current;
            k.current = parent + dir*k.span;
            k.velocity = (k.current-k.previous)*(w.hz*drag);
            parent = k.current;
            side = mesh_transport(side,axis,dir);
            axis = dir;
        }
    }
    s.tick++;
}

fn valid(d: const Dynamics&) -> bool {
    let w .= d.physics;
    if w.hz < 1 || !mesh_finite(w.gravity) || !mesh_finite(w.wind) || !is_finite(w.drag) ||
       w.drag < 0.0 || !is_finite(w.floor_y) || !unit_range(w.friction) ||
       !is_finite(d.radius) || d.radius < 0.0 || !is_finite(d.root_hz) || d.root_hz < 0.0 ||
       !is_finite(d.bend_hz) || d.bend_hz < 0.0 || !mesh_finite(d.gust) ||
       !is_finite(d.gust_hz) || !mesh_finite(d.wave) || !mesh_finite(d.sway) ||
       !is_finite(d.sway_hz) { return false; }
    for body in w.spheres {
        if !mesh_finite(body.center) || !mesh_positive(body.radius) { return false; }
    }
    return true;
}

fn solve(s: State&, d: Dynamics, time: f32) -> bool {
    if !valid(d) || !is_finite(time) { return false; }
    let ticks = sim::tick_at(max(time,0.0),d.physics.hz);
    if !(ticks < 9.22e18) { return false; }
    let target = ceil(ticks) as i64;
    if s.driven || target < s.tick || d != s.settings {
        reset(s);
        s.settings = d;
    }
    let dt: f32 = 1.0/d.physics.hz;
    let motion = sim::motion(d.physics,dt);
    let root = spring(d.root_hz,dt);
    let bend = spring(d.bend_hz,dt);
    while s.tick < target { step(s,motion,root,bend); }

    // Sub-frame sampling never advances the cached trajectory. Reproject
    // interpolated links to retain the same lengths between ticks.
    let blend = (1.0-(target-ticks)) as f32;
    if blend == 1.0 {
        for &k in s.knots { k.point = k.current; }
        return true;
    }
    for g in s.guides {
        let points = s.knots[g.first..g.first+g.count];
        points[0].point = lerp(points[0].previous,points[0].current,blend);
        for j in 1..g.count {
            let prev = points[j-1];
            let k .= points[j];
            let p = lerp(k.previous,k.current,blend);
            var dir = mesh_unit(p-prev.point,(k.current-prev.current)/k.span);
            dir = constrain(d,prev.point,k.span,dir,g.side);
            k.point = prev.point+dir*k.span;
        }
    }
    return true;
}

fn point(s: const State&, id: i64, knot: i64) -> float3 {
    let g = s.guides[id];
    assert(knot >= 0 && knot < g.count);
    s.knots[g.first+knot].point
}

struct Section { center: float3, side: float3, up: float3, t: f32 }

fn sections(frames: Section[>..]&, g: Guide, knots: const Knot[:]) {
    frames.clear();
    var length: f32 = 0.0;
    for &k in knots { length += k.span; }
    var along: f32 = 0.0;
    var axis = g.axis;
    var side = g.side;
    for &k,i in knots {
        if i > 0 {
            let q = knots[min(i+1,knots.len-1)].point;
            let dir = mesh_unit(q-knots[i-1].point,axis);
            side = mesh_transport(side,axis,dir);
            axis = dir;
            along += k.span;
        }
        let t = along/length;
        frames.push(Section { k.point, side, cross(axis,side), t });
    }
}

// Resample on the shortened arc, with root dispersion in the skin plane.
// Child zero follows the simulated guide, including at the tip.
fn child(path: float3[>..]&, frames: const Section[:], style: Style, id: i64, r: rng&) {
    path.clear();
    if id == 0 {
        for &f in frames { path.push(f.center); }
        return;
    }
    let radius = sqrt(rand_f32(r))*style.spread;
    let angle = rand_f32(r)*6.283185307;
    let x = radius*trig::cos(angle);
    let y = radius*trig::sin(angle);
    let fraction = 1.0-style.trim*rand_f32(r);
    let phase = 6.283185307*rand_f32(r);
    var lo = 0;
    for &f in frames {
        let t = f.t*fraction;
        while lo < frames.len-2 && frames[lo+1].t < t { lo++; }
        let a .= frames[lo];
        let b .= frames[lo+1];
        let u = (t-a.t)/max(1.0e-20,b.t-a.t);
        let width = 1.0-style.clump*f.t*f.t*(3.0-2.0*f.t);
        let noise = style.frizz*style.spread*f.t;
        let phi = 10.0*f.t+phase;
        let dx = x*width + noise*trig::cos(phi);
        let dy = y*width + noise*trig::sin(phi);
        path.push(lerp(a.center,b.center,u) + lerp(a.side,b.side,u)*dx + lerp(a.up,b.up,u)*dy);
    }
}

fn tube(m: Mesh&, path: const float3[:], frames: const Section[:], g: Guide, style: Style,
        pigment: f32, ring: const float2[:]) {
    var axis = g.axis;
    var side = g.side;
    let count = if style.dye { style.sides } else { style.sides+1 };
    for p,i in path {
        let a = max(i-1,0);
        let b = min(i+1,path.len-1);
        let chord = path[b]-path[a];
        let dir = mesh_unit(chord,axis);
        let row = m.positions.len;
        let t = frames[i].t;
        if i == path.len-1 && style.tip == 0.0 {
            mesh_vertex(m,p,dir,float2 { if style.dye { pigment } else { 0.5 },0 });
            for j in style.sides { mesh_face(m,row-count+j,row-count+(j+1)%count,row); }
            break;
        }
        side = mesh_transport(side,axis,dir);
        axis = dir;
        let up = cross(axis,side);
        let slope = style.radius*(style.tip-1.0)*(frames[b].t-frames[a].t)/max(length(chord),1.0e-10);
        let radius = style.radius*(1.0+(style.tip-1.0)*t);
        for j in count {
            let u = if style.dye { pigment } else { (j as f32)/style.sides };
            let radial = side*ring[j].x + up*ring[j].y;
            let normal = mesh_unit(radial-axis*slope,radial);
            mesh_vertex(m,p+radial*radius,normal,float2 { u,1.0-t });
        }
        if i > 0 {
            mesh_strip(m,row-count,row,count-1);
            if style.dye {
                mesh_face(m,row-1,row-count,row+count-1);
                mesh_face(m,row+count-1,row-count,row);
            }
        }
    }
}

// Append one indexed mesh, sharing frame and centerline scratch across all
// strands. A dye chart gives each strand a stable pigment coordinate.
fn valid_style(m: const Mesh&, s: const State&, style: Style) -> bool {
    if style.children < 1 || style.sides < 3 || style.sides > 2147483646 ||
       !mesh_positive(style.radius) || !unit_range(style.tip) || !unit_range(style.clump) ||
       !unit_range(style.trim) || style.trim == 1.0 || !is_finite(style.spread) ||
       style.spread < 0.0 || !is_finite(style.frizz) || style.frizz < 0.0 ||
       s.knots.len > (2147483647-m.positions.len)/style.children/(style.sides+1) { return false; }
    true
}

fn fibres(m: Mesh&, s: const State&, style: Style = Style {}) -> bool {
    if s.driven || !valid_style(m,s,style) { return false; }
    if s.guides.len == 0 { return true; }
    let ring = mesh_circle(style.sides);
    var path: float3[>..] = [];
    var frames: Section[>..] = [];
    for g in s.guides {
        sections(frames,g,s.knots[g.first..g.first+g.count]);
        for i in style.children {
            var r = rng { hash_combine(hash(g.seed),hash(i)) };
            let pigment = rand_f32(r);
            child(path,frames,style,i,r);
            tube(m,path,frames,g,style,pigment,ring);
        }
    }
    return true;
}
