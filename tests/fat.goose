import shot from "../src";
import binary;

fn moving(mesh: Mesh&, limits: f32[>..]&, tick: i64, hz: i64) -> bool {
    plane(mesh,0.4,0.18);
    let time: f32 = tick*1.0/hz;
    for &p in mesh.positions { p.x += min(0.2,time*0.2); }
    true
}

fn no_move(mesh: Mesh&, limits: f32[>..]&, tick: i64, hz: i64) -> bool {
    plane(mesh,0.4,0.18);
    true
}

fn stopped() {
    var rest = Mesh {};
    plane(rest,0.4,0.18);
    var s = fat::State {};
    let firm = fat::Region { thickness:0.018,attachment:0.97,damping:32 };
    let soft = fat::Region { thickness:0.018,attachment:0.12,damping:14 };
    let palette = [firm,soft];
    let paint = [fat::Paint { 0,1,1 },fat::Paint { 0,1,0 },fat::Paint { 0,1,1 },fat::Paint { 0,1,0 }];
    assert(fat::bind(s,rest,palette,paint).status == fat::Status.Ok);
    assert(fat::bytes(s) > 0);
    var soft_peak: f32 = 0;
    var firm_peak: f32 = 0;
    var settle = 0;
    var saved: fat::Motion[>..] = [];
    for i in 361 {
        assert(fat::seek(s,i,0,moving).status == fat::Status.Ok);
        if i == 130 { saved.append(s.current); }
        if i > 120 {
            let x = length(s.current[0].lag);
            soft_peak = max(soft_peak,x);
            firm_peak = max(firm_peak,length(s.current[1].lag));
            if x > 0.0001 { settle = i-120+1; }
        }
    }
    assert(soft_peak > 0.005 && soft_peak < 0.0052 && firm_peak < 0.000025);
    assert(settle >= 59 && settle <= 62);
    assert(length(s.current[0].lag) < 0.000001);
    assert(fat::seek(s,130,0,moving).status == fat::Status.Ok);
    assert(s.current == saved);
    assert(fat::seek(s,130,1,no_move).status == fat::Status.Ok);
    assert(s.current != saved && s.current[0].lag == float3_0);
    assert(fat::seek(s,130,2,moving).status == fat::Status.Ok);
    assert(s.current == saved);
}

fn compressed() {
    var rest = Mesh {};
    plane(rest,0.4,0.18);
    for uv in rest.uvs { rest.uvs1.push(uv*0.42); }
    var s = fat::State {};
    assert(fat::bind(s,rest,[fat::Region { thickness:0.012,compression:0.65 }]).status == fat::Status.Ok);
    let x: f32[4] = [0.2,0.8,0.2,0.8];
    var ceiling: f32[>..] = [];
    assert(fat::strap(ceiling,x,0.2,0.1,0.05,0.006,0.025));
    let report = fat::step(s,rest,ceiling[..]);
    assert(report.status == fat::Status.Ok && abs(report.max_compression-0.5) < 0.000001);
    assert(s.current[0].depth == 0.006 && s.current[1].depth == 0.012);
    assert(abs(report.min_clearance-0.006) < 0.000001);
    var mesh = Mesh {};
    assert(fat::surface(mesh,s));
    assert(mesh.faces == rest.faces && mesh.uvs == rest.uvs && mesh.uvs1 == rest.uvs1);
    for p,i in mesh.positions { assert(p.y >= 0.006 && p.y <= ceiling[i]); }
    let previous = s.current[0];
    ceiling[0] = 0.001;
    assert(fat::step(s,rest,ceiling[..]).status == fat::Status.Crushed);
    assert(s.current[0] == previous && s.tick == 1);
    // At 2^17 metres the smallest positive increment is 15.625 mm.
    // A computed 6 mm depth must not silently cross the strap.
    ceiling[0] = 0.006;
    for &p in rest.positions { p.y = 131072; }
    let remote = fat::reset(s,rest,ceiling[..]);
    assert(remote.status == fat::Status.BadMotion && remote.vertex == 0);
    assert(s.current[0] == previous && s.tick == 1);
    for &p in rest.positions { p.y = 0; }
    var scene = Scene {};
    assert(fat::inspect(scene,s,0.017));
    assert(fat::inspect(scene,s,0.017,at(v(1,0,0)),true));
    assert(scene.instances.len == 2);
    for i in 240 {
        let released = fat::step(s,rest);
        assert(released.status == fat::Status.Ok && released.min_clearance >= 0.00419);
    }
    assert(abs(s.current[0].depth-0.012) < 0.000001 && length(s.current[0].lag) < 0.000001);
    assert(fat::reset(s,rest).status == fat::Status.Ok && s.tick == 0);
}

fn turning() {
    var rest = Mesh {};
    plane(rest,0.4,0.18);
    var s = fat::State {};
    let profile = fat::Region { thickness:0.012,compression:0.65 };
    assert(fat::bind(s,rest,[profile]).status == fat::Status.Ok);
    for tick in 721 {
        let phase: f32 = min(tick,480)*0.0130899694;
        let rotation = spin(v(0,0,1),phase);
        let shift = v(trig::sin(phase),trig::cos(phase)-1,0)*0.2;
        var support = Mesh {};
        assert(append_transformed(support,rest,Transform { translation:shift,rotation:rotation }) == "");
        let limit: f32 = if tick < 480 { 0.006+0.002*sq(trig::sin(phase)) } else { 0.024 };
        assert(fat::step(s,support,[limit;4]).status == fat::Status.Ok);
        var mesh = Mesh {};
        assert(fat::surface(mesh,s));
        for p,i in mesh.positions {
            let actual = dot(p-support.positions[i],normalize(support.normals[i]));
            assert(actual <= limit+1e-6 && actual >= 0.0042-1e-6);
            if tick == 720 { assert(abs(actual-profile.thickness) < 1e-6); }
        }
    }
}

fn invalid() {
    var s = fat::State {};
    var rest = Mesh {};
    plane(rest,0.4,0.18);
    assert(!fat::surface(rest,s));
    let nan = binary::f32_of_bits(0x7fc00000);
    var ceiling: f32[>..] = [];
    assert(!fat::strap(ceiling,[0.0],0,2e38,2e38,0,1));
    assert(fat::bind(s,rest,[fat::Region { thickness:-0.01 }]).status == fat::Status.BadMap);
    assert(fat::bind(s,rest,[fat::Region { damping:nan }]).status == fat::Status.BadMap);
    assert(fat::bind(s,rest,[fat::Region { compression:1.2 }]).status == fat::Status.BadMap);
    assert(fat::bind(s,rest,[fat::Region {}],[fat::Paint { 0,1,0.5 };4]).status == fat::Status.BadMap);
    assert(fat::bind(s,rest,[fat::Region {}]).status == fat::Status.Ok);
    assert(fat::step(s,rest,[0.01]).status == fat::Status.BadMotion);
    assert(fat::step(s,rest,[nan;4]).status == fat::Status.BadMotion);
    rest.normals[0] = float3_0;
    assert(fat::step(s,rest).status == fat::Status.BadSupport);
    // Opposing patches move into each other's offset columns.
    var fold = Mesh {};
    plane(fold,0.1,0.1);
    rectangle(fold,v(0,0.015,0),v(0.2,0,0),v(0,0,0.2));
    let hit = fat::bind(s,fold,[fat::Region { thickness:0.01 }]);
    assert(hit.status == fat::Status.Crossing && hit.face >= 2 && hit.vertex < 4);
    // Normals converging at a tight inside corner reverse the offset.
    var corner = Mesh {};
    plane(corner,0.01,0.1);
    for &n,i in corner.normals { n = normalize(v(-corner.positions[i].x*200,0.25,0)); }
    assert(fat::bind(s,corner,[fat::Region {}]).status == fat::Status.Folded);
    assert(s.tick == 0 && s.current.len == 4 && s.map[0].thickness == 0.009);
}

fn supports() {
    var s = rig::Skeleton {};
    var model = bone::Model {};
    let ids,err = arm::build(s,model);
    assert(err.len == 0);
    var biceps = muscle::Binding {};
    var triceps = muscle::Binding {};
    assert(muscle::upper(biceps,s,model,ids).status == muscle::Status.Ok);
    assert(muscle::upper(triceps,s,model,ids,true).status == muscle::Status.Ok);
    var zero = fat::State {};
    var lean = fat::State {};
    var full = fat::State {};
    var front = muscle::Sample {};
    var back = muscle::Sample {};
    var paint: fat::Paint[>..] = [];
    let firm = fat::Region { thickness:0.002,attachment:1 };
    let thin = fat::Region { thickness:0.005,attachment:0.3 };
    let thick = fat::Region { thickness:0.014,attachment:0.2 };
    for i in 32 {
        let t: f32 = i/31.0;
        assert(arm::pose(s,ids,1.57079633*t,1.3*t));
        assert(muscle::sample(front,biceps,s,model,t).status == muscle::Status.Ok);
        assert(muscle::sample(back,triceps,s,model).status == muscle::Status.Ok);
        var support = Mesh {};
        assert(arm::envelope(support,s,model,ids,front,back,12,16));
        if i == 0 {
            for uv in support.uvs {
                let k = ease(ramp(min(uv.y,1-uv.y),0.015,0.31),Ease.Smooth);
                paint.push(fat::Paint { 0,1,k });
            }
            assert(fat::bind(zero,support,[fat::Region { thickness:0 }]).status == fat::Status.Ok);
            assert(fat::bind(lean,support,[firm,thin],paint[..]).status == fat::Status.Ok);
            assert(fat::bind(full,support,[firm,thick],paint[..]).status == fat::Status.Ok);
        } else {
            assert(fat::step(zero,support).status == fat::Status.Ok);
            assert(fat::step(lean,support).status == fat::Status.Ok);
            assert(fat::step(full,support).status == fat::Status.Ok);
        }
        var original = Mesh {};
        assert(fat::surface(original,zero) && original.positions == support.positions && original.normals == support.normals);
        var output = Mesh {};
        assert(fat::surface(output,full));
        for row in 13 {
            assert(output.positions[row*17] == output.positions[row*17+16]);
            assert(output.normals[row*17] == output.normals[row*17+16]);
        }
        assert(full.current[6*17].depth > lean.current[6*17].depth+0.006);
        assert(full.current[0].lag == float3_0);
        assert(distance(output.positions[0],support.positions[0]+normalize(support.normals[0])*0.002) < 0.000001);
    }
}

fn main() {
    supports();
    stopped();
    compressed();
    turning();
    invalid();
    print("fat layer tests passed");
}
