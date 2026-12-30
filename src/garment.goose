namespace garment;
import .garment_weave;

fn project(points: float3[:], particles: const Particle[:], a: i32, b: i32, rest: f32, amount: f32) {
    let wa = particles[a].movable;
    let wb = particles[b].movable;
    let total = wa+wb;
    if total == 0 || amount == 0 { return; }
    let delta = points[b]-points[a];
    if rest == 0 && amount == 1 {
        let join = if wa == 0 { points[a] } else if wb == 0 { points[b] }
                   else { points[a]+delta*(wa/total) };
        points[a] = join;
        points[b] = join;
        return;
    }
    let size = length(delta);
    if size == 0 { return; }
    let correction = delta*(amount*(1.0-rest/size)/total);
    points[a] += correction*wa;
    points[b] -= correction*wb;
}

fn predict(s: State&) {
    let cfg = s.settings;
    let dt: f32 = 1.0/cfg.hz;
    let travel = dt/(1+cfg.fabric.damping*dt);
    // A changed tick rate rescales compliance once. A reset must keep
    // the assigned material and any point loads intact.
    if s.weave_hz > 0 && s.weave_hz != cfg.hz {
        let scale: f32 = (cfg.hz*cfg.hz)*1.0/(s.weave_hz*s.weave_hz);
        for &t in s.threads { t.alpha *= scale; }
        for &h in s.hinges { h.alpha *= scale; }
        s.weave_hz = cfg.hz;
    }
    for &t in s.threads { t.lambda = float3_0; }
    for &h in s.hinges { h.lambda = 0; }
    for &p,i in s.particles {
        p.movable = if p.fixed { 0.0 } else { p.inverse };
        s.work[i] = if p.fixed { p.rest } else { s.current[i]+(p.velocity+cfg.acceleration*dt)*travel };
    }
}

fn relax(s: State&, pass: i64, strain_threshold: f32 = 0) {
    let reverse = (s.tick+pass)%2 == 1;
    let fabric = s.settings.fabric;
    let x = s.work[..];
    let particles = s.particles[..];
    if s.threads.len > 0 { project_weave(s,reverse); }
    else {
        for i in s.edges.len {
            let e .= s.edges[if reverse { s.edges.len-1-i } else { i }];
            project(x,particles,e.a,e.b,e.rest,fabric.stretch);
        }
        if fabric.bend > 0 {
            for i in s.bends.len {
                let e = s.bends[if reverse { s.bends.len-1-i } else { i }];
                project(x,particles,e.a,e.b,e.rest,fabric.bend);
            }
        }
    }
    join_seams(s);
    if strain_threshold > 0 {
        // Check for localized strain after stitching and bending.
        // Sweep in reverse order so a seam can redistribute tension
        // back into the panel. Compressed folds stay free.
        for i in s.edges.len {
            let e .= s.edges[if reverse { i } else { s.edges.len-1-i }];
            let cap = e.rest*(1+strain_threshold);
            if length_sq(x[e.a]-x[e.b]) > cap*cap {
                project(x,particles,e.a,e.b,cap,1);
            }
        }
        join_seams(s);
    }
}

fn join_seams(s: State&) {
    let x = s.work[..];
    let particles = s.particles[..];
    let time: f32 = (s.tick+1)*1.0/s.settings.hz;
    for &link in s.stitches {
        let gap = if time >= link.close_time { 0.0 } else { link.gap*(1.0-time/link.close_time) };
        project(x,particles,link.a,link.b,gap,link.strength);
    }
}

fn measure(s: const State&, points: const float3[:], tick: i64) -> Report {
    var report = Report { tick:tick };
    for p,i in points {
        if !mesh_finite(p) { return Report { status:Status.Unstable,vertex:i,tick:tick }; }
    }
    for &link in s.stitches {
        let d = distance(points[link.a],points[link.b]);
        if !is_finite(d) { return Report { status:Status.Unstable,seam:link.seam,tick:tick }; }
        report.max_gap = max(report.max_gap,d);
    }
    for &edge,i in s.edges {
        let ratio = distance(points[edge.a],points[edge.b])/edge.rest;
        if !mesh_positive(ratio) { return Report { status:Status.Unstable,edge:i,tick:tick }; }
        report.max_stretch = max(report.max_stretch,ratio-1.0);
    }
    report
}

fn commit(s: State&) -> Report {
    let tick = s.tick+1;
    let r = measure(s,s.work[..],tick);
    if r.status != Status.Ok { return r; }
    for p,i in s.work {
        if !mesh_finite((p-s.current[i])*s.settings.hz) {
            return Report { status:Status.Unstable,vertex:i,tick:tick };
        }
    }
    for p,i in s.work {
        s.particles[i].velocity = (p-s.current[i])*s.settings.hz;
        s.previous[i] = s.current[i];
        s.current[i] = p;
        s.sample[i] = p;
    }
    s.tick = tick;
    r
}

fn step(s: State&) -> Report {
    if s.tick < 0 { return Report { Status.BadMesh }; }
    predict(s);
    for pass in s.settings.iterations { relax(s,pass); }
    commit(s)
}

fn solve(s: State&, seconds: f32) -> Report {
    var ticks = seconds*s.settings.hz;
    if s.tick < 0 || !(ticks >= 0 && ticks < 16777216) { return Report { Status.BadMotion }; }
    // Recover exact tick timestamps that rounded up during multiplication.
    let closest = floor(ticks+0.5);
    if seconds == closest/s.settings.hz { ticks = closest; }
    let goal = ceil(ticks) as i64;
    if s.tick > goal { reset(s); }
    while s.tick < goal {
        let result = step(s);
        if result.status != Status.Ok { return result; }
    }
    let weight = ticks-(goal-1);
    for &p,i in s.work { p = if weight == 1 { s.current[i] } else { lerp(s.previous[i],s.current[i],weight) }; }
    let result = measure(s,s.work[..],s.tick);
    if result.status == Status.Ok { for p,i in s.work { s.sample[i] = p; } }
    result
}

fn coarse(out: Mesh&, s: const State&, rest: bool) -> bool {
    if s.tick < 0 { return false; }
    out.positions.clear();
    out.normals.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.faces.clear();
    for index in s.indices {
        out.positions.push(if rest { s.particles[index].rest } else { s.sample[index] });
    }
    out.normals.append(s.normals);
    out.uvs.append(s.uvs);
    out.uvs1.append(s.uvs1);
    out.colors.append(s.colors);
    out.faces.append(s.triangles);
    recompute_normals(out);
    true
}

fn surface(out: Mesh&, s: const State&) -> bool { coarse(out,s,false) }

fn bytes(s: const State&) -> i64 {
    bytes_of(s.threads[..]).len + bytes_of(s.hinges[..]).len +
    bytes_of(s.particles[..]).len + bytes_of(s.edges[..]).len + bytes_of(s.bends[..]).len +
    bytes_of(s.stitches[..]).len + bytes_of(s.faces[..]).len + bytes_of(s.indices[..]).len +
    bytes_of(s.triangles[..]).len + bytes_of(s.normals[..]).len + bytes_of(s.uvs[..]).len +
    bytes_of(s.uvs1[..]).len + bytes_of(s.colors[..]).len + bytes_of(s.current[..]).len + bytes_of(s.previous[..]).len +
    bytes_of(s.work[..]).len + bytes_of(s.sample[..]).len
}
