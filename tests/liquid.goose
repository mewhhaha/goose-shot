import shot from "../src";
import pour from "../studies";

fn chamber(p: liquid::Plan&) {
    p.keys.push(liquid::Key { 0,rig::Pose { v(-0.08,0.108,0) } });
}

fn limits() {
    var p = liquid::Plan {};
    var c = liquid::Settings {};
    var s = liquid::State {};
    assert(liquid::layout(p,c).status == liquid::Status.BadMotion);
    chamber(p);
    p.keys.push(p.keys[0]);
    assert(liquid::layout(p,c).status == liquid::Status.BadMotion);
    p.keys.resize(1);
    c.spacing = 0;
    assert(liquid::layout(p,c).status == liquid::Status.BadSettings);
    c.spacing = 0.01;
    c.viscosity = -1;
    assert(liquid::layout(p,c).status == liquid::Status.BadSettings);
    c.viscosity = 0;
    c.limits.cells = 500;
    assert(liquid::layout(p,c).status == liquid::Status.GridLimit);
    c.limits.cells = 262144;
    let budget = liquid::layout(p,c);
    assert(budget.status == liquid::Status.Ok && budget.cells > 500);
    c.limits.bytes = budget.bytes-1;
    assert(liquid::solve(s,p,c,0).status == liquid::Status.MemoryLimit);
    c.limits.bytes++;
    assert(liquid::solve(s,p,c,0).status == liquid::Status.Ok && s.particles.len == 0);
    var m = Mesh {};
    assert(liquid::surface(m,s).status == liquid::Status.Ok && m.faces.len == 0);
    c.limits = liquid::Limits {};
    assert(liquid::solve(s,p,c,-1).status == liquid::Status.BadSettings);
    assert(liquid::solve(s,p,c,1e8).status == liquid::Status.StepLimit);
    p.inlets.push(liquid::Inlet { 0,0,v(0,0.2,0),float3_0,1,1,10 });
    assert(liquid::layout(p,c).status == liquid::Status.BadSource);
    p.inlets[0].duration = 1;
    c.limits.steps = 30;
    assert(liquid::layout(p,c).status == liquid::Status.StepLimit);
    c.limits = liquid::Limits { particles:9 };
    assert(liquid::layout(p,c).status == liquid::Status.ParticleLimit);
    c.limits = liquid::Limits {};
    p.inlets[0].center = v(-0.08,0.046,0);
    assert(liquid::solve(s,p,c,0).status == liquid::Status.BlockedSource && !s.ready);
    p.inlets.clear();
    p.initial.push(liquid::Seed { v(0,0,0) });
    assert(liquid::solve(s,p,c,0).status == liquid::Status.BlockedSource);
    p.initial[0] = liquid::Seed { v(0,0.2,0),v(100,0,0) };
    assert(liquid::solve(s,p,c,0.01).status == liquid::Status.StepLimit && !s.ready);
    p.initial[0].velocity = float3_0;
    p.initial.push(liquid::Seed { v(0.01,0.2,0) });
    p.initial.push(liquid::Seed { v(0.02,0.2,0) });
    c.limits.pairs = 1;
    assert(liquid::solve(s,p,c,0.01).status == liquid::Status.PairLimit && !s.ready);
    c.limits.pairs = 3;
    assert(liquid::solve(s,p,c,0.01).status == liquid::Status.Ok && s.peak_pairs == 3);
    assert(liquid::bytes(s) <= s.grid.bytes);
}

fn schedule() {
    var p = liquid::Plan {};
    chamber(p);
    p.initial.push(liquid::Seed { v(-0.08,0.108,0) });
    p.inlets.push(liquid::Inlet { 0.1,0.2,v(0.1,0.22,0),v(0,-0.5,0),3,2,7 });
    var c = liquid::Settings { gravity:float3_0,damping:0 };
    var s = liquid::State {};
    let before = liquid::solve(s,p,c,0.09999999);
    assert(before.status == liquid::Status.Ok && before.tick == 23 && before.inflow == 0);
    let at0 = liquid::solve(s,p,c,0.1);
    assert(at0.status == liquid::Status.Ok && at0.tick == 24);
    assert(at0.initial == liquid::volume(c,1) && at0.retained == at0.initial);
    assert(at0.inflow == liquid::volume(c,6) && at0.airborne == at0.inflow);
    assert(liquid::solve(s,p,c,0.19999999).inflow == at0.inflow);
    let last = liquid::solve(s,p,c,0.2);
    assert(last.status == liquid::Status.Ok && last.inflow == liquid::volume(c,7));
    assert(s.particles.len == 8 && s.particles[7].id == 7 && s.particles[7].position.y == 0.22);
    assert(liquid::solve(s,p,c,0.31).inflow == last.inflow);
    // Alter every type of input without moving the playhead.
    p.inlets[0].count = 6;
    assert(liquid::solve(s,p,c,0.31).inflow == at0.inflow);
    p.initial[0].position.x = -0.18;
    assert(liquid::solve(s,p,c,0.31).retained == 0);
    p.keys[0].pose.translation.x = -0.18;
    assert(liquid::solve(s,p,c,0.31).retained == at0.retained);
    c.gravity.y = -9.81;
    c.floor = false;
    let ended = liquid::solve(s,p,c,0.5);
    assert(ended.status == liquid::Status.Ok && ended.escaped == at0.inflow);
    assert(ended.retained == at0.retained && ended.error < 1e-18);
}

fn collisions() {
    var p = liquid::Plan {};
    chamber(p);
    var c = liquid::Settings { damping:0 };
    var s = liquid::State {};
    p.initial.push(liquid::Seed { v(0.1,0.2,0) });
    let r = liquid::solve(s,p,c,0.05);
    assert(r.status == liquid::Status.Ok && r.tick == 12 && r.steps == 12);
    assert(abs(s.particles[0].velocity.y+9.81*0.05) < 0.0001);
    assert(abs(s.particles[0].position.y-(0.2-9.81*78/(240*240))) < 0.00001);
    let floor0 = liquid::solve(s,p,c,0.45);
    assert(floor0.status == liquid::Status.Ok && floor0.speed < 0.0001);
    assert(abs(s.particles[0].position.y-0.0046) < 0.000001);
    c.gravity = float3_0;
    // The moving left wall travels farther than its own thickness in
    // one tick. A single endpoint test would miss the first collision.
    p.initial[0].position = v(-0.13,0.108,0);
    p.keys.push(liquid::Key { 0.02,rig::Pose { v(-0.04,0.108,0) } });
    let moved = liquid::solve(s,p,c,0.025);
    assert(moved.status == liquid::Status.Ok && moved.steps > moved.tick);
    assert(s.particles[0].position.x > -0.09041 && s.particles[0].velocity.x > 1.99);
    assert(moved.retained == moved.initial && moved.penetration < 1e-6);
    // Fast vertical motion cannot tunnel through the closed bottom.
    p.keys.resize(1);
    p.initial[0] = liquid::Seed { v(-0.08,0.06,0),v(0,-10,0) };
    let stopped = liquid::solve(s,p,c,0.025);
    assert(stopped.status == liquid::Status.Ok && stopped.speed < 1e-6);
    assert(abs(s.particles[0].position.y-0.0526) < 0.000001);
    assert(stopped.penetration < 1e-6);
}

fn surface() {
    var p = liquid::Plan {};
    chamber(p);
    var s = liquid::State {};
    var m = Mesh {};
    assert(liquid::surface(m,s).status == liquid::Status.BadSettings);
    rectangle(m,float3_0,v(1,0,0),v(0,0,1));
    m.colors.resize(m.positions.len,float4_1);
    m.uvs1.resize(m.positions.len,float2_0);
    let first = m.positions.len;
    let faces = m.faces.len;
    // Two separated droplets at the same XZ position.
    let center = v(-0.08,0.12,0);
    p.initial.push(liquid::Seed { center });
    p.initial.push(liquid::Seed { center+v(0,0.1,0) });
    let c = liquid::Settings {};
    assert(liquid::solve(s,p,c,0).status == liquid::Status.Ok);
    assert(liquid::surface(m,s,liquid::Surface { samples:50 }).status == liquid::Status.GridLimit);
    let no = liquid::surface(m,s,liquid::Surface { bytes:1 });
    assert(no.status == liquid::Status.MemoryLimit && no.bytes > 1);
    let low = liquid::surface(m,s,liquid::Surface { bytes:no.bytes });
    assert(low.status == liquid::Status.MemoryLimit && low.bytes > no.bytes);
    assert(m.positions.len == first && m.faces.len == faces);
    let ok = liquid::surface(m,s,liquid::Surface { bytes:low.bytes });
    assert(ok.status == liquid::Status.Ok && ok.vertices > 0 && ok.triangles > 0);
    assert(m.positions.len == first+ok.vertices && m.faces.len == faces+ok.triangles);
    assert(m.positions.len == m.colors.len && m.positions.len == m.uvs1.len && m.positions.len == m.normals.len);
    var above = false;
    var below = false;
    for i in first..m.positions.len {
        let q = m.positions[i];
        let n = m.normals[i];
        assert(mesh_finite(q) && abs(length_sq(n)-1) < 0.0001);
        let id = if q.y < 0.17 { 0 } else { 1 };
        let offset = q-p.initial[id].position;
        assert(length(offset) < 0.01 && dot(offset,n) > 0);
        above = above || id == 1;
        below = below || id == 0;
    }
    assert(above && below);
    for f in m.faces[faces..] {
        for i in [f.x,f.y,f.z] { assert(i >= first && i < m.positions.len); }
    }
}

// A cell spanning the inside of a wall and its top can otherwise
// connect two valid fluid samples straight through the lip.
fn check_rim(s: const liquid::State&) {
    var m = Mesh {};
    let style = liquid::Surface { step:0.39,support:1.63,level:0.63 };
    let mesh = liquid::surface(m,s,style);
    assert(mesh.status == liquid::Status.Ok && mesh.triangles == m.faces.len && mesh.triangles > 0);
    let c .= s.settings;
    for p in m.positions {
        assert(p.y >= c.lo.y && liquid::margin(c.vessel,liquid::local(s.vessel,p),0) >= -1e-6);
    }
    for f in m.faces {
        let a = m.positions[f.x];
        let b = m.positions[f.y];
        let d = m.positions[f.z];
        for p in [(a+b+d)/3,(a+b)/2,(b+d)/2,(a+d)/2] {
            assert(liquid::margin(c.vessel,liquid::local(s.vessel,p),0) >= -1e-6);
        }
    }
}

fn trial(fine: bool, viscosity: f32) -> liquid::Report {
    var p = liquid::Plan {};
    let c = pour::build(p,fine,viscosity);
    var s = liquid::State {};
    var final = liquid::Report {};
    for tick in 697 {
        let r = liquid::solve(s,p,c,tick*1.0/c.hz);
        assert(r.status == liquid::Status.Ok && r.tick == tick);
        assert(r.penetration < 1e-6 && r.error < 1e-15 && liquid::bytes(s) <= s.grid.bytes);
        assert(r.initial == 0 && r.inflow == liquid::volume(c,s.particles.len+s.escaped));
        let gap = if fine { 3 } else { 4 };
        let size = if fine { 16 } else { 9 };
        let packets = if tick < 12 { 0 } else { min(192/gap,(tick-12)/gap+1) };
        assert(r.inflow == liquid::volume(c,packets*size));
        if tick <= 384 { assert(r.spilled == 0 && r.escaped == 0); }
        if tick == 192 { assert(r.airborne > 0 && r.rms > 0.15); }
        if tick >= 204 { assert(abs(r.inflow*1e6-432) < 0.0001); }
        if tick == 384 { assert(r.retained == r.inflow && r.rms < 0.04); }
        if tick == 560 || tick == 624 { check_rim(s); }
        for &a in s.particles {
            let q = rotate(conjugate(s.vessel.rotation),a.position-s.vessel.translation);
            let d = a.position.y-c.lo.y;
            assert(d >= 0.46*c.spacing-1e-6 && mesh_finite(a.velocity));
            let h = c.vessel.half;
            let w = c.vessel.wall;
            let rad = 0.46*c.spacing-1e-6;
            // Each parcel must be in the cavity, beyond an outer wall,
            // below the base, or completely above the rim.
            let in_cup = abs(q.x) <= h.x-rad && abs(q.z) <= h.z-rad && q.y >= -h.y+rad;
            let free = abs(q.x) >= h.x+w+rad || abs(q.z) >= h.z+w+rad ||
                       q.y <= -h.y-w-rad || q.y >= h.y+rad;
            assert(in_cup || free);
        }
        final = r;
    }
    var direct = liquid::State {};
    let replay = liquid::solve(direct,p,c,2.9);
    assert(replay == final && s.particles == direct.particles);
    assert(liquid::solve(s,p,c,0.01).inflow == 0 && s.particles.len == 0);
    assert(final.airborne == 0 && final.spilled > 0);
    print("Cordial mm ",1000*c.spacing," viscosity ",viscosity," retained mL ",1e6*final.retained,
          " spilled ",1e6*final.spilled," escaped ",1e6*final.escaped," depth mm ",1000*final.penetration);
    final
}

fn main() {
    limits();
    schedule();
    collisions();
    surface();
    let a = trial(false,0.000001);
    let b = trial(true,0.000001);
    let x = trial(false,0.004);
    let y = trial(true,0.004);
    assert(a.escaped > 0 && b.escaped > 0 && x.escaped == 0 && y.escaped == 0);
    assert(max(a.retained,b.retained) < 0.00003 && min(x.retained,y.retained) > 0.00025);
    assert(abs(a.retained-b.retained) < 0.00001 && abs(x.retained-y.retained) < 0.00008);
}
