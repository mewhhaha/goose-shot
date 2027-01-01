import shot from "../src";
import binary;

fn same(a: float3, b: float3, scale: f32) { assert(distance(a,b) < 0.00001*scale); }

fn lengths(s: const rig::Skeleton&, limb: quad::Limb, leg: quad::Leg) {
    for id,i in [limb.bend,limb.ankle,limb.foot] {
        let j = s.joints[id];
        let length = distance(j.world.translation,s.joints[j.parent].world.translation);
        assert(abs(length-[leg.upper,leg.lower,leg.distal][i]) < 0.00001*leg.height);
    }
}

fn stance(shape: quad::Shape) {
    var s = rig::Skeleton {};
    let ids,err = quad::build(s,shape);
    if err != "" { abort(err); }
    let names = quad::labels(shape);
    assert(s.joints.len == 25 && ids == (quad::Ids {}));
    for name,i in names {
        assert(name.len > 0);
        for prev in names[..i] { assert(name != prev); }
    }
    let height = shape.fore.height;
    same(s.joints[ids.head].world.translation,
         shape.origin+v(0,height,shape.length*0.5)+shape.neck+shape.head,height);
    var tail = s.joints[ids.pelvis].world.translation;
    for id,i in ids.tail {
        tail += shape.tail[i];
        same(s.joints[id].world.translation,tail,height);
    }
    for limb,i in ids.legs {
        let leg = if i < 2 { shape.fore } else { shape.hind };
        assert(names[limb.foot] == ["ForeL","ForeR","HindL","HindR"][i]);
        lengths(s,limb,leg);
        let foot = s.joints[limb.foot].world;
        same(foot.translation,quad::neutral(shape,i),height);
        assert(abs(foot.rotation.w) > 0.99999);
        let a = s.joints[limb.root].world.translation;
        let b = s.joints[limb.bend].world.translation;
        let c = s.joints[limb.ankle].world.translation;
        let sign: f32 = if i < 2 { 1 } else { -1 };
        assert(sign*(b.z-a.z) < 0 && sign*cross(b-a,c-b).x < 0);
        if leg.ratio != 0 { assert(leg.ratio*sign*cross(c-b,foot.translation-c).x > 0); }
        if i%2 == 1 {
            let other = ids.legs[i-1];
            for j in 4 {
                let left = s.joints[other.root+j].world.translation-shape.origin;
                // With +Z forward the anatomical left of a glTF model is +X.
                assert(left.x > 0 && abs(left.x-leg.width) < 1e-5*height);
                same(s.joints[limb.root+j].world.translation-shape.origin,v(-left.x,left.y,left.z),height);
            }
        }
    }

    // The local contact point under the pivot stays planted on a tilted
    // surface while the body turns and a shoulder slides along the trunk.
    let slope = mul(spin(v(1,0,0),0.13),spin(v(0,0,1),-0.09));
    let strap = rig::joint(s,ids.legs[0].foot,v(0,0,0.07)*height);
    var saved: rig::Joint[>..] = [];
    for step in [2,-6,5,-4,4,0,6,-1,2] {
        let t: f32 = step/6.0;
        s.joints[ids.pelvis].delta.translation = v(0.01*t,-0.01,0.15*t)*height;
        s.joints[ids.pelvis].delta.rotation = spin(v(0,1,0),0.08*t);
        s.joints[ids.spine].delta.rotation = spin(v(0,0,1),0.04*t);
        s.joints[ids.legs[0].root].delta.translation = v(0,0,0.02*t*height);
        for limb,i in ids.legs {
            let leg = if i < 2 { shape.fore } else { shape.hind };
            let floor = quad::neutral(shape,i)-v(0,leg.sole,0);
            let goal = floor+rotate(slope,v(0,leg.sole,0));
            let hit = quad::plant(s,ids,shape,i,goal,slope);
            assert(hit.message == "" && !hit.limited && hit.residual < 1e-5*leg.height);
            assert(hit.flex >= leg.min_flex && hit.flex <= leg.max_flex);
            assert(hit.ankle >= leg.min_ankle && hit.ankle <= leg.max_ankle);
            assert(abs(hit.ankle-leg.ratio*hit.flex) < 1e-6);
        }
        for limb,i in ids.legs {
            let leg = if i < 2 { shape.fore } else { shape.hind };
            let foot = s.joints[limb.foot].world;
            lengths(s,limb,leg);
            assert(abs(dot(foot.rotation,slope)) > 0.99999);
            same(foot.translation-rotate(foot.rotation,v(0,leg.sole,0)),
                 quad::neutral(shape,i)-v(0,leg.sole,0),height);
        }
        same(s.joints[strap].world.translation,s.joints[ids.legs[0].foot].world.translation+
             rotate(slope,v(0,0,0.07)*height),height);
        if saved.len == 0 { saved.append(s.joints); }
        else if step == 2 { assert(saved == s.joints); }
    }
    rig::reset(s);
    for limb,i in ids.legs {
        same(s.joints[limb.foot].world.translation,quad::neutral(shape,i),height);
        for k in -8..9 {
            let target = quad::neutral(shape,i)+v(0.02,0.06,0.04*k)*height;
            let result = quad::plant(s,ids,shape,i,target);
            assert(result.message == "" && !result.limited && result.residual < 1e-5*height);
            assert(abs(s.joints[limb.foot].world.rotation.w) > 0.99999);
        }
    }
}

fn limits() {
    var shape = quad::dog();
    shape.fore.ratio = 0.26;
    var s = rig::Skeleton {};
    let ids,err = quad::build(s,shape);
    assert(err == "");
    shape.fore.min_ankle = 0.1;
    shape.hind.max_ankle = 1.4;
    let q = spin(v(0,1,0),0.4);
    for limb,i in ids.legs {
        let leg = if i < 2 { shape.fore } else { shape.hind };
        let p = s.joints[limb.root].world.translation;
        let low = max(leg.min_flex,leg.min_ankle/leg.ratio);
        let high = min(leg.max_flex,leg.max_ankle/leg.ratio);
        for d in [v(0,-5,0),v(-5,0,0),v(5,0,0),v(0,0,5),float3_0] {
            let r = quad::plant(s,ids,shape,i,p+d,q);
            assert(r.message == "" && r.limited && r.residual > 0.01);
            let foot = s.joints[limb.foot].world;
            assert(abs(dot(foot.rotation,q)) > 0.99999);
            assert(abs(r.residual-distance(foot.translation,p+d)) < 1e-6);
            assert(abs(r.flex-(if d == float3_0 { high } else { low })) < 1e-6);
            if d != float3_0 { same(normalize(foot.translation-p),normalize(d),1); }
            lengths(s,limb,leg);
        }
    }
}

fn swing_radii(shape: quad::Shape, index: i64, ratios: const f32[:]) {
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let limb = ids.legs[index];
    let root = s.joints[limb.root].world.translation;
    let q = spin(v(1,0,0),0.73);
    // Sample the reachable radii, including both stops. Recover each
    // angle from FK lengths independently of the solver's offset().
    for ratio in ratios {
        let leg = if index < 2 { shape.fore } else { shape.hind };
        var hi = leg.max_flex;
        if ratio > 0 { hi = min(hi,leg.max_ankle/ratio); }
        if ratio < 0 { hi = min(hi,min(leg.min_ankle/ratio,PI/(1-ratio))); }
        var previous: f32 = 2*leg.height;
        for k in 33 {
            let bend = lerp(leg.min_flex,hi,(k as f32)/32);
            let wrist = ratio*bend;
            let down = v(0,-1,0);
            let links = leg.upper*down+leg.lower*rotate(quad::pitch(bend),down)
                        +leg.distal*rotate(quad::pitch(bend-wrist),down);
            let radius = length(links);
            assert(radius < previous);
            previous = radius;
            let target = root+radius*down;
            let r = quad::plant_coupled(s,ids,shape,index,target,q,ratio);
            assert(r.message == "" && !r.limited && r.residual < 1e-5*leg.height);
            assert(abs(r.flex-bend) < 2e-5 && abs(r.ankle-wrist) < 2e-5);
            assert(r.ankle >= leg.min_ankle && r.ankle <= leg.max_ankle);
            assert(abs((1-ratio)*r.flex) <= PI+1e-6);
            let b = s.joints[limb.bend].world.translation;
            let c = s.joints[limb.ankle].world.translation;
            let d = s.joints[limb.foot].world.translation;
            let sign: f32 = if index < 2 { 1 } else { -1 };
            let measured = trig::atan2(sign*cross(c-b,d-c).x,dot(c-b,d-c));
            assert(abs(measured-wrist) < 3e-5);
            lengths(s,limb,leg);
            same(s.joints[limb.foot].world.translation,target,leg.height);
            assert(abs(dot(s.joints[limb.foot].world.rotation,q)) > 0.99999);
        }
        let stop = quad::plant_coupled(s,ids,shape,index,root,q,ratio);
        assert(stop.message == "" && stop.limited && abs(stop.flex-hi) < 1e-5);
        let far = quad::plant_coupled(s,ids,shape,index,root+v(0,-3*leg.height,0),q,ratio);
        assert(far.message == "" && far.limited && abs(far.flex-leg.min_flex) < 1e-5);
    }
}

fn swing_limits() {
    let shape = quad::horse();
    swing_radii(shape,0,[0 as f32,0.22,1,1.5,2]);
    // Reach each of the extension stops: minimum ankle at -1, outer
    // link separation at -0.5 and maximum flex at -0.1. Check both signs
    // of the anatomical hinge axis and both sides of the animal.
    var custom = quad::cat();
    custom.fore.min_ankle = -1.23;
    custom.hind.min_ankle = -1.23;
    for i in 4 { swing_radii(custom,i,[quad::MIN_RATIO,-1.35,-1,-0.75,-0.5,-0.1,0,0.1]); }

    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let q = spin(v(1,0,0),0.73);

    var saved: rig::Joint[>..] = [];
    saved.append(s.joints);
    let goal = quad::neutral(shape,0);
    for ratio in [-0.01 as f32,2.01,binary::f32_of_bits(0x7fc00000)] {
        assert(quad::plant_coupled(s,ids,shape,0,goal,q,ratio).message != "");
    }
    // A valid bind can still have incompatible swing limits.
    var tight = shape;
    tight.fore.min_ankle = 0.2;
    tight.fore.max_ankle = 0.21;
    assert(quad::valid_shape(tight));
    for ratio in [0 as f32,2] {
        assert(quad::plant_coupled(s,ids,tight,0,goal,q,ratio).message != "");
    }
    // A rounded wrist stop can coincide exactly with the smallest
    // elbow bend. Test the same endpoint on either side of straight.
    var lock = quad::dog().fore;
    lock.ratio = 0.30;
    lock.max_ankle = lock.min_flex*lock.ratio;
    lock.min_ankle = -lock.max_ankle;
    assert(quad::valid_leg(lock));
    for ratio in [lock.ratio,-lock.ratio] {
        let lo,hi = quad::flex_limits(lock,ratio);
        assert(lo == lock.min_flex && hi == lo && quad::valid_coupling(lock,ratio));
    }
    lock.max_ankle *= 0.999;
    lock.min_ankle = -lock.max_ankle;
    assert(!quad::valid_leg(lock) && !quad::valid_coupling(lock,-lock.ratio));

    // The bind still fits, but the requested extension violates either
    // the ankle stop or the radius monotonicity bound at minimum flex.
    var restricted = shape;
    restricted.fore.min_ankle = -0.05;
    assert(quad::valid_shape(restricted));
    assert(quad::plant_coupled(s,ids,restricted,0,goal,q,-1).message != "");
    restricted.fore.min_flex = 1.65;
    restricted.fore.min_ankle = -2.0;
    assert(quad::valid_shape(restricted));
    assert(quad::plant_coupled(s,ids,restricted,0,goal,q,-1).message != "");
    restricted.fore.min_flex = 0;
    for ratio in [quad::MIN_RATIO-0.01,-binary::f32_of_bits(0x7f800000)] {
        assert(quad::plant_coupled(s,ids,restricted,0,goal,q,ratio).message != "");
    }
    restricted.fore.min_ankle = -3.2;
    assert(!quad::valid_shape(restricted));
    assert(s.joints == saved);
}

fn invalid() {
    let shape = quad::dog();
    var s = rig::Skeleton {};
    let ids,err = quad::build(s,shape);
    assert(err == "");
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    let nan = binary::f32_of_bits(0x7fc00000);
    for i in 12 {
        var bad = shape;
        if i == 0 { bad.length = 0; }
        if i == 1 { bad.hind.sole = bad.hind.height; }
        if i == 2 { bad.fore.upper = 0.0001; }
        if i == 3 { bad.tail[3].x = nan; }
        if i == 4 { bad.fore.ratio = 1.1; }
        if i == 5 { bad.hind.min_flex = 2.8; }
        if i == 6 { bad.fore.min_ankle = 1; }
        if i == 7 { bad.fore.advance = 8; }
        if i == 8 { bad.origin.x = 1e15; }
        if i == 9 { bad.hind.distal = -1; }
        if i == 10 { bad.fore.max_flex = nan; }
        if i == 11 { bad.neck = float3_0; }
        let _,issue = quad::build(s,bad);
        assert(issue != "" && s.joints == before);
    }
    let goal = quad::neutral(shape,0);
    var wrong = ids;
    wrong.legs[0].bend = -1;
    assert(quad::plant(s,wrong,shape,0,goal).message != "");
    assert(quad::plant(s,ids,shape,4,goal).message != "");
    assert(quad::plant(s,ids,shape,-1,goal).message != "");
    assert(quad::plant(s,ids,quad::cat(),0,goal).message != "");
    assert(quad::plant(s,ids,shape,0,v(nan,0,0)).message != "");
    assert(quad::plant(s,ids,shape,0,goal,floatq {0,0,0,0}).message != "");
    assert(s.joints == before);
    for i in 4 {
        let id = ids.legs[0].bend;
        if i == 0 { s.joints[id].delta.translation.z = 1; }
        if i == 1 { s.joints[id].parent = 25; }
        if i == 2 { s.joints[id].inverse_bind.translation.y += 1; }
        if i == 3 { s.joints[id].delta.rotation = floatq { 0,0,0,0 }; }
        let old = s.joints[id];
        assert(quad::plant(s,ids,shape,0,goal).message != "" && s.joints[id] == old);
        s.joints[id] = before[id];
        assert(s.joints == before);
    }
}

fn main() {
    var custom = quad::dog(0.83);
    custom.origin = v(-1.3,0.17,2);
    custom.length *= 1.15;
    custom.fore.width *= 1.1;
    custom.fore.ratio = 0;
    custom.hind.advance -= 0.05;
    for shape in [quad::cat(),quad::dog(),quad::horse(),custom] { stance(shape); }
    limits();
    swing_limits();
    invalid();
    print("Quadruped bind, planted contacts and joint limits passed");
}
