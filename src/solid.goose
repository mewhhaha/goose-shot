namespace solid;
import .solid_bind;

struct Target { pose: rig::Pose = rig::Pose {}, weight: f32 = 1 }
struct MotionKey { time: f32, target: Target }
struct Drive { keys: const MotionKey[:] }
struct Strain { ratio: f32, shear: f32 }

fn distortion(element: const Element&, x: const float3[:]) -> Strain {
    let gradient = mul(basis(x,element.cell.ids),element.inverse);
    let a = gradient[0];
    let b = gradient[1];
    let c = gradient[2];
    let diagonal = v(dot(a,a),dot(b,b),dot(c,c));
    let mixed = v(dot(a,b),dot(b,c),dot(c,a));
    let mean = (diagonal.x+diagonal.y+diagonal.z)/3.0;
    let deviation = diagonal-v(mean,mean,mean);
    // Norm of the deviatoric part of F^T F. A rigid motion or equal
    // scaling along every axis leaves this shear measure at zero.
    Strain { determinant(gradient),sqrt(length_sq(deviation)+2*length_sq(mixed)) }
}

fn strain(s: const State&, element: i64) -> Strain {
    distortion(s.elements[element],s.sample[..])
}

fn measure(s: const State&, x: const float3[:], time: f32) -> Report {
    var report = Report { time:time };
    for &element,i in s.elements {
        let local = distortion(element,x);
        let error = abs(local.ratio-1.0);
        if !is_finite(error) || !is_finite(local.shear) {
            return Report { status:Status.Unstable,element:i,region:element.cell.region,time:time };
        }
        let worst = error > report.max_volume_error;
        report.max_volume_error = max(report.max_volume_error,error);
        report.max_shear = max(report.max_shear,local.shear);
        var flag = worst && report.status == Status.Ok;
        if local.ratio <= 0 {
            report.inversions++;
            flag = report.status != Status.Inverted;
            report.status = Status.Inverted;
        } else if report.status == Status.Ok &&
                  (error > s.settings.max_volume_error || local.shear > s.settings.max_shear) {
            flag = true;
            report.status = Status.Unstable;
        }
        if flag { report.element = i; report.region = element.cell.region; }
    }
    report
}

fn edges(x: float3[:], particles: const Particle[:], links: const Edge[:]) {
    for &link in links {
        let wa = particles[link.a].movable;
        let wb = particles[link.b].movable;
        if wa+wb == 0 || link.shear == 0 { continue; }
        let d = x[link.b]-x[link.a];
        let size = length(d);
        if size == 0 { continue; }
        let change = d*(link.shear*(size-link.rest)/(size*(wa+wb)));
        x[link.a] += change*wa;
        x[link.b] -= change*wb;
    }
}

fn volumes(x: float3[:], particles: const Particle[:], elements: const Element[:], reverse: bool) {
    for n in elements.len {
        let i = if reverse { elements.len-1-n } else { n };
        let e .= elements[i];
        if e.volume == 0 { continue; }
        let id = e.cell.ids;
        let a = x[id[0]];
        let b = x[id[1]]-a;
        let c = x[id[2]]-a;
        let d = x[id[3]]-a;
        // Six times signed volume and its exact four point gradients.
        let g1 = cross(c,d);
        let g2 = cross(d,b);
        let g3 = cross(b,c);
        let g0 = -(g1+g2+g3);
        let w0 = particles[id[0]].movable;
        let w1 = particles[id[1]].movable;
        let w2 = particles[id[2]].movable;
        let w3 = particles[id[3]].movable;
        let den = length_sq(g0)*w0+length_sq(g1)*w1+length_sq(g2)*w2+length_sq(g3)*w3;
        if den <= 0 { continue; }
        let correction = (e.rest_six-dot(b,g1))*e.volume/den;
        x[id[0]] += g0*(w0*correction);
        x[id[1]] += g1*(w1*correction);
        x[id[2]] += g2*(w2*correction);
        x[id[3]] += g3*(w3*correction);
    }
}

fn valid(target: Target) -> bool {
    target.weight >= 0.0 && target.weight <= 1.0 && mesh_finite(target.pose.translation) &&
    mesh_positive(length_sq(target.pose.rotation))
}

// A failed solve leaves the last accepted positions and velocities intact.
fn advance(s: State&, targets: const Target[:], initial: bool) -> Report {
    let cfg = s.settings;
    let tick = if initial { 0 } else { s.tick+1 };
    let dt: f32 = 1.0/cfg.hz;
    let time: f32 = tick*1.0/cfg.hz;
    if s.tick < 0 || targets.len != s.anchors { return Report { status:Status.InvalidMotion,time:time }; }
    for target in targets {
        if !valid(target) { return Report { status:Status.InvalidMotion,time:time }; }
    }
    for &p,i in s.particles {
        let drag = 1.0/(1.0+p.damping*dt);
        var prediction = if initial { p.rest }
                         else { s.current[i]+(p.velocity+cfg.acceleration*dt)*(dt*drag) };
        p.movable = p.inverse;
        if p.anchor >= 0 {
            let goal = targets[p.anchor];
            let pose = goal.pose;
            let position = pose.translation+rotate(normalize(pose.rotation),p.rest);
            prediction = if goal.weight == 1 { position } else { lerp(prediction,position,goal.weight) };
            p.movable *= 1.0-goal.weight;
        }
        s.work[i] = prediction;
    }
    for pass in cfg.iterations {
        edges(s.work[..],s.particles[..],s.edges[..]);
        volumes(s.work[..],s.particles[..],s.elements[..],pass%2 == 1);
    }
    let report = measure(s,s.work[..],time);
    if report.status != Status.Ok { return report; }
    for &p,i in s.particles {
        let next = s.work[i];
        let last = if initial { next } else { s.current[i] };
        p.velocity = (next-last)*cfg.hz;
        s.prior[i] = last;
        s.current[i] = next;
        s.sample[i] = next;
    }
    s.tick = tick;
    report
}

fn step(s: State&, targets: const Target[:] = []) -> Report {
    s.signature = 0;
    advance(s,targets,false)
}

fn interpolate(keys: const MotionKey[:], time: f32) -> Target {
    if time <= keys[0].time { return keys[0].target; }
    var low = 0;
    var high = keys.len-1;
    if time >= keys[high].time { return keys[high].target; }
    while high-low > 1 {
        let mid = low+(high-low)/2;
        if time > keys[mid].time { low = mid; }
        else { high = mid; }
    }
    let b = keys[high];
    if time == b.time { return b.target; }
    let a = keys[low];
    let k = ramp(time,a.time,b.time);
    Target { rig::interpolate(a.target.pose,b.target.pose,k),lerp(a.target.weight,b.target.weight,k) }
}

// Sample a fresh or cached timeline. Rewind and edited keys replay
// deterministic fixed ticks. Fractional samples never feed the next step.
fn solve(s: State&, seconds: f32, tracks: const Drive[:] = []) -> Report {
    if s.tick < 0 || tracks.len != s.anchors || !is_finite(seconds) || seconds < 0 ||
       seconds*s.settings.hz >= 16777216 {
        return Report { status:Status.InvalidMotion,time:seconds };
    }
    var signature: u64 = 1;
    for &track in tracks {
        if track.keys.len == 0 { return Report { status:Status.InvalidMotion }; }
        var previous: f32 = -1;
        for key in track.keys {
            if !valid(key.target) || !is_finite(key.time) || key.time < 0 || key.time <= previous {
                return Report { status:Status.InvalidMotion,time:key.time };
            }
            previous = key.time;
        }
        signature = hash_combine(signature,::hash(bytes_of(track.keys)));
    }
    signature |= 1;
    var ticks = seconds*s.settings.hz;
    // At 100 Hz, 0.15f * 100 is just above 15. A plain ceil would
    // simulate tick 16 and could report an inversion a whole tick early.
    // Compare the exact f32 timestamp to avoid snapping nearby samples.
    let closest = floor(ticks+0.5);
    if seconds == closest/s.settings.hz { ticks = closest; }
    let goal = ceil(ticks) as i64;
    var targets: Target[>..] = [];
    targets.resize(tracks.len,Target {});
    if s.signature != signature || goal < s.tick {
        for &track,i in tracks { targets[i] = interpolate(track.keys,0); }
        let start = advance(s,targets[..],true);
        if start.status != Status.Ok { return start; }
        s.signature = signature;
        if goal == 0 { return start; }
    }
    while s.tick < goal {
        let next: f32 = (s.tick+1)*1.0/s.settings.hz;
        for &track,i in tracks { targets[i] = interpolate(track.keys,next); }
        let result = advance(s,targets[..],false);
        // advance already measured every element and committed the sample.
        if result.status != Status.Ok || ticks == s.tick { return result; }
    }
    let weight = ticks-(goal-1);
    for &p,i in s.work {
        p = if weight == 1 { s.current[i] } else { lerp(s.prior[i],s.current[i],weight) };
    }
    let report = measure(s,s.work[..],seconds);
    if report.status == Status.Ok {
        for p,i in s.work { s.sample[i] = p; }
    }
    report
}

fn surface(out: Mesh&, s: const State&) -> bool {
    if s.tick < 0 { return false; }
    out.positions.clear();
    out.normals.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.faces.clear();
    out.uvs.append(s.uvs);
    if s.uvs.len == 0 { out.uvs.resize(s.bindings.len,float2_0); }
    out.uvs1.append(s.uvs1);
    out.colors.append(s.colors);
    out.faces.append(s.faces);
    for hit,i in s.bindings {
        let element .= s.elements[hit.element];
        let id = element.cell.ids;
        let a = s.sample[id[0]];
        let w = hit.weights;
        let frame = basis(s.sample[..],id);
        out.positions.push(a+mul(frame,v(w.y,w.z,w.w)));
        if s.normals.len == 0 { out.normals.push(v(0,1,0)); }
        else {
            let f = mul(frame,element.inverse);
            let cofactor: float3x3 = [cross(f[1],f[2]),cross(f[2],f[0]),cross(f[0],f[1])];
            out.normals.push(mesh_unit(mul(cofactor,s.normals[i]),s.normals[i]));
        }
    }
    if s.normals.len == 0 { recompute_normals(out); }
    true
}

// Live array payloads, excluding allocator capacity, bind scratch and
// caller-owned cage, motion keys and output mesh.
fn bytes(s: const State&) -> i64 {
    bytes_of(s.particles[..]).len + bytes_of(s.elements[..]).len + bytes_of(s.edges[..]).len +
    bytes_of(s.current[..]).len + bytes_of(s.prior[..]).len + bytes_of(s.work[..]).len +
    bytes_of(s.sample[..]).len + bytes_of(s.bindings[..]).len + bytes_of(s.normals[..]).len +
    bytes_of(s.uvs[..]).len + bytes_of(s.uvs1[..]).len + bytes_of(s.colors[..]).len + bytes_of(s.faces[..]).len
}
