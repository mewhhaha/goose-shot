import shot from "../src";
import binary;

fn close(a: f32, b: f32) { assert(abs(a-b) < 0.00001); }
fn same(a: float3, b: float3) { assert(distance(a,b) < 0.00001); }

fn biped() {
    var s = rig::Skeleton {};
    let ids, err = body::build(s);
    assert(err == "" && s.joints.len == 17);
    let order = [ids.pelvis,ids.chest,ids.head,ids.jaw,ids.tail,ids.hip_l,ids.knee_l,ids.foot_l,
                 ids.hip_r,ids.knee_r,ids.foot_r,ids.shoulder_l,ids.elbow_l,ids.grip,
                 ids.shoulder_r,ids.elbow_r,ids.paw];
    let parents: i32[17] = [-1,0,1,2,0,0,5,6,0,8,9,1,11,12,1,14,15];
    let labels = body::names();
    let all = body::labels(body::Shape {});
    for id,i in order {
        assert(id == i && s.joints[id].parent == parents[i] && labels[i] == all[i]);
    }
    assert(labels[ids.grip] == "Grip" && labels[ids.paw] == "Paw");
    same(s.joints[ids.head].bind.translation,v(0,0.502,0.012));
    same(s.joints[ids.jaw].bind.translation,v(0,-0.109,0.175));
    same(s.joints[ids.tail].bind.translation,v(0,0.036,-0.11));
    same(s.joints[ids.shoulder_l].bind.translation,v(-0.185,0.239,0));
    same(s.joints[ids.elbow_r].bind.translation,v(0,-0.195,0));
    same(s.joints[ids.grip].bind.translation,v(0,-0.204,0));
    for jaw in [false,true] {
        for tail in [false,true] {
            var a = body::adult(2,v(-1,0.2,0.3));
            a.has_jaw = jaw;
            a.has_tail = tail;
            let body_ids, message = body::build(s,a);
            let names = body::labels(a);
            assert(message == "" && (body_ids.jaw >= 0) == jaw && (body_ids.tail >= 0) == tail);
            assert(names.len == s.joints.len && names[body_ids.hip_l] == "HipL" &&
                   names[body_ids.foot_r] == "FootR" && names[body_ids.paw] == "Paw");
            same(s.joints[body_ids.foot_r].world.translation,v(-0.89,0.28,0.3));
            same(s.joints[body_ids.shoulder_l].world.translation,v(-1.23,1.83,0.3));
        }
    }
    let nan = binary::f32_of_bits(0x7fc00000);
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    for bad in [body::adult(-1), body::Shape { width:0 }, body::Shape { upper:nan },
                body::Shape { chest:v(0,0,nan) }, body::Shape { thigh:1e28 },
                body::Shape { pelvis:v(0,1e15,0) },body::Shape { arm_spread:-0.01 },
                body::Shape { arm_spread:1.571 },body::Shape { arm_spread:nan }] {
        let invalid, problem = body::build(s,bad);
        assert(problem != "" && invalid.pelvis == -1 && s.joints == before);
    }
}

fn spread() {
    var s = rig::Skeleton {};
    for radians in [0 as f32,0.93,1.57079633] {
        let shape = body::Shape { arm_spread:radians };
        let ids, err = body::build(s,shape);
        assert(err == "");
        for side in [-1,1] {
            let shoulder = if side < 0 { ids.shoulder_l } else { ids.shoulder_r };
            let hand = if side < 0 { ids.grip } else { ids.paw };
            let pivot = s.joints[shoulder].world.translation;
            let rest = pivot+v(side*trig::sin(radians),-trig::cos(radians),0)*(shape.upper+shape.forearm);
            same(s.joints[hand].world.translation,rest);
            let orientation = spin(v(0,1,0),0.38*side);
            let goal = pivot+v(0.08*side,-0.23,0.19);
            let result = body::reach(s,hand,goal,pivot+v(0,-1,-1),orientation,body::Flex { 0,2.4,true });
            assert(result.message == "" && !result.limited && result.residual < 1e-5);
            close(abs(dot(orientation,s.joints[hand].world.rotation)),1);
            rig::reset(s);
            same(s.joints[hand].world.translation,rest);
        }
    }
}

fn placement() {
    var s = rig::Skeleton {};
    let ids, err = body::build(s,body::adult(2));
    assert(err == "");
    let foot = ids.foot_r;
    let knee = ids.knee_r;
    let hip = ids.hip_r;
    let target = v(0.135,0.15,0.18);
    let pole = v(0.2,0.5,2);
    let heading = spin(v(0,1,0),0.32);
    for i in 121 {
        let u: f32 = i/120.0;
        s.joints[ids.pelvis].delta = rig::Pose { v(0.02*u,-0.04*u,0.3*u),spin(v(0,1,0),0.5*u) };
        let report = body::reach(s,foot,target,pole,heading);
        assert(report.message == "" && !report.limited && report.residual < 1e-5);
        let a = s.joints[hip].world.translation;
        let b = s.joints[knee].world.translation;
        let c = s.joints[foot].world.translation;
        same(c,target);
        close(abs(dot(heading,s.joints[foot].world.rotation)),1);
        close(distance(a,b),0.50);
        close(distance(b,c),0.48);
        let axis = normalize(target-a);
        let side = rig::perpendicular(axis,pole-a);
        assert(dot(b-a,side) > 0 && abs(dot(b-a,cross(axis,side))) < 1e-5);
        let hinge = s.joints[knee].delta.rotation;
        assert(hinge.y == 0 && hinge.z == 0);
        close(2*trig::atan2(hinge.x,hinge.w),report.flex);
    }
    let a = s.joints[hip].world.translation;
    let bounds = body::Flex { 0.2,1.7 };
    let near = body::reach(s,foot,a,a,heading,bounds);
    assert(near.message == "" && near.limited && near.flex == bounds.max_angle);
    let saved = s.joints[foot];
    let far = body::reach(s,foot,a+v(0,7,0),a,heading,bounds);
    assert(far.message == "" && far.limited && far.flex == bounds.min_angle);
    close(abs(dot(heading,s.joints[foot].world.rotation)),1);
    let again = body::reach(s,foot,a,a,heading,bounds);
    assert(near == again && saved == s.joints[foot]);
    // Straight, coincident and fully folded positions including equal links.
    let equal, message = body::build(s,body::Shape { thigh:0.25,shin:0.25 });
    assert(message == "");
    let pivot = s.joints[equal.hip_l].world.translation;
    for offset in [v(0,0.5,0),float3_0,v(0,-0.499999,0),v(0.3,0.1,-0.2)] {
        let p = pivot+offset;
        let r = body::reach(s,equal.foot_l,p,p,floatq_identity,body::Flex { 0,3.14159265 });
        assert(r.message == "" && !r.limited && r.residual < 1e-5);
    }
    let shoulder = s.joints[equal.shoulder_l].world.translation;
    let arm = body::reach(s,equal.grip,shoulder+v(0,-0.2,0),shoulder-v(0,0,1),
                          heading,body::Flex { 0,2.4,true });
    assert(!arm.limited && arm.message == "" && s.joints[equal.elbow_l].delta.rotation.x < 0);
    assert(s.joints[equal.elbow_l].world.translation.z < shoulder.z);
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    assert(body::reach(s,-1,target,pole).message != "");
    assert(body::reach(s,equal.pelvis,target,pole).message != "");
    assert(body::reach(s,equal.chest,target,pole).message != "");
    assert(body::reach(s,equal.jaw,target,pole).message != "");
    assert(body::reach(s,equal.grip,target,pole,floatq {0,0,0,0}).message != "");
    assert(body::reach(s,equal.grip,target,v(1e30,0,0)).message != "");
    for limits in [body::Flex { 0,-1 },body::Flex { -1,1 },body::Flex { 1,0 },body::Flex { 0,3.15 }] {
        assert(body::reach(s,equal.foot_l,target,pole,heading,limits).message != "");
    }
    assert(s.joints == before);
}

fn impacts() {
    let keys = [Key<f32> { 0,0 }];
    let motor = body::Motor { inertia:0.02,load:0.5,lever:0.2,gravity:0,strength:0,friction:0 };
    let when: f32 = 0.12345;
    let strike = body::hit(when,v(0,0,2),v(0.2,0,0),v(1,0.4,0));
    close(strike.impulse,0.08);
    let before = body::sample(motor,when-0.000001,keys,[strike]);
    assert(before.velocity == 0 && before.angle == 0 && before.activation == 0);
    for direction in [-1,1] {
        let hits = [body::Impact { when,direction*strike.impulse }];
        let on = body::sample(motor,when,keys,hits);
        assert(on.message == "" && on.angle == 0);
        close(on.inertia,0.04);
        close(on.velocity,direction*2);
        let after = body::sample(motor,when+0.125,keys,hits);
        close(after.angle,direction*0.25);
        assert(after.activation == 0 && after.torque == 0);
        assert(body::sample(motor,when,keys,hits) == on);
    }
    let bounded = body::Motor { min_angle:-0.17,max_angle:0.31,inertia:0.02,strength:0 };
    let hit = [body::Impact { 0,0.5 },body::Impact { 0.07,-0.5 }];
    let high = body::sample(bounded,0.05,keys,hit);
    let low = body::sample(bounded,0.10,keys,hit);
    assert(high.stopped && high.angle == bounded.max_angle && high.velocity == 0);
    assert(low.stopped && low.angle == bounded.min_angle && low.velocity == 0);
    let at_stop = body::sample(bounded,0.1,keys,[body::Impact { 0,0.5 },
                              body::Impact { 0.1,0.5 },body::Impact { 0.1,-0.5 }]);
    assert(at_stop == high);
    let recovery = body::Motor {};
    let raised = body::sample(recovery,when+0.04,keys,[strike]);
    let rest = body::sample(recovery,when+1,keys,[strike]);
    assert(raised.angle > 0.05 && raised.activation > 0 && raised.activation <= 1);
    assert(abs(rest.angle) < 0.0001 && abs(rest.velocity) < 0.0001);
}

fn effort() {
    let goals = [Key<f32> { 0,0 },Key<f32> { 0.6,1.3 }];
    var weak = body::Motor { load:0.5,lever:0.2,strength:0.3,min_angle:0,max_angle:2.4 };
    var strong = weak;
    strong.strength = 2.4;
    let a = body::sample(weak,3,goals);
    let b = body::sample(strong,3,goals);
    assert(a.message == "" && b.message == "");
    assert(a.saturated && a.activation == 1 && a.torque == weak.strength);
    assert(!b.saturated && b.activation > 0.3 && b.activation < 0.5);
    assert(a.angle < 0.5 && b.angle > 1.2 && b.angle < 1.3);
    let settled = body::sample(weak,20,goals);
    assert(abs(settled.velocity) < 0.0001 && abs(settled.torque+settled.gravity_torque) < 0.0001);
    let tiny = body::Motor { inertia:1e-8,stiffness:1e7,damping:1e5 };
    let stiff = body::sample(tiny,60,goals);
    assert(stiff.message == "" && is_finite(stiff.velocity) && abs(stiff.angle-1.3) < 0.001);
    close(b.torque,-b.gravity_torque);
    close(b.gravity_torque,-0.981*trig::sin(b.angle));
    close(b.activation,abs(b.torque)/strong.strength);
    print("0.5 kg at 0.2 m, 0.3 vs 2.4 N m after 3 s, angles ",a.angle," and ",b.angle,
          ", activation ",a.activation," and ",b.activation,"\n");
    var s = rig::Skeleton {};
    let ids, err = body::build(s);
    assert(err == "");
    let axis = v(-1,0,0);
    let hits = [body::Impact { 0.42,0.06 },body::Impact { 0.802,-0.08 }];
    let start = body::drive(s,ids.elbow_r,axis,strong,0.888,goals,hits);
    let end = s.joints[ids.paw];
    assert(start.message == "" && end.world.translation.z > 0.1);
    for i in 100 {
        let t: f32 = (99-i)/42.0;
        let sample = body::drive(s,ids.elbow_r,axis,strong,t,goals,hits);
        assert(sample == body::sample(strong,t,goals,hits));
        assert(sample.angle >= strong.min_angle && sample.angle <= strong.max_angle);
        assert(abs(sample.torque) <= strong.strength && sample.activation >= 0 && sample.activation <= 1);
    }
    let repeat = body::drive(s,ids.elbow_r,axis,strong,0.888,goals,hits);
    assert(start == repeat && end == s.joints[ids.paw]);
    let joint = s.joints[ids.elbow_r];
    let nan = binary::f32_of_bits(0x7fc00000);
    for m in [body::Motor { strength:-1 },body::Motor { load:-1 },body::Motor { offset:nan },
              body::Motor { inertia:0 },body::Motor { min_angle:1,max_angle:0 },
              body::Motor { damping:-1 },body::Motor { friction:-1 },body::Motor { inertia:1e-30,load:1,lever:0.00001 },
              body::Motor { load:1e30,lever:1e30 },body::Motor { stiffness:nan }] {
        assert(body::drive(s,ids.elbow_r,axis,m,0.1,goals).message != "");
    }
    assert(body::drive(s,99,axis,strong,0,goals).message != "");
    assert(body::drive(s,ids.elbow_r,float3_0,strong,0,goals).message != "");
    assert(body::sample(strong,0,[]).message != "");
    let too_many = [body::Impact { 0,0 };257];
    assert(body::sample(strong,0,goals,too_many).message != "");
    let too_long = [Key<f32> { 0,0 };1025];
    assert(body::sample(strong,0,too_long).message != "");
    assert(body::sample(strong,0,[Key<f32> { 0,nan }]).message != "");
    assert(body::sample(strong,0,[goals[1],goals[1]]).message != "");
    assert(body::sample(strong,0,goals,[body::Impact { 0,nan }]).message != "");
    assert(body::sample(strong,0,goals,[hits[1],hits[0]]).message != "");
    assert(body::sample(strong,0,goals,[body::hit(0,float3_0,axis,axis)]).message != "");
    for t in [-1.0,60.1,nan] { assert(body::sample(strong,t as f32,goals).message != ""); }
    assert(s.joints[ids.elbow_r] == joint && s.joints[ids.paw] == end);
}

fn main() {
    biped();
    spread();
    placement();
    impacts();
    effort();
    print("Biped, limb placement and motor tests passed\n");
}
