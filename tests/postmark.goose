import shot from "../src";
import postmark_model from "../studies";

fn same(a: rig::Pose, b: rig::Pose) {
    assert(distance(a.translation,b.translation) < 0.000002);
    assert(abs(abs(dot(a.rotation,b.rotation))-1) < 0.000002);
}

// Test the mask before the grip solve has a chance to hide a stray key.
fn layers() {
    var walk = rig::Skeleton {};
    var wave = rig::Skeleton {};
    postmark::skeleton(walk,postmark::proportions(0));
    postmark::skeleton(wave,postmark::proportions(0));
    var both = action::Clip {};
    postmark::greeting(both);
    var full = action::Pose {};
    assert(action::sample(full,wave,both,0.29) == "");
    assert(action::apply(wave,full) == "");
    assert(wave.joints[13].world.translation.y > wave.joints[11].world.translation.y);
    for t in [0 as f32,0.49,0.97,1.28,2.4,3.0] {
        postmark::blend(walk,t,0);
        postmark::blend(wave,t,1);
        for i in 14 { same(walk.joints[i].world,wave.joints[i].world); }
        let d = distance(walk.joints[16].world.translation,wave.joints[16].world.translation);
        if t == 0 || t == 3 { assert(d < 0.000001); }
        else { assert(d > 0.1); }
    }
}

fn contacts(line: const viseme::Performance&, tall: f32) {
    var actor = rig::Skeleton {};
    let b = postmark::proportions(tall);
    var raw_start = float3_0;
    var drift: f32 = 0;
    var error: f32 = 0;
    var offset: f32 = 0;
    // Six half-second stances. Include liftoff and the next heel strike.
    for i in 361 {
        let t: f32 = i*1.0/120;
        let take = postmark::perform(actor,line,t,tall);
        let pelvis = actor.joints[0].world.translation;
        assert(abs(pelvis.z-(-0.81+t*0.54)) < 0.000002);
        let chest = actor.joints[1].world;
        let grip = rig::Pose { v(-0.217,0.105,0.242),postmark::z(0.095) };
        same(actor.joints[13].world,rig::combine(chest,grip));
        assert(take.residual < 0.000002);
        for side in 2 {
            let foot = actor.joints[7+side*3].world;
            let toe = foot.translation+rotate(foot.rotation,v(0,-0.07,0.1595));
            let heel = foot.translation+rotate(foot.rotation,v(0,-0.07,-0.0795));
            assert(min(toe.y,heel.y) > -0.000002);
            if i%60 == 30 && i/60%2 != side { assert(toe.y > 0.08); }
            let n = 2*floor((t-side*0.5))+side;
            if 2*t-n > 1 { continue; }
            let goal = v((2*side-1)*b.width,0.07,(n-2.5)*0.27);
            same(foot,rig::Pose { goal });
            error = max(error,distance(foot.translation,goal));
            if 2*t-n < 1 {
                if i%60 == 0 { raw_start = take.raw[side]; }
                drift = max(drift,distance(take.raw[side],raw_start));
                offset = max(offset,distance(take.raw[side],goal));
            }
        }
    }
    assert(drift > 0.005 && offset > 0.01);
    print("Postmark tall=",tall," raw travel ",drift," m, raw error ",offset," m, planted error ",error," m");
}

fn shot_at(line: const viseme::Performance&, t: f32, mail: bool, talk: bool,
           shape: i64, amount: f32, angle: f32) {
    var actor = rig::Skeleton {};
    let take = postmark::perform(actor,line,t,0,1,mail,talk);
    for value,i in take.shapes { assert(abs(value-(if i == shape { amount } else { 0 })) < 0.00001); }
    same(actor.joints[3].delta,rig::Pose { rotation:postmark::x(angle) });
    var s = Scene {};
    postmark::character(s,actor,postmark::proportions(0),take,mail);
    assert(evaluate_nodes(s) == "");
    for i in s.nodes.len { assert(find_node(s,node_name(s,i)) == i); }
    let socket = find_node(s,"MailSocket");
    if mail {
        assert(socket == find_node(s,"MailSocket",13) && socket > 0);
        let letter = find_node(s,"Letter",socket);
        assert(letter > 0 && find_node(s,"WaxSeal",letter) > 0);
    } else {
        assert(socket == -1 && find_node(s,"Paper") == -1);
        assert(actor.joints[13].world.translation.y < actor.joints[11].world.translation.y);
    }
    let plane = find_node(s,"LipPlane",3);
    assert(plane >= 0 && s.nodes[plane].local.scale == float3_1);
    for label in ["Mouth","Smile","Round","Tongue","Teeth"] {
        let contour = find_node(s,label,plane);
        assert(contour >= 0 && s.nodes[contour].local.rotation == floatq_identity);
    }
    let blink = s.nodes[find_node(s,"IrisR")].local.scale.y;
    if t == 0.875 { assert(abs(blink-0.0043) < 0.00001); }
    else { assert(abs(blink-0.043) < 0.00001); }
}

fn main() {
    var line = viseme::Performance {};
    postmark::speak(line);
    layers();
    for tall in [0 as f32,0.5,1.0] { contacts(line,tall); }
    shot_at(line,1.65,true,true,3,1,0.17);
    shot_at(line,0.35,true,true,0,1,0);
    shot_at(line,0.55,true,true,1,0.93,0.23*0.93);
    shot_at(line,0.72,false,true,2,0.86,0.095*0.86);
    shot_at(line,0.875,true,true,-1,0,0);
    shot_at(line,1.65,true,false,-1,0,0);
    shot_at(line,1.65,false,true,3,1,0.17);
}
