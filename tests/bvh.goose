import shot from "../src";

fn near(a: float3,b: float3) { assert(distance(a,b) < 1e-5); }
fn ok(d: bvh::Diagnostic) { assert(d.message.len == 0); }
fn play(s: rig::Skeleton&, clip: const action::Clip&, t: f32, joint: i32) -> float3 {
    var pose = action::Pose {};
    assert(action::sample(pose,s,clip,t).len == 0);
    assert(action::apply(s,pose).len == 0);
    s.joints[joint].world.translation
}

fn check_reach() {
    var take = bvh::Take {};
    var s = rig::Skeleton {};
    var clip = action::Clip {};
    ok(bvh::load(take,s,clip,"examples/rig/reach.bvh",bvh::Space { scale:0.01 }));
    assert(take.frames == 3 && take.frame_time == 0.5 && take.last_time == 1.0);
    assert(take.joints.len == 4 && clip.tracks.len == 3 && clip.keys.len == 9);
    assert(take.joints[0].name[..] == "Base" && s.joints[0].parent == -1);
    assert(take.joints[1].channels[0] == bvh::Channel.Zrotation);
    assert(take.joints[2].channels[0] == bvh::Channel.Xrotation);
    assert(take.joints[3].end_site && take.joints[3].channels.len == 0);
    assert(s.joints[3].parent == 2 && clip.duration == 1);
    near(play(s,clip,0,3),v(2.1,1,0));
    // At t=.5, upper = Rz Rx takes +X to +Y. Lower = Rx Rz takes
    // +Y to -X, then the upper joint takes -X to -Y.
    near(play(s,clip,0.5,3),v(2.1,2,3));
    near(s.joints[0].world.translation,v(1.1,2,3));
    near(s.joints[2].world.translation,v(2.1,3,3));
    near(play(s,clip,1,3),v(2.1,6,7));
    near(play(s,clip,1.5,3),v(2.1,6,7));
    // Halfway to frame one, both joints rotate 60 degrees about
    // (1,1,1) and (1,-1,1) respectively. Their displacements sum
    // to (2,5,5)/9 after the first bone.
    near(play(s,clip,0.25,3),v(1.6+2.0/9,1+5.0/9,1.5+5.0/9));
    // Reuse the same action on a second bind pose with shorter bones.
    var other = rig::Skeleton {};
    for &j in take.joints { rig::joint(other,j.parent,j.offset*0.5); }
    near(play(other,clip,1,3),v(2.05,5,6.5));
    near(play(s,clip,-1,3),v(2.1,1,0));

    let q = spin(v(1,0,0),1.57079633);
    let convert = bvh::Space { scale:0.01,rotation:q,mirror_x:true };
    ok(bvh::load(take,s,clip,"examples/rig/reach.bvh",convert));
    near(play(s,clip,0,3),v(-2.1,0,1));
    near(play(s,clip,0.5,3),v(-2.1,-3,2));
    near(play(s,clip,1,3),v(-2.1,-7,6));
    near(s.joints[0].world.translation,v(-2.1,-6,4));
}

fn check_channels() {
    var take = bvh::Take {};
    var s = rig::Skeleton {};
    var clip = action::Clip {};
    // Compact braces, a namespaced name, two branches, CRLF and channels
    // interleaved in transform order. The root moves +Y after its Z turn.
    let src = str("HIERARCHY ROOT x:Hips{OFFSET 1 0 0 CHANNELS 2 Zrotation Xposition\r\n",
              "JOINT Hand{OFFSET 0 1 0 CHANNELS 1 Xrotation End Site{OFFSET 0 1 0}}",
              "JOINT Hat{OFFSET 0 0 1 CHANNELS 0}}\r\nMOTION\r\nFrames :1\r\nFrame Time:0.1\r\n90 3 90");
    ok(bvh::parse(take,s,clip,src[..]));
    assert(take.joints.len == 4 && take.joints[3].parent == 0);
    assert(take.joints[0].name[..] == "x:Hips" && take.last_time == 0);
    near(play(s,clip,0,0),v(1,3,0));
    near(s.joints[2].world.translation,v(0,3,1));
    near(s.joints[3].world.translation,v(1,3,1));
}

fn check_errors() {
    var take = bvh::Take {};
    var s = rig::Skeleton {};
    var clip = action::Clip {};
    ok(bvh::load(take,s,clip,"examples/rig/reach.bvh",bvh::Space { scale:0.01 }));
    let tip = play(s,clip,0.5,3);
    let malformed = bvh::parse(take,s,clip,"HIERARCHY\nROOT Hip {\n  CHANNELS 0\n}");
    assert(malformed.message.len > 0 && malformed.line == 3 && malformed.column == 3);
    let header = "HIERARCHY ROOT H {OFFSET 0 0 0 CHANNELS 2 Xposition Yrotation}\nMOTION\nFrames: 2\n";
    let bad_time = str(header,"Frame Time: 0\n1 2\n3 4");
    let time = bvh::parse(take,s,clip,bad_time[..]);
    assert(time.message.len > 0 && time.line == 4 && time.column == 13);
    let truncated = str(header,"Frame Time: 0.5\n1 2\n3");
    let short = bvh::parse(take,s,clip,truncated[..]);
    assert(short.message.len > 0 && short.line == 6 && short.column == 2);
    // The short-input guard should also report where motion data runs out.
    let missing = str(header,"Frame Time: 0.5\r\n1");
    let eof = bvh::parse(take,s,clip,missing[..]);
    assert(eof.message.len > 0 && eof.line == 5 && eof.column == 2);
    for text in ["HIERARCHY ROOT H {OFFSET 0 0 0 CHANNELS 2 Xposition Xposition}",
                 "HIERARCHY ROOT H {OFFSET 0 0 0 CHANNELS 1 Wrotation}",
                 "HIERARCHY ROOT H {OFFSET 0 0 0 CHANNELS 0 End Site { OFFSET 0 0 0 ",
                 "HIERARCHY ROOT H{OFFSET 0 0 0 CHANNELS 1 Xposition} MOTION Frames: 0 Frame Time: 0.5",
                 "HIERARCHY ROOT H{OFFSET 0 0 0 CHANNELS 1 Xposition} MOTION Frames: 8000000 Frame Time: 0.1"] {
        let d = bvh::parse(take,s,clip,text);
        assert(d.message.len > 0 && d.line > 0 && d.column > 0);
    }
    for tail in ["1 2\n3 4 5","1 2\n3 -","1 2 3 4","1\n3 4","1 2\n3 1e100"] {
        let src = str(header,"Frame Time: 0.5\n",tail);
        assert(bvh::parse(take,s,clip,src[..]).message.len > 0);
    }
    assert(bvh::load(take,s,clip,"absent.bvh").message.len > 0);
    assert(bvh::parse(take,s,clip,"",bvh::Space { scale:0 }).message.len > 0);
    assert(take.frames == 3 && clip.keys.len == 9 && s.joints.len == 4);
    assert(s.joints[3].world.translation == tip);
    near(play(s,clip,0.25,3),v(1.6+2.0/9,1+5.0/9,1.5+5.0/9));
}

fn main() {
    check_reach();
    check_channels();
    check_errors();
    print("BVH motion tests passed");
}
