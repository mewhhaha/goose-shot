namespace garment;
import .garment_driver;

// A frame-major sequence of parent-local deltas. Only bone-driven clips
// use this cache. Surface pins can instead use drive() on every body tick.
root struct Motion {
    parents: i32[>..] = [],
    binds: rig::Pose[>..] = [],
    times: f32[>..] = [],
    deltas: rig::Pose[>..] = [],
}

fn key(m: Motion&, r: const rig::Skeleton&, time: f32) -> bool {
    if m.parents.len != m.binds.len || m.times.len*m.binds.len != m.deltas.len ||
       (m.times.len == 0 && m.parents.len > 0) || !is_finite(time) || time < 0 ||
       r.joints.len == 0 || (m.times.len > 0 &&
       (time <= m.times[m.times.len-1] || m.parents.len != r.joints.len)) { return false; }
    for &j,i in r.joints {
        if j.parent < -1 || j.parent >= i || !valid_pose(j.bind) || !valid_pose(j.delta) { return false; }
        if m.times.len > 0 && (m.parents[i] != j.parent || m.binds[i].translation != j.bind.translation ||
                               m.binds[i].rotation != j.bind.rotation) { return false; }
    }
    for &j in r.joints {
        if m.times.len == 0 { m.parents.push(j.parent); m.binds.push(j.bind); }
        m.deltas.push(j.delta);
    }
    m.times.push(time);
    true
}

fn valid_motion(m: const Motion&) -> bool {
    if m.times.len == 0 || m.binds.len == 0 || m.parents.len != m.binds.len ||
       m.times.len*m.binds.len != m.deltas.len { return false; }
    for t,i in m.times {
        if !is_finite(t) || t < 0 || (i > 0 && t <= m.times[i-1]) { return false; }
    }
    for parent,i in m.parents {
        if parent < -1 || parent >= i || !valid_pose(m.binds[i]) { return false; }
    }
    for p in m.deltas { if !valid_pose(p) { return false; } }
    true
}

fn sample_joints(r: rig::Skeleton&, m: const Motion&, seconds: f32) {
    var a: i64 = 0;
    var b = m.times.len-1;
    while b-a > 1 {
        let middle = (a+b)/2;
        if seconds < m.times[middle] { b = middle; } else { a = middle; }
    }
    let t: f32 = if a == b { 0.0 } else { ramp(seconds,m.times[a],m.times[b]) };
    let n = m.binds.len;
    if r.joints.len == 0 {
        for p,i in m.binds { assert(rig::joint(r,m.parents[i],p.translation,p.rotation) == i); }
    }
    for &j,i in r.joints {
        let first = m.deltas[a*n+i];
        let last = m.deltas[b*n+i];
        j.delta = if t <= 0 { first } else if t >= 1 { last } else { rig::interpolate(first,last,t) };
    }
    rig::evaluate(r);
}

fn pose(r: rig::Skeleton&, m: const Motion&, seconds: f32) -> bool {
    if !is_finite(seconds) || !valid_motion(m) { return false; }
    r.joints.clear();
    sample_joints(r,m,seconds);
    true
}

fn revision(m: const Motion&) -> u64 {
    hash_combine(hash_combine(::hash(bytes_of(m.parents[..])),::hash(bytes_of(m.binds[..]))),
                 hash_combine(::hash(bytes_of(m.times[..])),::hash(bytes_of(m.deltas[..]))))
}

// Cache one pair of consecutive fixed ticks. A rewind beyond this interval,
// a new binding or any key edit replays the motion from its initial pose.
fn seek(s: State&, d: Driver&, m: const Motion&, seconds: f32) -> Report {
    var ticks = seconds*s.settings.hz;
    if s.tick < 0 || !(ticks >= 0 && ticks < 16777216) || !valid_motion(m) {
        return Report { Status.BadMotion };
    }
    let closest = floor(ticks+0.5);
    if seconds == closest/s.settings.hz { ticks = closest; }
    let goal = ceil(ticks) as i64;
    let version = revision(m);
    let replay = !d.cached || d.revision != version || d.binding != signature(d,s) ||
                 s.tick != d.tick || s.tick > goal;
    let start = if replay { 0 } else { s.tick+1 };
    var r = rig::Skeleton {};
    for tick in start..goal+1 {
        sample_joints(r,m,tick*1.0/s.settings.hz);
        let result = drive(s,d,r,tick == 0);
        if result.status != Status.Ok { return result; }
        d.revision = version;
        d.cached = true;
    }
    let factor = ticks-(goal-1);
    if factor == 1 {
        for p,i in s.current { s.sample[i] = p; }
        return d.report;
    }
    // Interpolate render samples while retaining exact tick positions and
    // velocities. Measure against the actual rig pose at the requested time.
    for &p,i in s.work { p = lerp(s.previous[i],s.current[i],factor); }
    var result = measure(s,s.work[..],s.tick);
    if result.status != Status.Ok { return result; }
    sample_joints(r,m,seconds);
    var support = Mesh {};
    let checked = targets(d,s,r,support);
    if checked.status != Status.Ok { return checked; }
    for p,i in s.work { s.sample[i] = p; }
    result.contacts = d.report.contacts;
    result.crossings = d.report.crossings;
    inspect_motion(result,s,d);
    result
}
