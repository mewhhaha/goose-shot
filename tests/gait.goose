import shot from "../src";
import binary;

fn sole(s: const rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, i: i64) -> float3 {
    let foot = s.joints[ids.legs[i].foot].world;
    let height = if i < 2 { shape.fore.sole } else { shape.hind.sole };
    foot.translation+rotate(foot.rotation,v(0,-height,0))
}

// Derive the anchor from the stride, independently of FK and the report.
fn endpoints(shape: quad::Shape, m: gait::Motion) {
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let tolerance = 1e-5*shape.fore.height;
    for offset,i in m.phases {
        let start = m.period*offset;
        let foot = ids.legs[i].foot;
        let touch = gait::pose(s,ids,shape,start,m);
        let at = quad::neutral(shape,i)+v(0,0,(offset+0.5*m.duty)*m.stride);
        assert(touch.message == "" && touch.feet[i].planted && touch.feet[i].phase == 0);
        assert(distance(s.joints[foot].world.translation,at) < tolerance);
        let peak = gait::pose(s,ids,shape,m.period*(offset+0.5*m.duty),m);
        assert(peak.feet[i].planted && abs(peak.feet[i].load-1) < 1e-5);
        assert(distance(s.joints[foot].world.translation,at) < tolerance);
        let off = gait::pose(s,ids,shape,m.period*(offset+m.duty),m);
        assert(off.message == "" && !off.feet[i].planted && off.feet[i].phase == m.duty);
        assert(distance(s.joints[foot].world.translation,at) < tolerance);
        let high = gait::pose(s,ids,shape,m.period*(offset+0.5*(1+m.duty)),m);
        let tip = sole(s,ids,shape,i);
        assert(!high.feet[i].planted && abs(tip.y-shape.origin.y-m.lift) < tolerance);
        assert(abs(tip.z-at.z-0.5*m.stride) < tolerance);
        let next = gait::pose(s,ids,shape,start+m.period,m);
        assert(next.message == "" && next.feet[i].planted && next.feet[i].phase == 0);
        assert(distance(s.joints[foot].world.translation,at+v(0,0,m.stride)) < tolerance);
        // Absolute float32 timestamps have coarser spacing later in a clip.
        for n in [36,48] {
            let time = m.period*(n+offset);
            let end = m.period*(n+offset+m.duty);
            let before = gait::pose(s,ids,shape,time-0.0001,m);
            let late = gait::pose(s,ids,shape,time,m);
            let support = gait::pose(s,ids,shape,end-0.0001,m);
            let release = gait::pose(s,ids,shape,end,m);
            assert(before.message == "" && late.message == "" && support.message == "" && release.message == "");
            assert(!before.feet[i].planted && late.feet[i].planted && late.feet[i].phase == 0);
            assert(support.feet[i].planted && !release.feet[i].planted && release.feet[i].phase == m.duty);
        }
    }
}

// Reconstruct the actual contacts from foot pivots in world space.
// Check them against the inclined plane and the first planted sample.
fn measure(shape: quad::Shape, a: gait::Motion, b: gait::Motion) {
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let h = shape.fore.height;
    let normal = normalize(v(-a.slope.x,1,-a.slope.y));
    var last = gait::Report {};
    var anchors: float3[4] = [float3_0;4];
    var strikes: i32[4] = [0;4];
    var supports: i32[5] = [0;5];
    var slip: f32 = 0;
    var worst: f32 = 0;
    var shift: f32 = 0;
    var rise: f32 = 0;
    var old: float3[25] = [float3_0;25];
    var jump: f32 = 0;
    for k in 481 {
        let t: f32 = k/120.0;
        let r = gait::transition(s,ids,shape,t,a,b,1.3,1.25);
        if r.message != "" { abort(r.message); }
        if r.limited { print("limited ",h," at ",t," residual ",r.residual); }
        assert(!r.limited && r.residual < 1e-5*h);
        worst = max(worst,r.residual);
        assert(r.blend >= last.blend && r.blend <= 1 && r.travel >= last.travel);
        if t <= 1.3 { assert(r.blend == 0); }
        if t >= 2.55 && a != b { assert(r.blend == 1); }
        var count: i32 = 0;
        for f,i in r.feet {
            let toe = sole(s,ids,shape,i);
            let world = s.joints[ids.legs[i].foot].world;
            assert(distance(world.translation,f.target) < 1e-5*h && !f.limited);
            assert(abs(dot(world.rotation,f.rotation)) > 0.99999);
            assert(abs(dot(normal,f.ground-shape.origin)) < 1e-5*h);
            let gap = dot(normal,toe-shape.origin);
            assert(gap >= -1e-5*h);
            assert(f.phase >= 0 && f.phase < 1 && f.load >= 0 && f.load <= 1);
            if f.planted {
                count += 1;
                if !last.feet[i].planted { anchors[i] = toe; strikes[i] += 1; }
                slip = max(slip,distance(anchors[i],toe));
                assert(distance(f.ground,toe) < 1e-5*h);
                assert(distance(rotate(world.rotation,v(0,1,0)),normal) < 1e-5);
            } else {
                assert(f.load == 0);
                rise = max(rise,gap);
            }
        }
        supports[count] += 1;
        if a == b && a == gait::trot(shape) {
            assert(r.feet[0].planted == r.feet[3].planted && r.feet[1].planted == r.feet[2].planted);
        }
        if a.slope == float2_0 {
            let hips = s.joints[ids.pelvis].world.translation.x-shape.origin.x;
            let load = r.feet[2].load-r.feet[3].load;
            if abs(load) > 0.85 { assert(hips*load > 0); }
            shift = max(shift,abs(hips));
        }
        for j,i in s.joints {
            if k > 0 { jump = max(jump,distance(old[i],j.world.translation)); }
            old[i] = j.world.translation;
        }
        last = r;
    }
    for count in strikes { assert(count >= 3); }
    assert(rise >= 0.98*max(a.lift,b.lift) && slip < 1e-5*h && jump < 0.13*h);
    if a.slope == float2_0 { assert(shift > h*0.012); }
    if a == b && a.duty > 0.5 { assert(supports[0] == 0 && supports[1] == 0 && supports[3] > 0); }
    if a == b && a.duty < 0.5 { assert(supports[0] > 0 && supports[2] > 0 && supports[0]+supports[2] == 481); }
    let travel = 1.925*a.stride/a.period+2.075*b.stride/b.period;
    assert(abs(last.travel-travel) < h*1e-5);
    print("height ",h,", maximum foot error ",worst," m, planted slip ",slip," m, peak joint travel per tick/height ",jump/h);
}

fn seeks(shape: quad::Shape) {
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let tag = rig::joint(s,ids.head,v(0.03,0.07,0.02));
    s.joints[tag].delta.rotation = spin(v(0,0,1),0.3);
    let helper = s.joints[tag].delta;
    let a = gait::walk(shape);
    let b = gait::trot(shape);
    let slow = gait::transition(s,ids,shape,0.2,a,b,0,1e15);
    let walk = gait::pose(s,ids,shape,0.2,a);
    assert(slow.message == "" && !slow.limited);
    for foot,i in slow.feet { assert(distance(foot.target,walk.feet[i].target) < 1e-5); }
    let take = gait::transition(s,ids,shape,1.81,a,b,1.3,1.25);
    assert(take.message == "" && take.blend > 0 && take.blend < 1);
    var reference: rig::Joint[>..] = [];
    reference.append(s.joints);
    for t in [3.4 as f32,0,2.1,0.6,4,0.7] {
        let seek = gait::transition(s,ids,shape,t,a,b,1.3,1.25);
        assert(seek.message == "" && s.joints[tag].delta == helper);
        assert(distance(s.joints[tag].world.translation,s.joints[ids.head].world.translation) < 0.1);
        let back = gait::transition(s,ids,shape,1.81,a,b,1.3,1.25);
        assert(reference == s.joints && back == take);
    }
    // A speed change should leave no kink at either end. Compare
    // displacements 0.5 ms apart for every joint, including the helper.
    for t in [1.3 as f32,2.55] {
        var before: float3[26] = [float3_0;26];
        var after = before;
        for dt in [-0.0005 as f32,0.0005] {
            let frame = gait::transition(s,ids,shape,t+dt,a,b,1.3,1.25);
            assert(frame.message == "");
            for j,i in s.joints {
                if dt < 0 { before[i] = j.world.translation; } else { after[i] = j.world.translation; }
            }
        }
        let edge = gait::transition(s,ids,shape,t,a,b,1.3,1.25);
        let expected = if t < 2 { a.stride/a.period } else { b.stride/b.period };
        assert(edge.message == "" && abs(edge.speed-expected) < 1e-5);
        for j,i in s.joints {
            let x = j.world.translation;
            assert(distance(x-before[i],after[i]-x) < shape.fore.height*0.0005);
        }
    }
    let initial = gait::pose(s,ids,shape,0,a);
    assert(initial.message == "");
    for joint in [ids.spine,ids.chest,ids.neck,ids.head,ids.tail[0],ids.tail[3]] {
        assert(distance(rotate(s.joints[joint].delta.rotation,v(0,0,1)),
                        rotate(reference[joint].delta.rotation,v(0,0,1))) > 1e-5);
    }
    assert(s.joints[ids.legs[0].root].delta.translation != reference[ids.legs[0].root].delta.translation);
}

fn custom() {
    var s = rig::Skeleton {};
    var shape = quad::dog(0.48);
    shape.origin = v(-1.5,0.2,0.72);
    shape.length *= 1.15;
    let ids,error = quad::build(s,shape);
    assert(error == "");
    var m = gait::walk(shape);
    m.phases = [0.09,0.59,0.34,0.84];
    m.period = 0.84;
    m.duty = 0.68;
    m.lift = 0.056;
    endpoints(shape,m);
    measure(shape,m,m);
    // Excessive stride is a valid request with a measurable shortfall.
    m.stride = 4*shape.fore.height;
    let out = gait::pose(s,ids,shape,m.period*m.phases[0],m);
    assert(out.message == "" && out.limited && out.residual > 0.1);
    let foot = s.joints[ids.legs[0].foot].world.translation;
    assert(out.feet[0].limited && out.feet[0].residual == distance(foot,out.feet[0].target));
}

fn invalid() {
    let shape = quad::dog();
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let a = gait::walk(shape);
    let b = gait::trot(shape);
    let ok = gait::pose(s,ids,shape,1,a);
    assert(ok.message == "");
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    let nan = binary::f32_of_bits(0x7fc00000);
    let inf = binary::f32_of_bits(0x7f800000);
    for bad in [-1 as f32,0,nan,inf] {
        var x = a;
        x.period = bad;
        assert(gait::pose(s,ids,shape,1,x).message != "");
        x = a;
        x.lift = bad;
        assert(gait::pose(s,ids,shape,1,x).message != "");
        x = a;
        x.stride = bad;
        assert(gait::pose(s,ids,shape,1,x).message != "");
        x = a;
        x.duty = bad;
        assert(gait::pose(s,ids,shape,1,x).message != "");
        assert(gait::transition(s,ids,shape,1,a,b,0,bad).message != "");
    }
    for bad in [-1 as f32,1,nan,inf] {
        var x = a;
        x.phases[3] = bad;
        assert(gait::pose(s,ids,shape,1,x).message != "");
    }
    var x = a;
    x.duty = 1;
    assert(gait::pose(s,ids,shape,1,x).message != "");
    x = a;
    x.slope = float2 { nan,0 };
    assert(gait::pose(s,ids,shape,1,x).message != "");
    x.slope = float2 { 0,0.2 };
    assert(gait::transition(s,ids,shape,1,a,x,0,2).message != "");
    assert(gait::transition(s,ids,shape,1,a,b,0,0.001).message != "");
    for bad in [-0.1 as f32,nan,inf,1e9] {
        assert(gait::pose(s,ids,shape,bad,a).message != "");
        assert(gait::transition(s,ids,shape,1,a,b,bad,1e-10).message != "");
    }
    var wrong = ids;
    wrong.legs[0].foot = -1;
    assert(gait::pose(s,wrong,shape,1,a).message != "");
    assert(gait::pose(s,ids,quad::horse(),1,a).message != "");
    assert(s.joints == before);
}

fn main() {
    invalid();
    custom();
    for shape in [quad::cat(),quad::dog(),quad::horse()] {
        var a = gait::walk(shape);
        var b = gait::trot(shape);
        assert(a.phases[2] < a.phases[0] && a.phases[0] < a.phases[3] && a.phases[3] < a.phases[1]);
        assert(b.phases[0] == b.phases[3] && b.phases[1] == b.phases[2]);
        assert(a.duty > 0.5 && b.duty < 0.5 && a.period > b.period && a.stride < b.stride);
        seeks(shape);
        endpoints(shape,a);
        endpoints(shape,b);
        measure(shape,a,a);
        measure(shape,b,b);
        measure(shape,a,b);
        a.slope = float2 { 0.16,0.22 };
        b.slope = a.slope;
        measure(shape,a,b);
        a.slope = float2 { -0.19,-0.13 };
        b.slope = a.slope;
        measure(shape,b,a);
    }
    print("quadruped gait checks passed");
}
