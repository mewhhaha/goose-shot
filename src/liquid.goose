namespace liquid;
import .liquid_pressure;

fn add(s: State&, seed: Seed) -> Status {
    if s.issued >= s.grid.particles { return Status.ParticleLimit; }
    let c .= s.settings;
    let p = seed.position;
    if outside(c,p) || clearance(c,s.vessel,p) < -1e-6*c.spacing { return Status.BlockedSource; }
    let in_cup = inside(c.vessel,local(s.vessel,p));
    s.particles.push(Parcel { s.issued,p,seed.velocity,in_cup });
    s.issued++;
    Status.Ok
}

fn emit(s: State&) -> Status {
    let h = s.settings.spacing;
    for f in s.inlets {
        let packet = f.columns*f.rows;
        let total = (f.count+packet-1)/packet;
        let hz = s.settings.hz;
        if s.tick < sim::tick_at(f.start,hz) || s.tick > ceil(sim::tick_at(f.start+f.duration,hz)) { continue; }
        // Find the first packet on this tick. Packet times always come
        // from the original schedule, without accumulating a float period.
        var lo: i64 = 0;
        var hi = total;
        while lo < hi {
            let mid = (lo+hi)/2;
            let time = f.start+f.duration*(mid*1.0/total);
            if ceil(sim::tick_at(time,s.settings.hz)) as i64 < s.tick { lo = mid+1; } else { hi = mid; }
        }
        for k in lo..total {
            let time = f.start+f.duration*(k*1.0/total);
            if ceil(sim::tick_at(time,s.settings.hz)) as i64 != s.tick { break; }
            for i in min(packet,f.count-k*packet) {
                let x = i%f.columns;
                let z = i/f.columns;
                let p = f.center+v(x-0.5*(f.columns-1),0,z-0.5*(f.rows-1))*h;
                let status = add(s,Seed { p,f.velocity });
                if status != Status.Ok { return status; }
            }
        }
    }
    Status.Ok
}

fn reset(s: State&, p: const Plan&, c: const Settings&) -> Status {
    s.ready = false;
    let g = layout(p,c);
    if g.status != Status.Ok { return g.status; }
    s.grid = g;
    s.settings = c;
    s.initial.clear();
    s.initial.append(p.initial[..]);
    s.inlets.clear();
    s.inlets.append(p.inlets[..]);
    s.keys.clear();
    s.keys.append(p.keys[..]);
    s.heads.resize(g.cells,-1);
    s.work.clear();
    s.pairs.clear();
    s.particles.clear();
    s.vessel = sample(s.keys[..],0);
    s.tick = 0;
    s.steps = 0;
    s.peak_pairs = 0;
    s.penetration = 0;
    s.issued = 0;
    s.escaped = 0;
    for seed in s.initial {
        let result = add(s,seed);
        if result != Status.Ok { return result; }
    }
    let status = emit(s);
    s.ready = status == Status.Ok;
    status
}

// Limit relative travel against a translating and rotating thin wall.
// A substep advances at most 0.48 spacings, shorter than half the
// expanded wall thickness even at the minimum supported wall size.
fn advance(s: State&) -> Status {
    let c .= s.settings;
    let start = s.vessel;
    let next = sample(s.keys[..],(s.tick+1)*1.0/c.hz);
    let q = mul(next.rotation,conjugate(start.rotation));
    let angle = 2*trig::atan2(length(v(q.x,q.y,q.z)),abs(q.w));
    let reach = length(c.vessel.half+float3_1*(c.vessel.wall+c.spacing));
    let wall_speed = (distance(start.translation,next.translation)+angle*reach)*c.hz;
    let tick: f32 = 1.0/c.hz;
    var remaining = tick;
    var used: i64 = 0;
    while remaining > 0 {
        var fastest: f32 = 0;
        for &p in s.particles { fastest = max(fastest,length_sq(p.velocity)); }
        let speed = sqrt(fastest)+wall_speed+length(c.gravity)*remaining;
        let count = max(1.0,ceil(remaining*speed/(0.48*c.spacing)));
        if count+used > c.limits.substeps || s.steps >= c.limits.steps { return Status.StepLimit; }
        let dt: f32 = remaining/count;
        remaining = if count == 1 { 0.0 } else { remaining-dt };
        let pose = if count == 1 { next } else { rig::interpolate(start,next,1-remaining/tick) };
        let status = substep(s,pose,dt);
        if status != Status.Ok { return status; }
        used++;
    }
    s.tick++;
    emit(s)
}

fn report(s: const State&) -> Report {
    let c .= s.settings;
    var retained: i64 = 0;
    var spilled: i64 = 0;
    var transit: i64 = 0;
    var top: f32 = 0;
    var sum: f64 = 0;
    for &p in s.particles {
        if inside(c.vessel,local(s.vessel,p.position)) { retained++; }
        else if p.entered { spilled++; }
        else { transit++; }
        let v2 = length_sq(p.velocity);
        top = max(top,v2);
        sum += v2;
    }
    let rms = sqrt(sum/max(1,s.particles.len)) as f32;
    let input = volume(c,s.initial.len);
    let fed = volume(c,s.issued-s.initial.len);
    let kept = volume(c,retained);
    let out = volume(c,spilled);
    let air = volume(c,transit);
    let lost = volume(c,s.escaped);
    let error = abs(input+fed-(kept+out+air+lost));
    Report { Status.Ok,s.tick,s.steps,s.peak_pairs,s.penetration,sqrt(top),rms,input,fed,kept,air,out,lost,error }
}

fn solve(s: State&, p: const Plan&, c: const Settings&, time: f32) -> Report {
    if !is_finite(time) || time < 0 || c.hz <= 0 { return Report { Status.BadSettings }; }
    let t = sim::tick_at(time,c.hz);
    if t > c.limits.steps || t > 1048576 { return Report { Status.StepLimit }; }
    let goal = floor(t) as i64;
    if !s.ready || s.tick > goal || s.settings != c || s.initial != p.initial ||
       s.inlets != p.inlets || s.keys != p.keys {
        let status = reset(s,p,c);
        if status != Status.Ok { return Report { status }; }
    }
    while s.tick < goal {
        let status = advance(s);
        if status != Status.Ok {
            s.ready = false;
            return Report { status,s.tick,s.steps,s.peak_pairs,s.penetration };
        }
    }
    report(s)
}
