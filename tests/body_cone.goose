import shot from "../src";

fn same(a: floatq, b: floatq) { assert(min(length(a-b),length(a+b)) < 1e-5); }
fn close(a: f32, b: f32) { assert(abs(a-b) < 1e-5); }

fn biped() {
    var s = rig::Skeleton {};
    var shape = body::adult(1.75,v(0,0,-0.81));
    shape.arm_spread = 0.96;
    let ids,error = body::build(s,shape);
    assert(error == "");
    let shoulder = ids.shoulder_r;
    let axis = v(0,-1,0);
    let z = v(0,0,1);
    let limits = body::Cone { max_swing:1.55,min_twist:-0.8,max_twist:0.8 };
    let authored = mul(spin(z,1.8),spin(axis,1));
    s.joints[shoulder].delta.rotation = authored;
    s.joints[ids.chest].delta.rotation = spin(v(0,1,0),0.75);
    let result = body::constrain(s,shoulder,limits);
    assert(result.message == "" && result.limited && result.swing_limited && result.twist_limited);
    close(result.swing,1.55);
    close(result.twist,0.8);
    let expected = mul(spin(z,1.55),spin(axis,0.8));
    same(s.joints[shoulder].delta.rotation,expected);
    let world = mul(s.joints[ids.chest].world.rotation,mul(spin(z,0.96),expected));
    same(s.joints[shoulder].world.rotation,world);
    let arm = s.joints[ids.elbow_r].world.translation-s.joints[shoulder].world.translation;
    assert(distance(arm,rotate(world,axis*shape.upper)) < 1e-5);
    let before = s.joints[shoulder];
    let again = body::constrain(s,shoulder,limits);
    assert(!again.limited && before == s.joints[shoulder]);
}

fn main() {
    biped();
    print("body cone checks passed");
}
