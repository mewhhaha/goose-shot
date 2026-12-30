import shot from "../src";
import binary;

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

fn independent_limits() {
    var s = rig::Skeleton {};
    let id = rig::joint(s,-1,v(1,2,3),spin(v(1,0,0),0.7));
    let axis = normalize(v(1,-2,3));
    let normal = normalize(v(2,1,0));
    let swing = spin(normal,0.65);
    let authored = mul(swing,spin(axis,-0.83));
    let shift = v(0.1,-0.01,0.04);
    // Axis sign changes the signed twist, not the bend.
    for sign in [-1,1] {
        for scale in [1e-30 as f32,1,1e30] {
            s.joints[id].delta = rig::Pose { shift,authored*(sign*scale) };
            let limits = body::Cone { axis:axis*(sign*scale),min_twist:-0.4,max_twist:0.2 };
            let hit = body::constrain(s,id,limits);
            let expected: f32 = if sign < 0 { 0.2 } else { -0.4 };
            assert(hit.message == "" && !hit.swing_limited && hit.twist_limited && hit.limited);
            close(hit.swing,0.65);
            close(hit.twist,expected);
            same(s.joints[id].delta.rotation,mul(swing,spin(axis,expected*sign)));
            assert(s.joints[id].delta.translation == shift);
            assert(distance(s.joints[id].world.translation,v(1,2,3)+rotate(spin(v(1,0,0),0.7),shift)) < 1e-5);
        }
    }
    s.joints[id].delta.rotation = authored;
    let free = body::constrain(s,id,body::Cone { axis:axis });
    assert(free.message == "" && !free.limited && s.joints[id].delta.rotation == authored);
    close(free.swing,0.65);
    close(free.twist,-0.83);
    let flat = body::constrain(s,id,body::Cone { axis:axis,max_swing:0 });
    assert(flat.message == "" && flat.swing_limited && !flat.twist_limited);
    same(s.joints[id].delta.rotation,spin(axis,-0.83));
    let locked = body::constrain(s,id,body::Cone { axis:axis,max_swing:0,min_twist:0.5,max_twist:0.5 });
    assert(locked.message == "" && !locked.swing_limited && locked.twist_limited);
    same(s.joints[id].delta.rotation,spin(axis,0.5));
}

fn half_turns() {
    var s = rig::Skeleton {};
    let id = rig::joint(s,-1,float3_0);
    let axis = v(0,-1,0);
    let x = v(1,0,0);
    for angle in [3.05 as f32,3.14159265,-3.14159265] {
        // The closest allowed endpoint can be across the wrap.
        s.joints[id].delta.rotation = spin(axis,angle);
        let hit = body::constrain(s,id,body::Cone { min_twist:-2.9,max_twist:0.2 });
        assert(hit.message == "" && hit.twist_limited && !hit.swing_limited && !hit.singular);
        close(hit.twist,-2.9);
        same(s.joints[id].delta.rotation,spin(axis,-2.9));
    }
    for q in [floatq { 1,0,0,0 },floatq { -1,0,0,0 },spin(x,3.14159265),spin(x,-3.14159265)] {
        s.joints[id].delta.rotation = q;
        let free = body::constrain(s,id,body::Cone { min_twist:0.35,max_twist:0.65 });
        assert(free.message == "" && !free.limited && free.singular);
        close(free.twist,0.35);
        close(free.swing,3.14159265);
        same(s.joints[id].delta.rotation,q);
        let limits = body::Cone { max_swing:1.2,min_twist:-0.4,max_twist:0.4 };
        let hit = body::constrain(s,id,limits);
        assert(hit.message == "" && hit.singular && hit.swing_limited && !hit.twist_limited);
        close(hit.twist,0);
        same(s.joints[id].delta.rotation,spin(x,1.2));
        let before = s.joints[id];
        let again = body::constrain(s,id,limits);
        assert(again.message == "" && !again.limited && !again.singular && s.joints[id] == before);
    }
    for q in [floatq { 0,-1,0,0 },floatq { 0,1,0,0 }] {
        s.joints[id].delta.rotation = q;
        let free = body::constrain(s,id,body::Cone { min_twist:-3.14159265,max_twist:-3.14159265 });
        assert(free.message == "" && !free.limited && !free.singular);
        close(free.twist,-3.14159265);
        let hit = body::constrain(s,id,body::Cone { min_twist:-0.4,max_twist:0.4 });
        assert(hit.message == "" && hit.twist_limited);
        close(hit.twist,-0.4);
    }
}

// As swing approaches pi, float rounding in the dot product can
// amplify into substantial twist on a second pass around an oblique axis.
fn repeatable() {
    var s = rig::Skeleton {};
    let id = rig::joint(s,-1,float3_0);
    // A locked twist at either sign of pi should preserve the exact
    // stored quaternion and skin transforms on a second pass.
    for half in [3.14159265 as f32,-3.14159265] {
        for i in 200 {
            let time: f32 = 0.0913*i;
            let axis = v(trig::sin(time),0.7,trig::cos(2*time));
            let limits = body::Cone { axis:axis,max_swing:2.7,min_twist:half,max_twist:half };
            s.joints[id].delta.rotation = floatq { trig::cos(time),0,trig::sin(time),0.42 };
            let initial = body::constrain(s,id,limits);
            let before = s.joints[id];
            let again = body::constrain(s,id,limits);
            assert(initial.message == "" && initial.twist_limited && again.message == "");
            assert(!again.limited && before == s.joints[id]);
        }
    }
    for angle in [2.8 as f32,3.1415,3.141592,3.14159265] {
        for i in 200 {
            let time: f32 = 0.0913*i;
            let axis = normalize(v(trig::sin(time),0.7,trig::cos(2*time)));
            let normal = normalize(cross(axis,v(0,0,1)));
            let limits = body::Cone { axis:axis,max_swing:angle,min_twist:-0.8,max_twist:0.72 };
            let q = mul(spin(normal,angle),spin(axis,1.3));
            s.joints[id].delta.rotation = q;
            let initial = body::constrain(s,id,limits);
            let before = s.joints[id];
            let again = body::constrain(s,id,limits);
            assert(initial.message == "" && again.message == "" && !again.limited && before == s.joints[id]);
            s.joints[id].delta.rotation = -q;
            let negative = body::constrain(s,id,limits);
            assert(initial == negative && before == s.joints[id]);
        }
    }
}

fn rejected(s: rig::Skeleton&, id: i32, limits: body::Cone = body::Cone {}) {
    var before: u8[>..] = [];
    before.append(bytes_of(s.joints[..]));
    let hit = body::constrain(s,id,limits);
    assert(hit.message != "" && before == bytes_of(s.joints[..]));
}

fn invalid() {
    let nan = binary::f32_of_bits(0x7fc00000);
    let inf = binary::f32_of_bits(0x7f800000);
    var s = rig::Skeleton {};
    let a = rig::joint(s,-1,float3_0);
    let b = rig::joint(s,a,v(0,-1,0));
    s.joints[a].delta.rotation = spin(v(1,0,0),1.2);
    rejected(s,-1);
    rejected(s,2);
    for bad in [body::Cone { axis:float3_0 },body::Cone { axis:v(0,inf,1) },
                body::Cone { max_swing:-0.1 },body::Cone { max_swing:3.15 },body::Cone { max_swing:nan },
                body::Cone { min_twist:inf },body::Cone { max_twist:nan },body::Cone { min_twist:-3.15 },
                body::Cone { max_twist:3.15 },body::Cone { min_twist:0.2,max_twist:-0.2 }] {
        rejected(s,a,bad);
    }
    let valid = s.joints[a];
    for bad in [floatq { 0,0,0,0 },floatq { nan,0,0,1 },floatq { 0,0,0,inf }] {
        s.joints[a].delta.rotation = bad;
        rejected(s,a);
    }
    s.joints[a] = valid;
    let child = s.joints[b];
    let still = body::Cone { max_swing:0 };
    s.joints[b].parent = b;
    rejected(s,a,still);
    s.joints[b] = child;
    s.joints[b].inverse_bind.rotation.w = 0;
    rejected(s,a,still);
    s.joints[b] = child;
    s.joints[b].delta.translation.x = nan;
    rejected(s,a,still);
    s.joints[b] = child;
    s.joints[a].bind.translation.x = 3e38;
    s.joints[b].bind.translation.x = 3e38;
    rejected(s,a,still);
}

// Independent world-space trajectory check in tests/body_cone.py.
fn wrists() {
    var s = rig::Skeleton {};
    var shape = body::adult(1.75);
    shape.arm_spread = 0.96;
    let ids,error = body::build(s,shape);
    assert(error == "");
    let limits = body::Cone { max_swing:1.55,min_twist:-0.36,max_twist:0.52 };
    for side in [-1,1] {
        let shoulder = if side < 0 { ids.shoulder_l } else { ids.shoulder_r };
        let elbow = if side < 0 { ids.elbow_l } else { ids.elbow_r };
        let hand = if side < 0 { ids.grip } else { ids.paw };
        for frame in 121 {
            let time: f32 = 0.045*frame;
            let turn = spin(v(0,0,1),side*2.2*trig::sin(2*time));
            let roll = spin(v(0,-1,0),side*1.3*trig::cos(3*time));
            let q = mul(turn,roll);
            s.joints[ids.chest].delta.rotation = spin(v(0,1,0),0.75*time);
            s.joints[shoulder].delta.rotation = if frame%2 == 0 { q } else { -q };
            s.joints[elbow].delta.rotation = spin(v(1,0,0),1.1+0.3*trig::sin(2*time));
            let hit = body::constrain(s,shoulder,limits);
            assert(hit.message == "");
            let p = s.joints[hand].world.translation-s.joints[shoulder].world.translation;
            print(p.x," ",p.y," ",p.z);
        }
    }
}

fn main() {
    if args().len > 1 { wrists(); return; }
    biped();
    independent_limits();
    half_turns();
    repeatable();
    invalid();
    print("body cone checks passed");
}
