// Independent checks of a full stride on either lead. Use FK to recover
// each sole so a correct contact report cannot conceal a skating leg.
import shot from "../src";
import binary;

fn sole(s: const rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, i: i64, edge: f32 = 0) -> float3 {
    let pose = s.joints[ids.legs[i].foot].world;
    let height = if i < 2 { shape.fore.sole } else { shape.hind.sole };
    pose.translation+rotate(pose.rotation,v(0,-height,edge))
}

fn profile(shape: quad::Shape, left: bool, roll: bool) -> gait::Run {
    var r = gait::gallop(shape,left);
    assert(r.toe == float2_0);
    if roll { r.toe = float2 { 0.05730,0.05168 }*shape.fore.height; }
    r
}

fn stride(shape: quad::Shape, kind: i64, left: bool, roll: bool = false) {
    var actor = rig::Skeleton {};
    let ids,error = quad::build(actor,shape);
    assert(error == "");
    let h = shape.fore.height;
    let r = profile(shape,left,roll);
    let lead: i64 = if left { 0 } else { 1 };
    let trailing = 1-lead;
    let first = if shape.hoof { trailing+2 } else { lead+2 };
    let second = 5-first;
    assert(r.phases[first] == 0 && r.phases[second] > 0);
    assert(r.phases[second] < r.phases[trailing] && r.phases[trailing] < r.phases[lead]);
    var stance: float3[4] = [float3_0;4];
    var slip: f32 = 0;
    var jump: f32 = 0;
    var old: float3[25] = [float3_0;25];
    var gather: i64 = 0;
    var extend: i64 = 0;
    var max_span: f32 = 0;
    var min_span: f32 = 100;
    var elbow: f32 = 0;
    var velocity: f32 = 0;
    var sweep: f32 = 0;
    for step in 241 {
        let phase: f32 = step/240.0;
        let time = phase*r.period;
        let a = gait::run(actor,ids,shape,time,r);
        if a.message != "" { abort(a.message); }
        assert(!a.limited && a.residual < 1e-5*h);
        assert(abs(a.travel-r.stride*phase) <= 1e-5*h && a.speed == r.stride/r.period);
        var count = 0;
        var front: f32 = -100;
        var back: f32 = 100;
        for f,i in a.feet {
            let edge = if i < 2 { r.toe.x } else { r.toe.y };
            assert(f.toe == edge);
            let toe = sole(actor,ids,shape,i,edge);
            assert(distance(v(toe.x,shape.origin.y,toe.z),f.ground) < 1e-5*h);
            let leg = ids.legs[i];
            assert(abs(dot(actor.joints[leg.foot].world.rotation,f.rotation)) > 0.99999);
            assert(distance(actor.joints[leg.foot].world.translation,f.target) < 1e-5*h);
            assert(toe.y >= shape.origin.y-1e-5*h);
            assert(f.phase >= 0 && f.phase < 1 && f.load >= 0 && f.load <= 1);
            assert(f.cushion >= 0 && f.cushion <= 1 && (shape.hoof || f.cushion == 0));
            if f.planted {
                assert(abs(toe.y-shape.origin.y) < 1e-5*h && f.fold == 0);
                if f.phase < 0.00417 { stance[i] = toe; }
                slip = max(slip,distance(toe,stance[i]));
                count++;
            } else {
                assert(f.load == 0 && f.fold >= 0 && f.fold <= 1);
            }
            if kind == 0 && i == trailing {
                // The first forepaw reaches behind the shoulder in the
                // gather. Limit elbow speed and reversal in radians per
                // 1/240 stride without shortening that backward reach.
                let joint = actor.joints[leg.bend].world.translation;
                let upper = joint-actor.joints[leg.root].world.translation;
                let lower = actor.joints[leg.ankle].world.translation-joint;
                let bend = trig::atan2(length(cross(upper,lower)),dot(upper,lower));
                let change = bend-elbow;
                if !f.planted && f.phase < (1+r.duty[i])*0.5 {
                    sweep = max(sweep,(shape.origin.z+a.travel-toe.z)/h);
                    assert(bend > 0.50);
                    if step > 1 { assert(abs(change) < 0.05 && abs(change-velocity) < 0.01); }
                }
                velocity = change;
                elbow = bend;
            }
            if i < 2 { front = max(front,toe.z); } else { back = min(back,toe.z); }
        }
        if kind == 1 {
            let root = actor.joints[ids.tail[0]].world.translation;
            let tip = actor.joints[ids.tail[3]].world.translation;
            // The cat lifts her tail above the rump for the entire stride.
            assert(tip.y-root.y > 0.47*h && abs(tip.z-root.z) < 0.63*h);
            for joint in ids.tail {
                let j = actor.joints[joint];
                let parent = actor.joints[j.parent].world.translation;
                assert(abs(distance(parent,j.world.translation)-length(j.bind.translation)) < 1e-5*h);
            }
        }
        for joint,i in actor.joints {
            let p = joint.world.translation;
            if step > 0 { jump = max(jump,distance(old[i],p)); }
            old[i] = p;
            if i >= 9 && (i-9)%4 != 0 {
                let parent = actor.joints[joint.parent].world.translation;
                assert(abs(distance(parent,p)-length(joint.bind.translation)) < 1e-5*h);
            }
        }
        if count == 0 {
            if phase < 0.7 { extend++; } else { gather++; }
        }
        max_span = max(max_span,(front-back)/h);
        min_span = min(min_span,(front-back)/h);
    }
    print("gallop ",kind," lead ",lead," flight samples ",extend," / ",gather,
          " sole span ",min_span," to ",max_span," slip ",slip/h," peak step ",jump/h);
    assert(slip < 1e-5*h && jump < 0.09*h);
    assert(max_span > 2.0 && min_span < 0.64);
    if kind == 0 {
        assert(extend >= 16 && extend <= 20 && min_span < 0 && sweep > 0.60);
        assert(gather >= 35 && gather <= 37);
    } else if shape.hoof { assert(extend == 0 && gather == 60 && min_span > 0); }
    else {
        // Milla has both an extended flight and a short gathered flight.
        assert(extend >= 23 && extend <= 26 && gather >= 13 && gather <= 15);
    }
}

fn edges(shape: quad::Shape) {
    var actor = rig::Skeleton {};
    let ids,error = quad::build(actor,shape);
    assert(error == "");
    let r = gait::gallop(shape);
    for onset,i in r.phases {
        for n in [0,19,32,46,57,149] {
            let t = (n+onset)*r.period;
            let end = (n+onset+r.duty[i])*r.period;
            let a = gait::run(actor,ids,shape,t,r);
            let strike = sole(actor,ids,shape,i);
            assert(a.message == "" && a.feet[i].planted && a.feet[i].phase == 0);
            let b = gait::run(actor,ids,shape,end,r);
            assert(b.message == "" && !b.feet[i].planted && b.feet[i].phase == r.duty[i]);
            assert(b.feet[i].load == 0 && b.feet[i].fold == 0);
            assert(a.feet[i].ground == b.feet[i].ground && a.feet[i].target == b.feet[i].target);
            // The requested anchor is exact even where world-space FK rounds.
            if n > 19 { continue; }
            assert(distance(strike,sole(actor,ids,shape,i)) < 2e-5*shape.fore.height);
            let next = gait::run(actor,ids,shape,t+r.period,r);
            assert(next.message == "" && next.feet[i].planted);
            assert(distance(strike+v(0,0,r.stride),sole(actor,ids,shape,i)) < 2e-5*shape.fore.height);
            let pre = gait::run(actor,ids,shape,t-0.0001+r.period,r);
            assert(pre.message == "" && !pre.feet[i].planted);
        }
    }
}
fn seek_and_hit(shape: quad::Shape) {
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let tag = rig::joint(s,ids.head,v(0.01,0.07,0.04));
    s.joints[tag].delta.rotation = spin(v(0,0,1),0.42);
    let helper = s.joints[tag].delta;
    let r = gait::gallop(shape);
    let t = 0.428*r.period+2*r.period;
    let a = gait::run(s,ids,shape,t,r);
    var first: rig::Joint[>..] = [];
    first.append(s.joints);
    for force in [-1,1] {
        let e = gait::Effort { impact:force,brace:0,strength:0.2,hit_time:t-0.09 };
        let hit = gait::absorb(s,ids,shape,a,t,e);
        assert(hit.message == "" && hit.activation > 0 && hit.residual < 1e-5*shape.fore.height);
        for f,i in a.feet {
            assert(distance(s.joints[ids.legs[i].foot].world.translation,f.target) < 1e-5*shape.fore.height);
        }
        let far = gait::run(s,ids,shape,3.8,gait::gallop(shape,true));
        assert(far.message == "" && s.joints[tag].delta == helper);
        let b = gait::run(s,ids,shape,t,r);
        assert(a == b && first == s.joints);
    }
    var bad = a;
    bad.feet[0].fold = 2;
    assert(gait::absorb(s,ids,shape,bad,t,gait::Effort {}).message != "");
    assert(first == s.joints);
    for value in [-0.1 as f32,1.1,binary::f32_of_bits(0x7fc00000)] {
        bad = a;
        bad.feet[1].cushion = value;
        assert(gait::absorb(s,ids,shape,bad,t,gait::Effort {}).message != "");
        assert(first == s.joints);
    }
}

fn horse_swing(left: bool, roll: bool = false) {
    let shape = quad::horse();
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let run = profile(shape,left,roll);
    let lead: i64 = if left { 0 } else { 1 };
    var previous: float2[2] = [float2_0;2];
    var velocity: float2[2] = [float2_0;2];
    // One 60 Hz stride and two more samples across the loop boundary.
    for k in 29 {
        let t = (1+(k as f32)/27)*run.period;
        for force in [0,-1,1] {
            let a = gait::run(s,ids,shape,t,run);
            assert(a.message == "" && !a.limited);
            let e = gait::Effort { impact:force,hit_time:t-0.1,strength:0.35,brace:0.2 };
            let hit = gait::absorb(s,ids,shape,a,t,e);
            assert(hit.message == "" && hit.residual < 1e-5*shape.fore.height);
            for f,i in a.feet {
                let leg = gait::swing_leg(shape,i,f);
                let b = ids.legs[i];
                let tip = s.joints[b.foot].world;
                let upper = s.joints[b.bend].world.translation-s.joints[b.root].world.translation;
                let lower = s.joints[b.ankle].world.translation-s.joints[b.bend].world.translation;
                let cannon = tip.translation-s.joints[b.ankle].world.translation;
                let bend = trig::atan2(length(cross(upper,lower)),dot(upper,lower));
                let ankle = trig::atan2(length(cross(lower,cannon)),dot(lower,cannon));
                assert(abs(ankle-leg.ratio*bend) < 1e-5 && ankle <= leg.max_ankle+1e-5);
                assert(distance(tip.translation,f.target) < 1e-5*leg.height);
                assert(abs(dot(tip.rotation,f.rotation)) > 0.99999);
                if force != 0 { continue; }
                if i < 2 {
                    // Bound changes in projected cannon and shoe angles
                    // in radians per key, including the turn after lift.
                    let toe = rotate(tip.rotation,v(0,0,1));
                    if k == 26 && i == lead {
                        // The folded shoe points back under the barrel.
                        assert(cannon.z < -0.96*leg.distal && toe.z < -0.30);
                    }
                    let angle = float2 { trig::atan2(cannon.z,-cannon.y),trig::atan2(-toe.y,toe.z) };
                    let step = angle-previous[i];
                    let change = step-velocity[i];
                    if k > 0 { assert(abs(step.x) < 0.42 && abs(step.y) < 0.53); }
                    if k > 1 { assert(abs(change.x) < 0.23 && abs(change.y) < 0.27); }
                    previous[i] = angle;
                    velocity[i] = step;
                }
                // Late support raises the heel only with breakover enabled.
                if (k == 14 && i == 1-lead) || (k == 0 && i == 3-lead) {
                    assert(f.planted && f.fold == 0 && f.cushion > 0.30);
                    assert(leg.ratio > (if i < 2 { 0.7 } else { 1.0 }));
                    if roll && i < 2 {
                        let toe = rotate(tip.rotation,v(0,0,1));
                        assert(toe.y < -0.2 && toe.y > -0.35);
                    } else { assert(abs(tip.rotation.w) > 0.99999); }
                }
                // The leading foreleg reaches forward before contact,
                // then each cannon folds nearly horizontal in recovery.
                if k == 11 && i == lead { assert(cannon.z > 0.7*leg.distal); }
                if (k == 18 && i == 1-lead) || (k == 24 && i == lead) {
                    assert(cannon.z < -0.9*leg.distal && ankle > bend);
                }
                if k == 0 && i == lead+2 { assert(cannon.z > 0.85*leg.distal); }
            }
        }
    }

    // The standing helper still yields a buildable ratio. A low ankle
    // stop on a custom leg also bounds the deeper swing adjustment.
    let f = gait::Foot { fold:1 };
    assert(gait::recovery(shape,0,f).fore.ratio == 1);
    assert(gait::swing_leg(shape,0,f).ratio == 2);
    var custom = shape;
    custom.fore.max_ankle = 0.18;
    let leg = gait::swing_leg(custom,0,f);
    assert(leg.ratio > 1 && leg.min_flex*leg.ratio <= leg.max_ankle);
    custom.hind.max_ankle = 0.151;
    let hock = gait::swing_leg(custom,2,gait::Foot { cushion:1 });
    assert(hock.ratio > 1 && hock.min_flex*hock.ratio <= hock.max_ankle);
}

// Inspect the late push and the exact boundary, which need not coincide
// with any stored animation key. Use a scaled, translated bind as well.
fn breakover(left: bool) {
    var shape = quad::horse(1.13);
    shape.origin = v(-0.5,0.3,-1.2);
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let h = shape.fore.height;
    let r = profile(shape,left,true);
    for value in [-0.1 as f32,binary::f32_of_bits(0x7fc00000),binary::f32_of_bits(0x7f800000)] {
        var bad = r;
        bad.toe.y = value;
        assert(gait::run(s,ids,shape,0,bad).message != "");
        var pose = gait::run(s,ids,shape,0,r);
        pose.feet[0].toe = value;
        assert(gait::absorb(s,ids,shape,pose,0).message != "");
    }
    for start,i in r.phases {
        let sole_height = if i < 2 { shape.fore.sole } else { shape.hind.sole };
        let edge = if i < 2 { r.toe.x } else { r.toe.y };
        let center = quad::neutral(shape,i)-v(0,sole_height,0);
        let patch = [center-v(0,0,edge),center+v(0,0,edge),center+v(0,edge,2*edge)];
        assert(abs(gait::toe_edge(shape,i,patch)-edge) < 1e-6*h);
        assert(gait::toe_edge(shape,i,patch[2..]) == 0);
        let t = (1+start)*r.period;
        let end = (1+start+r.duty[i])*r.period;
        let strike = gait::run(s,ids,shape,t,r);
        let anchor = strike.feet[i].ground;
        assert(strike.feet[i].planted && strike.feet[i].rotation == floatq_identity);
        var heel: f32 = 0;
        for k in 33 {
            let time = lerp(t,end,(k as f32)/32);
            let pose = gait::run(s,ids,shape,time,r);
            let f = pose.feet[i];
            assert(pose.message == "" && !pose.limited && f.planted == (k < 32));
            assert(f.ground == anchor && f.fold == 0 && f.toe == edge);
            assert(distance(anchor,sole(s,ids,shape,i,edge)) < 1e-5*h);
            let lift = sole(s,ids,shape,i,-0.02*h).y-shape.origin.y;
            assert(lift >= heel-1e-5*h);
            if k <= 21 { assert(abs(lift) < 1e-5*h); }
            heel = lift;
        }
        assert(heel > 0.018*h);
        let dt = r.period*0.0001;
        let a = gait::run(s,ids,shape,end-dt,r).feet[i];
        let b = gait::run(s,ids,shape,end,r).feet[i];
        let c = gait::run(s,ids,shape,end+dt,r).feet[i];
        assert(a.planted && !b.planted && !c.planted);
        // The pivot keeps moving while the toe leaves at zero speed.
        assert(distance(a.target,b.target) > 2e-5*h);
        assert(distance(b.target-a.target,c.target-b.target) < 1e-5*h);
        assert(distance(anchor,sole(s,ids,shape,i,edge)) < 1e-5*h);
        for force in [-1,1] {
            let time = end-0.01;
            let pose = gait::run(s,ids,shape,time,r);
            let effort = gait::Effort { impact:force,hit_time:time-0.1,strength:0.35,brace:0.2 };
            // The pose is still correct at the ankle. Dropping or
            // changing its recorded lever would move the reported toe.
            var stale = pose;
            stale.feet[i].toe = 0;
            assert(gait::absorb(s,ids,shape,stale,time,effort).message != "");
            stale.feet[i].toe = edge+0.01;
            assert(gait::absorb(s,ids,shape,stale,time,effort).message != "");
            let hit = gait::absorb(s,ids,shape,pose,time,effort);
            assert(hit.message == "" && hit.feet[i].toe == edge && hit.feet[i].ground == anchor);
            assert(distance(anchor,sole(s,ids,shape,i,edge)) < 1e-5*h);
        }
    }
}

fn invalid() {
    var s = rig::Skeleton {};
    let shape = quad::dog();
    let ids,error = quad::build(s,shape);
    assert(error == "");
    var first: rig::Joint[>..] = [];
    first.append(s.joints);
    let r = gait::gallop(shape);
    let nan = binary::f32_of_bits(0x7fc00000);
    let inf = binary::f32_of_bits(0x7f800000);
    for x in [-1 as f32,nan,inf,1e12] {
        assert(gait::run(s,ids,shape,x,r).message != "");
        var bad = r;
        bad.phases[0] = x;
        assert(gait::run(s,ids,shape,1,bad).message != "");
        bad = r;
        bad.duty[3] = x;
        assert(gait::run(s,ids,shape,1,bad).message != "");
        bad = r;
        bad.flex = x;
        assert(gait::run(s,ids,shape,1,bad).message != "");
    }
    for x in [-1 as f32,0,nan,inf] {
        var bad = r;
        bad.period = x;
        assert(gait::run(s,ids,shape,1,bad).message != "");
        bad = r;
        bad.stride = x;
        assert(gait::run(s,ids,shape,1,bad).message != "");
    }
    for x in [-1 as f32,nan,inf,0.05] {
        var bad = r;
        bad.toe.x = x;
        assert(gait::run(s,ids,shape,1,bad).message != "");
    }
    assert(gait::run(s,ids,quad::cat(),1,r).message != "");
    assert(first == s.joints);
    var long = r;
    long.stride *= 4;
    let limit = gait::run(s,ids,shape,0,long);
    assert(limit.message == "" && limit.limited && limit.residual > 0);
}

// A lower trunk bends every leg more. The feet keep their places.
fn crouch() {
    let shape = quad::dog();
    var high = rig::Skeleton {};
    let ids,err = quad::build(high,shape);
    assert(err == "");
    var low = rig::Skeleton {};
    low.joints.append(high.joints);
    var r = gait::gallop(shape);
    let t = (r.phases[0]+0.4*r.duty[0])*r.period;
    let a = gait::run(high,ids,shape,t,r);
    r.crouch = 0.02*shape.fore.height;
    let b = gait::run(low,ids,shape,t,r);
    assert(a.message == "" && b.message == "" && b.feet[0].planted);
    let drop = high.joints[ids.pelvis].world.translation.y-low.joints[ids.pelvis].world.translation.y;
    assert(abs(drop-r.crouch) < 1e-5);
    let foot = ids.legs[0].foot;
    assert(distance(high.joints[foot].world.translation,low.joints[foot].world.translation) < 1e-5);
    for bad in [-0.01 as f32,NAN,shape.fore.height] {
        r.crouch = bad;
        assert(gait::run(low,ids,shape,t,r).message == "invalid gallop crouch");
    }
}

// The wrist sinks behind the planted paw until the leg passes over it,
// as in the photos of Muybridge's plate 707.
fn sunk_wrist() {
    let shape = quad::dog();
    var actor = rig::Skeleton {};
    let ids,error = quad::build(actor,shape);
    assert(error == "");
    let run = gait::gallop(shape);
    for mode in 3 {
        let steady = if mode == 0 { gait::walk(shape) } else { gait::trot(shape) };
        for i in 2 {
            let duty = if mode == 2 { run.duty[i] } else { steady.duty };
            let start = if mode == 2 { run.phases[i] } else { steady.phases[i] };
            let period = if mode == 2 { run.period } else { steady.period };
            for part in [0.05 as f32,0.2,0.4] {
                let t = period*(1+start+part*duty);
                var posed = gait::Report {};
                if mode == 2 { posed = gait::run(actor,ids,shape,t,run); }
                else { posed = gait::pose(actor,ids,shape,t,steady); }
                assert(posed.message == "" && !posed.limited && posed.feet[i].planted);
                let limb = ids.legs[i];
                let bone = actor.joints[limb.foot].world.translation-actor.joints[limb.ankle].world.translation;
                let slope = trig::atan2(bone.z,-bone.y);
                if mode == 2 {
                    // In a gallop the wrist sinks almost to the ground.
                    // Keep the forearm angled down and only the paw flat.
                    let arm = actor.joints[limb.ankle].world.translation-actor.joints[limb.bend].world.translation;
                    assert(slope > 1.25 && slope < 1.45 && arm.y < -0.5*shape.fore.lower);
                } else { assert(slope > 0.66 && slope < 1); }
                assert(shape.fore.sole < 0.05*shape.fore.height);
            }
        }
    }
}

// The second paw still hangs as the first extends in the greyhound
// recording. Measure wrist to toe in side view, from vertical, on both
// leads. Image 138 is phase zero, one stride takes 79 images.
fn staggered_reach(left: bool) {
    let shape = quad::dog();
    var actor = rig::Skeleton {};
    let ids,error = quad::build(actor,shape);
    assert(error == "");
    let run = gait::gallop(shape,left);
    let lead: i64 = if left { 0 } else { 1 };
    for image in [153,161,168,173] {
        let t = run.period*(image-138)/79;
        let pose = gait::run(actor,ids,shape,t,run);
        assert(pose.message == "" && !pose.limited);
        for i in 2 {
            let leg = ids.legs[i];
            let wrist = actor.joints[leg.ankle].world.translation;
            let paw = actor.joints[leg.foot].world;
            let tip = paw.translation+rotate(paw.rotation,v(0,0,0.12*shape.fore.height));
            let slope = trig::atan2(tip.z-wrist.z,wrist.y-tip.y);
            assert(!pose.feet[i].planted && tip.y > 0);
            if image == 153 {
                // Both wrists come through together before they open.
                let other = actor.joints[ids.legs[1-i].ankle].world.translation;
                assert(abs(wrist.z-other.z) < 0.24*shape.fore.height);
                assert(slope > 0.25 && slope < 0.65);
            } else if i == lead && image == 161 { assert(slope > 0.3 && slope < 0.65); }
            else if i == lead && image == 168 { assert(slope > 0.8 && slope < 1.1); }
            else { assert(slope > 1.15 && slope < 1.5); }
            if image == 168 {
                // In side view the first wrist has opened. The other
                // elbow is down but its paw is still folded at the wrist.
                let arm = wrist-actor.joints[leg.bend].world.translation;
                let forearm = trig::atan2(arm.z,-arm.y);
                if i == lead {
                    assert(forearm > 1.38 && forearm < 1.60);
                    assert(forearm-slope > 0.39);
                } else {
                    assert(forearm > 1.15 && forearm < 1.27);
                    assert(slope-forearm > 0.15);
                }
            }
        }
    }
}

fn main() {
    sunk_wrist();
    crouch();
    for left in [false,true] {
        staggered_reach(left);
        horse_swing(left);
        horse_swing(left,true);
        stride(quad::horse(),2,left,true);
        breakover(left);
    }
    for shape,i in [quad::dog(),quad::cat(),quad::horse()] {
        for left in [false,true] { stride(shape,i,left); }
        edges(shape);
        seek_and_hit(shape);
    }
    var small = quad::dog(0.305);
    small.origin = v(-1.3,0.733,0.47);
    stride(small,0,false);
    invalid();
}
