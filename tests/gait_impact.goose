import shot from "../src";
import binary;

struct Peaks {
    angle: f32 = 0,
    dip: f32 = 0,
    gain: f32 = 1,
    slip: f32 = 0,
    residual: f32 = 0,
}

fn take(shape: quad::Shape, effort: gait::Effort, slope: float2 = float2_0, mode: i32 = 0) -> Peaks {
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    var a = gait::walk(shape);
    var b = gait::trot(shape);
    a.slope = slope;
    b.slope = slope;
    let h = shape.fore.height;
    let sign: f32 = if effort.impact > 0 { 1 } else { -1 };
    let normal = normalize(v(-slope.x,1,-slope.y));
    var totals = Peaks {};
    var anchors: float3[4] = [float3_0;4];
    var planted: bool[4] = [false;4];
    var contacts: i32 = 0;
    for k in 241 {
        let t: f32 = k/60.0;
        let gait_pose = if mode == 1 { gait::pose(s,ids,shape,t,a) }
                        else if mode == 2 { gait::pose(s,ids,shape,t,b) }
                        else { gait::transition(s,ids,shape,t,a,b,1.3,1.25) };
        assert(gait_pose.message == "" && !gait_pose.limited);
        let spine = s.joints[ids.spine].delta.rotation;
        let chest = s.joints[ids.chest].world.translation;
        let blade = s.joints[ids.legs[0].root].world.translation;
        let r = gait::absorb(s,ids,shape,gait_pose,t,effort);
        if r.message != "" { abort(r.message); }
        assert(r.angle >= -0.15 && r.angle <= 0.22 && r.angle == r.motor.angle*r.gain);
        assert(r.gain >= 0 && r.gain <= 1 && (r.gain == 1 || r.limited));
        assert(r.activation >= 0 && r.activation <= 1 && r.saturated == r.motor.saturated);
        assert(abs(r.activation-abs(r.motor.torque)/r.capacity) < 1e-5);
        assert(abs(r.moment-r.impulse*shape.length*0.5) <= 1e-5*abs(r.moment));
        assert(r.residual < 1e-5*h);
        if t < effort.hit_time { assert(r.activation == 0 && r.angle == 0); }
        if t == effort.hit_time {
            assert(r.saturated && r.activation == 1 && r.angle == 0);
            assert(abs(r.motor.velocity-r.moment/r.motor.inertia) < 1e-5);
            assert(r.motor.torque*sign < 0 && r.motor.velocity*sign > 0);
        }
        let expected = mul(spine,spin(v(1,0,0),r.angle));
        assert(length(expected-s.joints[ids.spine].delta.rotation) < 1e-5);
        let dip = dot(chest-s.joints[ids.chest].world.translation,normal)*sign;
        let drop = dot(blade-s.joints[ids.legs[0].root].world.translation,normal)*sign;
        if r.angle*sign > 0.01 { assert(dip > 0 && drop > 0); }
        totals.angle = max(totals.angle,r.angle*sign);
        totals.dip = max(totals.dip,dip/h);
        totals.gain = min(totals.gain,r.gain);
        totals.residual = max(totals.residual,r.residual);
        for f,i in r.feet {
            let leg = if i < 2 { shape.fore } else { shape.hind };
            let foot = s.joints[ids.legs[i].foot].world;
            let toe = foot.translation+rotate(foot.rotation,v(0,-leg.sole,0));
            assert(f.target == gait_pose.feet[i].target && f.rotation == gait_pose.feet[i].rotation);
            assert(distance(foot.translation,f.target) == f.residual && f.residual <= r.residual);
            assert(abs(dot(foot.rotation,f.rotation)) > 0.99999);
            if f.planted {
                if !planted[i] { anchors[i] = toe; }
                if t >= effort.hit_time && t < effort.hit_time+0.2 { contacts += 1; }
                totals.slip = max(totals.slip,distance(anchors[i],toe));
                assert(distance(toe,f.ground) < 1e-5*h && abs(dot(normal,toe-shape.origin)) < 1e-5*h);
            }
            planted[i] = f.planted;
        }
        if k == 240 { assert(abs(r.angle) < 0.001); }
    }
    assert(contacts > 4 && totals.slip < 1e-5*h);
    print("height ",h,", strength ",effort.strength,", impact ",effort.impact,
          ", peak ",totals.angle," rad, minimum gain ",totals.gain,", slip ",totals.slip," m");
    totals
}

fn control() {
    var s = rig::Skeleton {};
    let shape = quad::dog();
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let mode = gait::walk(shape);
    let e = gait::Effort { impact:0.73,hit_time:1.452,mass:23 };
    for t in [1.4519 as f32,1.452,1.72] {
        let pose = gait::pose(s,ids,shape,t,mode);
        var before: rig::Joint[>..] = [];
        before.append(s.joints);
        let idle = gait::absorb(s,ids,shape,pose,t);
        assert(idle.message == "" && idle.activation == 0 && idle.angle == 0 && s.joints == before);
        let active = gait::absorb(s,ids,shape,pose,t,e);
        assert(active.message == "" && active.mass == 23);
        if t <= e.hit_time { assert(s.joints == before && active.angle == 0); }
        if t == e.hit_time { assert(active.motor.velocity > 0); }
        if t > e.hit_time { assert(s.joints != before); }
    }
    let pose = gait::pose(s,ids,shape,1.61,mode);
    let first = gait::absorb(s,ids,shape,pose,1.61,e);
    var target: rig::Joint[>..] = [];
    target.append(s.joints);
    for t in [3 as f32,0.2,1.452,1.48,2.1,1.44] {
        let seek = gait::pose(s,ids,shape,t,mode);
        assert(gait::absorb(s,ids,shape,seek,t,e).message == "");
        let repeat = gait::pose(s,ids,shape,1.61,mode);
        let next = gait::absorb(s,ids,shape,repeat,1.61,e);
        assert(first == next && target == s.joints);
    }
    var heavy = e;
    heavy.mass = 46;
    let again = gait::pose(s,ids,shape,1.61,mode);
    let loaded = gait::absorb(s,ids,shape,again,1.61,heavy);
    assert(loaded.impulse == 2*first.impulse && loaded.capacity == 2*first.capacity);
    assert(loaded.motor.inertia == 2*first.motor.inertia && loaded.angle == first.angle);
}

fn stops(shape: quad::Shape) {
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let walk = gait::walk(shape);
    let e = gait::Effort { impact:1,hit_time:0,strength:0.2,brace:0 };
    // A hard stop can fall between film frames. Check motor ticks directly.
    var stopped = false;
    for frame in 91 {
        let t: f32 = frame/240.0;
        let pose = gait::pose(s,ids,shape,t,walk);
        let hit = gait::absorb(s,ids,shape,pose,t,e);
        assert(hit.message == "");
        if hit.motor.stopped {
            stopped = true;
            assert(hit.limited && hit.motor.angle == 0.22);
        }
    }
    assert(stopped);
    let pose = gait::pose(s,ids,shape,1.58,walk);
    let loose = gait::absorb(s,ids,shape,pose,1.58,gait::Effort { impact:0.8,brace:0 });
    let again = gait::pose(s,ids,shape,1.58,walk);
    let firm = gait::absorb(s,ids,shape,again,1.58,gait::Effort { impact:0.8,brace:1 });
    assert(loose.message == "" && firm.message == "" && loose.impulse == firm.impulse);
    assert(firm.capacity > loose.capacity && firm.angle < loose.angle);
}

fn late_hit() {
    // At 15 seconds the dog is 10 m down the path. World coordinates
    // are coarser there, but a small downward hit still has full reach.
    let shape = quad::dog();
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let walk = gait::walk(shape);
    for start in [15 as f32,30] {
        let e = gait::Effort { hit_time:start,impact:0.6 };
        for frame in 31 {
            let t: f32 = e.hit_time+frame/60.0;
            let pose = gait::pose(s,ids,shape,t,walk);
            let hit = gait::absorb(s,ids,shape,pose,t,e);
            assert(hit.message == "" && !hit.limited && hit.gain == 1 && hit.angle == hit.motor.angle);
            assert(hit.residual < 1e-5*shape.fore.height);
        }
    }
}

fn profile_limits() {
    var leg = quad::cat().fore;
    leg.min_ankle = -1.23;
    assert(gait::fit_coupling(leg,-0.5) == -0.5);
    leg.min_ankle = 0;
    assert(gait::fit_coupling(leg,-0.5) == 0);
    leg.min_ankle = -1e-12;
    let tiny = gait::fit_coupling(leg,-1);
    assert(tiny <= 0 && quad::valid_coupling(leg,tiny));
    leg.min_ankle = -0.003;
    let slight = gait::fit_coupling(leg,-1);
    assert(quad::valid_coupling(leg,slight) && abs(slight-leg.min_ankle/leg.min_flex) < 1e-6);
    leg.min_ankle = -2;
    leg.min_flex = 1.65;
    let outer = gait::fit_coupling(leg,-1);
    assert(quad::valid_coupling(leg,outer) && abs(outer-(1-PI/leg.min_flex)) < 1e-6);
    leg.min_ankle = 0.1;
    leg.max_ankle = 0.6;
    assert(quad::valid_leg(leg));
    let low = gait::fit_coupling(leg,-1);
    let high = gait::fit_coupling(leg,2);
    assert(quad::valid_coupling(leg,low) && abs(low-leg.min_ankle/leg.max_flex) < 1e-6);
    assert(quad::valid_coupling(leg,high) && abs(high-leg.max_ankle/leg.min_flex) < 1e-6);

    // A custom wrist can stay extended even at its straightest stop.
    // Neither fitting nor recovery may assume zero is in its range.
    var extended = quad::dog().fore;
    extended.max_ankle = -0.1;
    assert(quad::valid_leg(extended));
    let straight = gait::fit_coupling(extended,-0.01);
    assert(quad::valid_coupling(extended,straight));
    assert(abs(straight-extended.max_ankle/extended.max_flex) < 1e-6);
    let recovered = gait::folded(extended,1,1);
    assert(quad::valid_leg(recovered) && abs(recovered.ratio-straight) < 1e-6);
}

fn coupling() {
    var shape = quad::cat();
    shape.fore.min_ankle = -1.23;
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    // Seat a loaded wrist in extension without relying on one film's
    // phase schedule or the built-in gallop's profile.
    let walk = gait::walk(shape);
    let t = walk.period*(walk.phases[0]+0.2*walk.duty);
    var pose = gait::pose(s,ids,shape,t,walk);
    assert(pose.message == "" && !pose.limited);
    pose.feet[0].coupling = -0.5;
    let f = pose.feet[0];
    let extension = quad::plant_coupled(s,ids,shape,0,f.target,f.rotation,f.coupling);
    assert(f.planted && extension.message == "" && !extension.limited);
    pose.feet[0].residual = extension.residual;
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    let hit = gait::Effort { impact:0.6,hit_time:t-0.05 };
    let nan = binary::f32_of_bits(0x7fc00000);
    let inf = binary::f32_of_bits(0x7f800000);
    // A forged ratio can be legal for this leg yet stale for this pose.
    // Reject it before an idle return and before a loaded replant.
    for effort in [gait::Effort {},hit] {
        for ratio in [nan,inf,-inf,-3.01,-1.1,2.1,0,0.2,gait::AUTO_COUPLING] {
            var stale = pose;
            stale.feet[0].coupling = ratio;
            assert(gait::absorb(s,ids,shape,stale,t,effort).message != "" && s.joints == before);
        }
        var last = pose;
        last.feet[3].coupling = -0.01;
        assert(gait::absorb(s,ids,shape,last,t,effort).message != "" && s.joints == before);
    }
    // A different bend can reach the same world pose at the paw.
    let other = quad::plant_coupled(s,ids,shape,0,f.target,f.rotation,0.3);
    assert(other.message == "" && !other.limited && s.joints != before);
    var changed: rig::Joint[>..] = [];
    changed.append(s.joints);
    assert(gait::absorb(s,ids,shape,pose,t,hit).message != "" && s.joints == changed);

    s.joints.clear();
    s.joints.append(before);
    let limb = ids.legs[0];
    for id in [limb.bend,limb.ankle] { s.joints[id].delta.rotation = -s.joints[id].delta.rotation; }
    rig::evaluate(s);
    assert(gait::absorb(s,ids,shape,pose,t).message == "");
    let result = gait::absorb(s,ids,shape,pose,t,hit);
    assert(result.message == "" && result.angle > 0 && result.feet[0].coupling == f.coupling);
    let knee = s.joints[limb.bend];
    let heel = s.joints[limb.ankle];
    let q = rig::combine(knee.bind,knee.delta).rotation;
    let r = rig::combine(heel.bind,heel.delta).rotation;
    let flex = -2*trig::atan2(q.x,q.w);
    let ankle = 2*trig::atan2(r.x,r.w);
    assert(flex > 0 && ankle < 0 && abs(ankle-flex*f.coupling) < 1e-5);
    assert(distance(s.joints[limb.foot].world.translation,f.target) < 1e-5*shape.fore.height);
}

// A fixed toe target alone lets a downward blow force the wrist
// through the ground. Check both landings on either lead.
fn wrist_clearance() {
    let shape = quad::dog();
    var actor = rig::Skeleton {};
    let ids,error = quad::build(actor,shape);
    assert(error == "");
    for left in [false,true] {
        let run = gait::gallop(shape,left);
        for i in 2 {
            for part in [0.25 as f32,0.34,0.47] {
                let t = run.period*(1+run.phases[i]+part*run.duty[i]);
                let pose = gait::run(actor,ids,shape,t,run);
                assert(pose.message == "" && pose.feet[i].planted);
                let wrist = ids.legs[i].ankle;
                let rest = actor.joints[wrist].world.translation.y-pose.feet[i].target.y;
                let effort = gait::Effort { impact:1,hit_time:t-0.09,strength:0.35,brace:0.2 };
                let hit = gait::absorb(actor,ids,shape,pose,t,effort);
                assert(hit.message == "" && hit.angle >= 0 && hit.limited);
                if part == 0.25 { assert(hit.angle > 0); }
                let height = actor.joints[wrist].world.translation.y-hit.feet[i].target.y;
                assert(height >= min(rest,0.16*shape.fore.distal)-1e-6);
            }
        }
    }
}

fn invalid() {
    var s = rig::Skeleton {};
    let shape = quad::dog();
    let ids,error = quad::build(s,shape);
    assert(error == "");
    var pose = gait::pose(s,ids,shape,1.6,gait::walk(shape));
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    let nan = binary::f32_of_bits(0x7fc00000);
    let inf = binary::f32_of_bits(0x7f800000);
    for bad in [gait::Effort { strength:0.19 },gait::Effort { strength:2.1 },gait::Effort { brace:nan },
                gait::Effort { impact:-1.1 },gait::Effort { impact:inf },gait::Effort { hit_time:-1 },
                gait::Effort { mass:-1 },gait::Effort { mass:inf },gait::Effort { mass:1e-44 }] {
        assert(gait::absorb(s,ids,shape,pose,1.6,bad).message != "" && before == s.joints);
    }
    let e = gait::Effort { impact:0.8 };
    assert(gait::absorb(s,ids,shape,pose,nan,e).message != "" && before == s.joints);
    assert(gait::absorb(s,ids,quad::horse(),pose,1.6,e).message != "" && before == s.joints);
    var stale = pose;
    stale.feet[0].fold = 1;
    assert(gait::absorb(s,ids,shape,stale,1.6).message != "" && before == s.joints);
    stale = pose;
    stale.feet[3].target.x += 0.01;
    assert(gait::absorb(s,ids,shape,stale,1.6,e).message != "" && before == s.joints);
    // The final chain rejects an altered rigid link. Earlier replants
    // and trunk deflection must stay private even on this late failure.
    let foot = ids.legs[3].foot;
    s.joints[foot].delta.translation.x = 0.01;
    rig::evaluate(s);
    pose.feet[3].target = s.joints[foot].world.translation;
    before.clear();
    before.append(s.joints);
    assert(gait::absorb(s,ids,shape,pose,1.6,e).message != "" && before == s.joints);
}

fn main() {
    wrist_clearance();
    profile_limits();
    coupling();
    control();
    late_hit();
    invalid();
    var reduced = false;
    for shape in [quad::cat(),quad::dog(),quad::horse()] {
        stops(shape);
        let weak = take(shape,gait::Effort { strength:0.4,impact:0.8 });
        let strong = take(shape,gait::Effort { strength:1.8,impact:0.8 });
        assert(weak.angle > 2*strong.angle && weak.dip > 2*strong.dip);
        let up = take(shape,gait::Effort { strength:0.4,impact:-0.8 },float2 { 0.11,-0.18 },2);
        reduced = reduced || up.gain < 1;
        let stop = take(shape,gait::Effort { strength:0.2,brace:0,impact:1 },float2 { -0.13,0.16 },1);
        assert(stop.angle >= 0.21);
    }
    assert(reduced);
    print("quadruped impact and reseating checks passed");
}
