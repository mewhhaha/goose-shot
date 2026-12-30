namespace groom;
import .groom_volume;

fn valid_driver(d: const Driver&) -> bool {
    let c = d.volume;
    valid(d.dynamics) && d.dynamics.sway == float3_0 &&
    unit_range(c.carry) && unit_range(c.strength) && c.passes >= 1 && c.passes <= 8 &&
    c.budget > 0 && c.budget <= 16777216 && c.spacing >= 0 && is_finite(c.spacing*c.spacing)
}

fn vector_key(p: float3) -> u64 {
    hash_combine(::hash(p.x),hash_combine(::hash(p.y),::hash(p.z)))
}

fn revision(s: const State&, d: const Driver&, m: const Motion&) -> u64 {
    let keys = hash_combine(::hash(bytes_of(m.times[..])),::hash(bytes_of(m.frames[..])));
    var source = hash_combine(m.source,::hash(bytes_of(s.guides[..])));
    for &k in s.knots {
        source = hash_combine(source,hash_combine(vector_key(k.rest),hash_combine(vector_key(k.local),::hash(k.span))));
    }
    let v0 = d.volume;
    let controls = hash_combine(vector_key(v(v0.carry,v0.spacing,v0.strength)),
                                hash_combine(::hash(v0.passes),::hash(v0.budget)));
    hash_combine(hash_combine(keys,source),controls)
}

fn static_gap(d: const Driver&, start: float3, end: float3) -> f32 {
    let delta = end-start;
    var best: f32 = 1e30;
    let physics .= d.dynamics.physics;
    for sphere in physics.spheres {
        let at = garment::approach(start,delta,sphere.center,sphere.center);
        best = min(best,distance(start+delta*at,sphere.center)-sphere.radius);
    }
    if physics.ground { best = min(best,min(start.y,end.y)-physics.floor_y); }
    best
}

fn gap(d: const Driver&, start: float3, end: float3) -> f32 {
    let delta = end-start;
    var best = static_gap(d,start,end);
    for body in d.bodies {
        let t = garment::approach(start,delta,body.a,body.b);
        best = min(best,bone::clearance(body,start+delta*t));
    }
    best
}

// Project the whole link out of each moving capsule. The sphere centred
// on the closest point of its axis supplies the tangent cone for this
// iteration. Revisit after contact with another body or cap.
fn protect(d: const Driver&, start: float3, span: f32, var dir: float3, hint: float3) -> float3 {
    let static = d.dynamics.physics.ground || d.dynamics.physics.spheres.len > 0;
    for pass in 5 {
        let old = dir;
        if static { dir = constrain(d.dynamics,start,span,dir,hint); }
        for body in d.bodies {
            let r = body.radius+d.dynamics.radius;
            let delta = dir*span;
            let t = garment::approach(start,delta,body.a,body.b);
            let stop = start+delta*t;
            let center = bone::closest(body,stop);
            if length_sq(stop-center) >= r*r { continue; }
            let radial = start-center;
            let distance0 = length(radial);
            if distance0 == 0 { continue; }
            let sq = max(0.0,(distance0-r)*(distance0+r));
            let bound = if span*span >= sq { -sqrt(sq)/distance0 }
                        else { -(sq+span*span)/(2*distance0*span) };
            dir = limit(dir,radial/distance0,bound,hint);
        }
        if dir == old { break; }
    }
    dir
}

fn predict(s: const State&, d: Driver&, m: const Motion&, t: f32, dt: f32) -> Report {
    sample(d.frames,m,t);
    d.roots.clear();
    d.bodies.clear();
    d.points.clear();
    d.base.clear();
    for &c in m.colliders { d.bodies.push(capsule(c,d.frames[..])); }
    let dynamics .= d.dynamics;
    let carry = d.volume.carry;
    let motion = sim::motion(dynamics.physics,dt);
    let hold = spring(dynamics.root_hz,dt);
    let curl = spring(dynamics.bend_hz,dt);
    for g,i in s.guides {
        let goal = root(m,d.frames[..],i);
        let anchor = goal.translation;
        if !rigid_frame(goal) { return Report { Status.InvalidPose,i }; }
        if gap(d,anchor,anchor)+0.000001 < dynamics.radius { return Report { Status.RootInside,i }; }
        d.roots.push(goal);
        d.points.push(anchor);
        d.base.push(anchor);
        let rest_root = s.knots[g.first].rest;
        let old = if dt == 0 { rig::Pose { rest_root } } else { root(m,d.previous[..],i) };
        let turn = mul(goal.rotation,conjugate(old.rotation));
        var axis = rotate(goal.rotation,g.axis);
        var side = rotate(goal.rotation,g.side);
        var parent = anchor;
        var dv = motion.dv;
        if dynamics.gust != float3_0 {
            let phase = 6.283185307*t*dynamics.gust_hz+dot(dynamics.wave,rest_root);
            dv += dynamics.gust*(trig::sin(phase)*(1-motion.keep));
        }
        for j in 1..g.count {
            let k .= s.knots[g.first+j];
            let u = k.local;
            let target = side*u.x+cross(axis,side)*u.y+axis*u.z;
            var point = anchor+rotate(goal.rotation,k.rest-rest_root);
            if dt > 0 {
                let carried = anchor+rotate(turn,k.current-old.translation);
                let base = lerp(k.current,carried,carry);
                d.base.push(base);
                let velocity = lerp(k.velocity,rotate(turn,k.velocity),carry);
                let free = base+(velocity*motion.keep+dv)*dt;
                let weight = if j == 1 { hold } else { curl };
                point = parent+lerp(free-parent,target*k.span,weight);
                // Sweep each predicted knot relative to the moving collider.
                for &c in m.colliders {
                    let a = garment::local_point(d.previous[c.joint],k.current);
                    let b = garment::local_point(d.frames[c.joint],point);
                    let shape = bone::Capsule { c.a,c.b,c.radius+dynamics.radius };
                    let hit = garment::collide(shape,a,b,c.friction);
                    if hit.touched { point = garment::world_point(d.frames[c.joint],hit.position); }
                }
            } else { d.base.push(point); }
            let dir = protect(d,parent,k.span,mesh_unit(point-parent,target),side);
            parent += dir*k.span;
            if !mesh_finite(parent) { return Report { Status.InvalidPose,i }; }
            d.points.push(parent);
            side = mesh_transport(side,axis,dir);
            axis = dir;
        }
    }
    Report {}
}

fn rebuild(s: const State&, d: Driver&) {
    for g,i in s.guides {
        var parent = d.roots[i].translation;
        let side = rotate(d.roots[i].rotation,g.side);
        for j in 1..g.count {
            let tip = g.first+j;
            let k .= s.knots[tip];
            let dir = mesh_unit(d.points[tip]-parent,side);
            parent += protect(d,parent,k.span,dir,side)*k.span;
            d.points[tip] = parent;
        }
    }
}

fn display(s: State&, d: Driver&, m: const Motion&, time: f32) {
    sample(d.frames,m,time);
    d.roots.clear();
    d.bodies.clear();
    for &c in m.colliders { d.bodies.push(capsule(c,d.frames[..])); }
    for i in s.guides.len { d.roots.push(root(m,d.frames[..],i)); }
    for &k in s.knots { k.point = k.current; }
}

fn advance(s: State&, d: Driver&, m: const Motion&, time: f32, dt: f32, commit: bool) -> Report {
    var report = predict(s,d,m,time,dt);
    if report.status != Status.Ok { return report; }
    if d.volume.spacing > 0 && d.volume.strength > 0 {
        // Scale the repulsion at a partial time. Applying a full correction
        // immediately after a complete tick would cause visible popping.
        let fraction: f32 = if commit { 1.0 } else { min(1.0,dt*d.dynamics.physics.hz) };
        for pass in d.volume.passes {
            let count = report.contacts;
            spread(d,s,report,d.volume.strength*fraction);
            if count == report.contacts { break; }
            rebuild(s,d);
            if report.truncated { break; }
        }
    }
    for g,i in s.guides {
        report.drift = max(report.drift,distance(d.points[g.first],d.roots[i].translation));
        for j in 1..g.count {
            let tip = g.first+j;
            let a = d.points[tip-1];
            let b = d.points[tip];
            if !mesh_finite(b) { return Report { Status.InvalidPose,i }; }
            let ratio = distance(a,b)/s.knots[tip].span;
            report.stretch = max(report.stretch,abs(ratio-1));
            report.penetration = max(report.penetration,d.dynamics.radius-gap(d,a,b));
            if dt > 0 { report.speed = max(report.speed,distance(b,s.knots[tip].current)/dt); }
        }
    }
    for &k,i in s.knots {
        k.point = d.points[i];
        if commit {
            k.previous = if dt > 0 { k.current } else { k.point };
            k.current = k.point;
            k.velocity = if dt > 0 { (k.current-d.base[i])/dt } else { float3_0 };
            if k.span > 0 && static_gap(d,d.points[i-1],k.current) <= d.dynamics.radius+1e-6 {
                k.velocity *= 1-d.dynamics.physics.friction;
            }
        }
    }
    if commit {
        d.previous.clear();
        d.previous.append(d.frames[..]);
        if dt > 0 { s.tick++; }
        d.tick = s.tick;
        d.cached = report;
    }
    report
}

// Store only completed ticks. A fractional seek predicts from the last
// completed tick without altering its velocities or owner frames.
fn seek(s: State&, d: Driver&, m: const Motion&, seconds: f32) -> Report {
    d.posed = false;
    d.tightened = 0;
    if !valid_driver(d) { return Report { Status.BadSettings }; }
    let hz = d.dynamics.physics.hz;
    let ticks = sim::tick_at(seconds,hz);
    if !(ticks >= 0 && ticks < 16777216) || m.roots.len != s.guides.len || !valid_motion(m) {
        return Report { Status.BadMotion };
    }
    var at: i64 = 0;
    for g,i in s.guides {
        if g.first != at || g.count < 2 || g.count > s.knots.len-at ||
           m.roots[i].origin != s.knots[at].rest { return Report { Status.BadMotion,i }; }
        at += g.count;
    }
    if at != s.knots.len { return Report { Status.BadMotion }; }
    let goal = floor(ticks) as i64;
    let version = revision(s,d,m);
    let replay = !s.driven || s.revision != version || d.revision != version || d.tick != s.tick ||
                 s.tick > goal || s.settings != d.dynamics || d.cached_dynamics != d.dynamics;
    if replay {
        reset(s);
        let start = advance(s,d,m,0,0,true);
        if start.status != Status.Ok { return start; }
        s.settings = d.dynamics;
        d.cached_dynamics = d.dynamics;
        d.cached_volume = d.volume;
        s.driven = true;
        s.revision = version;
        d.revision = version;
    }
    let dt: f32 = 1.0/hz;
    let same = s.tick == goal;
    while s.tick < goal {
        let r = advance(s,d,m,(s.tick+1)*1.0/hz,dt,true);
        if r.status != Status.Ok { return r; }
    }
    var result = d.cached;
    if ticks > goal { result = advance(s,d,m,seconds,((ticks-goal)*dt) as f32,false); }
    else if same && !replay { display(s,d,m,seconds); }
    d.posed = result.status == Status.Ok;
    d.sample_time = seconds;
    s.sample_time = seconds;
    result
}
