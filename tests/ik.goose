import ik from "../src";
import binary;

fn close(a: float3, b: float3) { assert(distance(a,b) < 0.00005); }

fn arm(s: rig::Skeleton&) {
    let a = rig::joint(s,-1,float3_0);
    let b = rig::joint(s,a,v(1,0,0));
    let c = rig::joint(s,b,v(1,0,0));
    rig::joint(s,c,v(1,0,0));
}

fn check_links(s: const rig::Skeleton&, target: float3, result: ik::Result) {
    close(s.joints[0].world.translation,float3_0);
    for i in 3 {
        let d = distance(s.joints[i].world.translation,s.joints[i+1].world.translation);
        assert(abs(d-1.0) < 0.00001);
    }
    let elbow = s.joints[1].delta.rotation;
    assert(abs(elbow.x) < 1e-6 && abs(elbow.y) < 1e-6);
    let angle = 2.0*trig::atan2(elbow.z,elbow.w);
    assert(angle >= -1e-6 && angle <= 1.570798);
    assert(is_finite(result.residual));
    assert(result.residual == distance(s.joints[3].world.translation,target));
}

fn check_reach() {
    var s = rig::Skeleton {};
    arm(s);
    let limits = [ik::Limit { 0,v(0,0,1),-1,1 }, ik::Limit { 1,v(0,0,2),0,1.57079633 },
                  ik::Limit { 2,v(0,0,1),0,1 }];
    // A nontrivial legal pose with rotations at all three joints.
    s.joints[0].delta.rotation = spin(v(0,0,1),-0.42);
    s.joints[1].delta.rotation = spin(v(0,0,1),1.25);
    s.joints[2].delta.rotation = spin(v(0,0,1),0.63);
    rig::evaluate(s);
    let target = s.joints[3].world.translation;
    let pole = v(0,-2,0);
    rig::reset(s);
    let result = ik::solve(s,0,3,target,pole,limits);
    assert(result.status == ik::Status.Reached && result.residual < 0.0001);
    check_links(s,target,result);
    let a = s.joints[0].delta;
    let b = s.joints[1].delta;
    let c = s.joints[2].delta;
    // The limit rules out an exact fold back onto the base.
    let failed = ik::solve(s,0,3,float3_0,pole,limits,0.00001,10);
    assert(failed.status == ik::Status.Constrained && failed.iterations <= 10);
    check_links(s,float3_0,failed);
    let again = ik::solve(s,0,3,target,pole,limits);
    assert(again == result);
    assert(s.joints[0].delta == a && s.joints[1].delta == b && s.joints[2].delta == c);
}

fn check_pole() {
    var s = rig::Skeleton {};
    arm(s);
    for sign in [-1.0,1.0] {
        let pole = v(0,sign as f32,0);
        let hit = ik::solve(s,0,3,v(2,0,0),pole);
        assert(hit.status == ik::Status.Reached);
        assert(dot(s.joints[1].world.translation,pole) > 0.5);
    }
    let locked = [ik::Limit { 1,v(0,0,1),0,1.57079633 },ik::Limit { 2,v(0,0,1),0,0 }];
    for deg in 91 {
        // The elbow must be able to leave a straight, singular chain even
        // when the initial bend hint favors the forbidden direction.
        let angle: f32 = deg * 0.01745329252;
        let target = v(1.0+2.0*trig::cos(angle),2.0*trig::sin(angle),0);
        let hit = ik::solve(s,0,3,target,v(0,1,0),locked);
        assert(hit.status == ik::Status.Reached);
        check_links(s,target,hit);
    }
    let far = v(9,0,0);
    let constrained = ik::solve(s,0,3,far,far,locked);
    assert(constrained.status == ik::Status.Constrained && constrained.residual == 6.0);
    check_links(s,far,constrained);
    for target in [v(2.999999,0,0),v(-3,0,0),float3_0] {
        let hit = ik::solve(s,0,3,target,target);
        assert(hit.status == ik::Status.Reached);
        close(s.joints[3].world.translation,target);
    }
}

fn check_cone() {
    var s = rig::Skeleton {};
    let base = rig::joint(s,-1,v(0,1,0),spin(v(1,0,0),0.72));
    let a = rig::joint(s,base,v(0,0.25,0),spin(v(0,1,0),-0.6));
    let tip = rig::joint(s,a,v(1,0,0));
    let side = rig::joint(s,a,v(0,2,0));
    s.joints[base].delta.rotation = spin(v(0,0,1),0.35);
    s.joints[tip].delta.rotation = spin(v(1,0,0),0.7);
    rig::evaluate(s);
    let frame = s.joints[a].world;
    let goal = frame.translation + rotate(frame.rotation,v(0,1,0));
    let cone = ik::Limit { joint: a, axis: v(1,0,0), swing: 0.5, min_twist: 0.25, max_twist: 0.6 };
    let result = ik::solve(s,a,tip,goal,v(1,1,1),[cone]);
    assert(result.status == ik::Status.Constrained);
    let desired = mul(spin(v(0,0,1),0.5),spin(v(1,0,0),0.25));
    assert(abs(dot(s.joints[a].delta.rotation,desired)) > 0.99999);
    close(s.joints[a].world.translation,frame.translation);
    close(s.joints[side].world.translation,frame.translation+rotate(mul(frame.rotation,desired),v(0,2,0)));
    assert(s.joints[tip].delta.rotation == spin(v(1,0,0),0.7));
}

fn check_invalid() {
    var s = rig::Skeleton {};
    arm(s);
    let target = v(2,0,0);
    let pole = v(0,1,0);
    let nan = binary::f32_of_bits(0x7fc00000);
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    let l = ik::Limit { 1, v(1,0,0) };
    for bad in [ik::Limit { 2,float3_0 }, ik::Limit { 1,pole,1,0 },
                ik::Limit { 3,pole }, ik::Limit { 0,pole,-1,1,nan }, ik::Limit { -1,pole }] {
        assert(ik::solve(s,0,3,target,pole,[bad]).status == ik::Status.Invalid);
    }
    assert(ik::solve(s,0,3,target,pole,[l,l]).status == ik::Status.Invalid);
    assert(ik::solve(s,2,2,target,pole).status == ik::Status.Invalid);
    assert(ik::solve(s,0,4,target,pole).status == ik::Status.Invalid);
    assert(ik::solve(s,0,3,v(0,nan,0),pole).status == ik::Status.Invalid);
    assert(ik::solve(s,0,3,target,pole,[],0.1,0).status == ik::Status.Invalid);
    assert(before == s.joints);
    let sibling = rig::joint(s,0,v(0,1,0));
    assert(ik::solve(s,1,sibling,target,pole).status == ik::Status.Invalid);
    let zero = rig::joint(s,3,float3_0);
    assert(ik::solve(s,0,zero,target,pole).status == ik::Status.Invalid);
}

fn main() {
    check_reach();
    check_pole();
    check_cone();
    check_invalid();
    print("constrained chain tests passed");
}
