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
    postmark::greeting(both,postmark::salute(0.95,postmark::Effort {}));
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
    var previous = float3_0;
    var velocity = float3_0;
    var bend: f32[2] = [0;2];
    var start = rig::Skeleton {};
    postmark::perform(start,line,0,tall);
    // Six half-second stances. Include liftoff and the next heel strike.
    for i in 361 {
        let t: f32 = i*1.0/120;
        let take = postmark::perform(actor,line,t,tall);
        let pelvis = actor.joints[0].world.translation;
        assert(abs(pelvis.z-(-0.81+t*0.54)) < 0.000002);
        let chest = actor.joints[1].world;
        let paw = actor.joints[postmark::PAW].world.translation;
        let delta = paw-previous;
        if i > 0 { assert(length(delta)*120 < 3.2); }
        if i > 1 { assert(length(delta-velocity)*14400 < 36); }
        velocity = delta;
        previous = paw;
        assert(take.deflection == 0);
        if i == 360 {
            for joint,id in actor.joints {
                var next_pass = start.joints[id].world;
                next_pass.translation.z += 1.62;
                same(next_pass,joint.world);
            }
        }
        let grip = rig::Pose { v(-0.217,0.105,0.242),postmark::z(0.095) };
        same(actor.joints[13].world,rig::combine(chest,grip));
        assert(take.residual < 0.000002);
        for side in 2 {
            // No knee snap at heel strike, even on the compact build.
            let q = actor.joints[6+side*3].delta.rotation;
            let angle = 2*trig::atan2(q.x,q.w);
            assert(angle > 0.32 && angle < 1.45);
            if i > 0 { assert(abs(angle-bend[side])*120 < 8); }
            bend[side] = angle;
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

fn effort(line: const viseme::Performance&) {
    let impact = postmark::Effort { impact:0.72 };
    let weak = postmark::Effort { strength:0.55,load:0.22,impact:0.72 };
    let strong = postmark::Effort { strength:1.55,load:0.22,impact:0.72 };
    let up = postmark::Effort { strength:0.2,impact:-1 };
    var base = rig::Skeleton {};
    var hit = rig::Skeleton {};
    var saved = rig::Skeleton {};
    postmark::perform(saved,line,1.35,0,1,true,true,impact);
    for e in [impact,weak,strong,up] {
        var avoided: f32 = 0;
        for i in 181 {
            let t: f32 = i*1.0/60;
            postmark::perform(base,line,t);
            let take = postmark::perform(hit,line,t,0,1,true,true,e);
            let stroke = take.stroke;
            assert(stroke.shoulder >= 0.17 && stroke.shoulder <= 1.95);
            assert(stroke.elbow >= 0.08 && stroke.elbow <= 1.59);
            assert(abs(stroke.shoulder_torque) <= 3.2*e.strength);
            assert(abs(stroke.elbow_torque) <= 1.25*e.strength);
            assert(take.activation >= 0 && take.activation <= 1);
            same(hit.joints[7].world,base.joints[7].world);
            same(hit.joints[10].world,base.joints[10].world);
            let grip = rig::Pose { v(-0.217,0.105,0.242),postmark::z(0.095) };
            same(hit.joints[13].world,rig::combine(hit.joints[1].world,grip));
            let paw = hit.joints[postmark::PAW].world;
            // Check every probe, then verify the clearance correction
            // also kept the final shoulder inside its bind-relative cone.
            let head = hit.joints[postmark::HEAD].world.translation;
            let down = v(0,-1,0);
            let dir = rotate(paw.rotation,down);
            assert(distance(paw.translation,head) >= 0.39199);
            assert(distance(paw.translation+dir*0.046,head) >= 0.40699);
            assert(distance(paw.translation+dir*0.1,head) >= 0.39599);
            let q = hit.joints[postmark::PAW-2].delta.rotation;
            assert(dot(rotate(q,down),down) >= trig::cos(0.94 as f32)-0.00001);
            assert(2*trig::atan2(abs(q.y),abs(q.w)) <= 0.23001);
            avoided = max(avoided,take.deflection);
            if e.strength == 1 {
                let displacement = distance(paw.translation,base.joints[postmark::PAW].world.translation);
                if t < e.hit_time { assert(displacement < 0.000002); }
                if i == 80 {
                    assert(displacement > 0.20 && displacement < 0.25);
                    assert(take.activation > 0.9);
                    assert(abs(postmark::recoil(t,e)) > 0.04);
                }
                if i == 81 { for j in hit.joints.len { same(hit.joints[j].world,saved.joints[j].world); } }
                if i == 103 { assert(displacement < 0.001); }
            }
            if i == 86 && e.load > 0 {
                let height = paw.translation.y-hit.joints[1].world.translation.y;
                if e.strength < 1 { assert(height < 0.24); }
                else { assert(height > 0.38); }
            }
        }
        if e.impact < 0 { assert(avoided > 0.35); }
    }
    postmark::perform(hit,line,1.35,0,0,true,true,impact);
    postmark::perform(base,line,1.35,0,0);
    for i in hit.joints.len { same(hit.joints[i].world,base.joints[i].world); }
}

fn folds(s: const Scene&) {
    assert(s.attachments.len == 6);
    for a in s.attachments {
        let mesh = s.meshes[a.mesh];
        for tri in s.faces[mesh.first_face..mesh.first_face+mesh.face_count] {
            let p = s.positions[tri.x];
            let area = cross(s.positions[tri.y]-p,s.positions[tri.z]-p);
            let normal = s.normals[tri.x]+s.normals[tri.y]+s.normals[tri.z];
            assert(dot(area,normal) > 0);
        }
    }
}

fn shot_at(line: const viseme::Performance&, t: f32, mail: bool, talk: bool,
           shape: i64, amount: f32, angle: f32) {
    var actor = rig::Skeleton {};
    let take = postmark::perform(actor,line,t,0,1,mail,talk);
    for value,i in take.shapes { assert(abs(value-(if i == shape { amount } else { 0 })) < 0.00001); }
    same(actor.joints[3].delta,rig::Pose { rotation:postmark::x(angle) });
    var s = Scene {};
    postmark::character(s,actor,postmark::proportions(0),take,mail);
    folds(s);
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
    effort(line);
    // Without the greeting, the full backswing rolls the rear seam
    // under the arm. Check the three frames around the deepest bend.
    for tall in [0 as f32,1] {
        for frame in 31..34 {
            var actor = rig::Skeleton {};
            let take = postmark::perform(actor,line,(frame as f32)/60,tall,0);
            var s = Scene {};
            postmark::character(s,actor,postmark::proportions(tall),take,true);
            folds(s);
        }
    }
    // The full reach of the free sleeve and the forward ankle bend
    // exercise small triangles that can fold only on the taller build.
    for frame in [2,11,45,79,141] {
        var actor = rig::Skeleton {};
        let take = postmark::perform(actor,line,(frame as f32)/60,1,1,false,true,postmark::Effort { impact:-1 });
        var s = Scene {};
        postmark::character(s,actor,postmark::proportions(1),take,false);
        folds(s);
    }
    shot_at(line,1.65,true,true,3,1,0.17);
    shot_at(line,0.35,true,true,0,1,0);
    shot_at(line,0.55,true,true,1,0.93,0.23*0.93);
    shot_at(line,0.72,false,true,2,0.86,0.095*0.86);
    shot_at(line,0.875,true,true,-1,0,0);
    shot_at(line,1.65,true,false,-1,0,0);
    shot_at(line,1.65,false,true,3,1,0.17);
}
