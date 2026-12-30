import shot from "../src";

fn key(time: f32, translation: float3 = float3_0, rotation: floatq = floatq_identity) -> Key<rig::Pose> {
    Key<rig::Pose> { time,rig::Pose { translation,rotation },Ease.Linear }
}

fn near(a: float3,b: float3) { assert(distance(a,b) < 1e-5); }
fn same(a: floatq,b: floatq) { assert(abs(abs(dot(a,b))-1.0) < 1e-5); }
fn ok(message: const u8[:]) { assert(message.len == 0); }

fn check_fade(skeleton: rig::Skeleton&) {
    var idle = action::Clip {};
    var walk = action::Clip {};
    let heading = spin(v(0,1,0),0.7);
    ok(action::add(idle,0,[key(0,float3_0,heading)]));
    ok(action::add(idle,1,[key(0,v(0,0.2,0))]));
    ok(action::add(walk,0,[key(0),key(2,v(4,0,0))],action::Channel.Translation));
    ok(action::add(walk,0,[key(0,float3_0,-heading)],action::Channel.Rotation));
    ok(action::add(walk,2,[key(0),key(1,v(0,0.25,0)),key(2)],action::Channel.Translation));
    assert(walk.duration == 2.0);
    var mix = action::Pose {};
    let weights: f32[3] = [0,0.5,1];
    for weight in weights {
        ok(action::sample(mix,skeleton,idle,4.0));
        ok(action::crossfade(mix,walk,1.0,weight));
        same(mix.deltas[0].rotation,heading);
        near(mix.deltas[0].translation,v(2*weight,0,0));
        near(mix.deltas[1].translation,v(0,0.2*(1-weight),0));
        near(mix.deltas[2].translation,v(0,0.25*weight,0));
        ok(action::apply(skeleton,mix));
        near(skeleton.joints[0].world.translation,v(2*weight,0,0));
    }
    // A sparse overlay preserves the underlying hips even with no mask.
    ok(action::sample(mix,skeleton,idle,-4.0));
    ok(action::overlay(mix,walk,1.0));
    near(mix.deltas[1].translation,v(0,0.2,0));
}

fn layers(s: rig::Skeleton&, pose: action::Pose&, walk: const action::Clip&,
          wave: const action::Clip&, recoil: const action::Clip&, t: f32) {
    let mask: f32[5] = [0,0,0,1,0.5];
    ok(action::sample(pose,s,walk,t));
    ok(action::apply(s,pose));
    let root = s.joints[0].world;
    let hips = s.joints[1].world;
    let foot = s.joints[2].world;
    ok(action::overlay(pose,wave,t*0.5,1,mask));
    ok(action::additive(pose,recoil,t+0.25,0.25,0.5,mask));
    ok(action::apply(s,pose));
    assert(s.joints[0].world == root && s.joints[1].world == hips && s.joints[2].world == foot);
    near(root.translation,v(0,0,t));
    near(pose.deltas[3].translation,v(0,0.1*t,0));
    same(pose.deltas[3].rotation,mul(spin(v(0,0,1),t*0.5),spin(v(1,0,0),0.1*t)));
    same(pose.deltas[4].rotation,spin(v(0,1,0),t*0.25));
}

fn check_layers(s: rig::Skeleton&) {
    var walk = action::Clip {};
    ok(action::add(walk,0,[key(0),key(1,v(0,0,1))]));
    ok(action::add(walk,1,[key(0),key(1,v(0,0.3,0))]));
    ok(action::add(walk,2,[key(0),key(1,v(0,0,0.5))]));
    ok(action::add(walk,3,[key(0),key(1,v(0,0.1,0))]));
    var wave = action::Clip {};
    for id in 3 { ok(action::add(wave,id as i32,[key(0,v(5,5,5))])); }
    ok(action::add(wave,3,[key(0),key(1,float3_0,spin(v(0,0,1),1.0))],action::Channel.Rotation));
    ok(action::add(wave,4,[key(0),key(1,float3_0,spin(v(0,1,0),1.0))]));
    var kick = action::Clip {};
    ok(action::add(kick,0,[key(0),key(2,v(10,0,0))]));
    let ref = spin(v(0,1,0),0.4);
    let offset = mul(ref,spin(v(1,0,0),0.2));
    ok(action::add(kick,3,[key(0.25,float3_0,ref),key(1.25,float3_0,offset)]));
    var pose = action::Pose {};
    var forward: rig::Pose[>..] = [];
    for frame in 21 {
        layers(s,pose,walk,wave,kick,frame*0.05);
        for &j in s.joints { forward.push(j.world); }
    }
    for frame in 21 {
        let index = 20-frame;
        layers(s,pose,walk,wave,kick,index*0.05);
        for &j,i in s.joints { assert(j.world == forward[index*5+i]); }
    }
    rig::reset(s);
    var fresh = action::Pose {};
    layers(s,fresh,walk,wave,kick,0.75);
    for &j,i in s.joints { assert(j.world == forward[15*5+i]); }

    // Only the final pose deforms the mesh. Hand follows the rotated shoulder.
    var hand = Mesh {};
    let bind = s.joints[4].inverse_bind;
    hand.positions.push(rotate(conjugate(bind.rotation),-bind.translation));
    hand.normals.push(v(0,0,1));
    var live = Mesh {};
    rig::skin(live,hand,s,[rig::pair(4,4,0.5)]);
    near(live.positions[0],s.joints[4].world.translation);
}

fn check_errors(s: rig::Skeleton&) {
    var clip = action::Clip {};
    assert(action::add(clip,0,[]).len > 0);
    assert(action::add(clip,-1,[key(0)]).len > 0);
    assert(action::add(clip,0,[key(1),key(1)]).len > 0);
    assert(action::add(clip,0,[key(0,float3_0,floatq {0,0,0,0})]).len > 0);
    ok(action::add(clip,0,[key(0,v(1,0,0))]));
    assert(action::add(clip,0,[key(0)],action::Channel.Rotation).len > 0);
    assert(clip.keys.len == 1 && clip.tracks.len == 1);
    var mix = action::Pose {};
    assert(action::apply(s,mix).len > 0);
    ok(action::sample(mix,s,clip,0));
    assert(action::crossfade(mix,clip,1,1.1).len > 0);
    assert(action::overlay(mix,clip,1,1,[1.0]).len > 0);
    assert(action::additive(mix,clip,1,0,1,[1.0,1.0,1.0,1.0,-0.1]).len > 0);
    ok(action::add(clip,5,[key(0)]));
    assert(action::sample(mix,s,clip,0).len > 0);
    assert(mix.deltas[0].translation == v(1,0,0));
}

fn main() {
    var s = rig::Skeleton {};
    let root = rig::joint(s,-1,float3_0);
    let hips = rig::joint(s,root,v(0,1,0));
    rig::joint(s,hips,v(0,-1,0));
    let shoulder = rig::joint(s,hips,v(0,0.6,0));
    rig::joint(s,shoulder,v(0.4,0,0));
    check_fade(s);
    check_layers(s);
    check_errors(s);
    print("action layer tests passed");
}
