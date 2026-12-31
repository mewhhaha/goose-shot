import shot from "../src";

fn ok(d: poses::Diagnostic) {
    if d.message.len > 0 { print(d.message," pose ",d.pose," ",d.name[..]); }
    assert(d.message.len == 0);
}

fn close(a: f32, b: f32, tolerance: f32 = 1e-4) {
    if abs(a-b) > tolerance { print(a," is not ",b); }
    assert(abs(a-b) <= tolerance);
}

let NAMES = ["Pelvis","Chest","Head","HipL","KneeL","FootL","HipR","KneeR","FootR",
             "ShoulderL","ElbowL","HandL","ShoulderR","ElbowR","HandR"];

fn rejects(sheet: poses::Sheet&, text: const u8[:], message: const u8[:], pose: i64, name: const u8[:] = "") {
    let count = sheet.keys.len;
    let d = poses::read(sheet,text,NAMES);
    if d.message != message || d.pose != pose || d.name[..] != name { print(d.message," ",d.pose," ",d.name[..]); }
    assert(d.message == message && d.pose == pose && d.name[..] == name);
    assert(sheet.keys.len == count);
}

fn value(sheet: const poses::Sheet&, frame: f32) -> float3 {
    let p,_ = poses::at_time(sheet,sheet.tracks[0],frame/30);
    p
}

fn check_reader() {
    var sheet = poses::Sheet {};
    ok(poses::read(sheet,"{\"version\":1,\"poses\":[{\"at\":0,\"turn\":{\"Head\":[10,0,0]}}]}",NAMES));
    assert(sheet.keys.len == 1 && sheet.joints == 15);
    // A joint left out of the first pose starts at rest.
    ok(poses::read(sheet,"{\"version\":1,\"poses\":[{\"at\":0},{\"at\":10,\"turn\":{\"Head\":[10,0,0]}}]}",NAMES));
    close(value(sheet,0).x,0);
    close(value(sheet,5).x,5);
    rejects(sheet,"[]","a pose sheet must be one valid JSON object",-1);
    rejects(sheet,"{\"version\":2,\"poses\":[{\"at\":0}]}","expected \"version\": 1",-1);
    rejects(sheet,"{\"version\":1,\"pose\":[]}","unknown sheet field",-1,"pose");
    rejects(sheet,"{\"version\":1,\"poses\":[]}","poses must list at least one pose",-1);
    rejects(sheet,"{\"version\":1,\"plant\":[\"Foot\"],\"poses\":[{\"at\":0}]}","unknown joint in plant",-1,"Foot");
    rejects(sheet,"{\"version\":1,\"poses\":[{\"at\":0},{\"at\":9,\"turn\":{\"Elbow\":[1,2,3]}}]}","unknown joint",1,"Elbow");
    rejects(sheet,"{\"version\":1,\"poses\":[{\"at\":0,\"turn\":{\"Head\":[1,2]}}]}","expected three finite numbers",0,"Head");
    rejects(sheet,"{\"version\":1,\"poses\":[{\"at\":0,\"turn\":{\"Head\":null}}]}","expected three finite numbers",0,"Head");
    rejects(sheet,"{\"version\":1,\"poses\":[{\"at\":4},{\"at\":4}]}","poses need increasing frame numbers",1);
    rejects(sheet,"{\"version\":1,\"poses\":[{\"at\":0,\"mirror\":\"step\"}]}","copy and mirror need the name of an earlier pose",0,"step");
    rejects(sheet,"{\"version\":1,\"poses\":[{\"at\":0,\"blend\":\"fast\"}]}","blend must be flow, hold, linear, smooth, in or out",0,"fast");
    rejects(sheet,"{\"version\":1,\"loop\":true,\"poses\":[{\"at\":0,\"turn\":{\"Head\":[1,0,0]}},{\"at\":9,\"turn\":{\"Head\":[2,0,0]}}]}",
            "the first and last pose of a loop must match",1,"Head");
}

fn check_curves() {
    var sheet = poses::Sheet {};
    ok(poses::read(sheet,"{\"version\":1,\"poses\":[{\"at\":0,\"turn\":{\"Head\":[0,0,0]}},{\"at\":10,\"turn\":{\"Head\":[10,30,0]}},{\"at\":20,\"turn\":{\"Head\":[40,0,0]}},{\"at\":30,\"turn\":{\"Head\":[40,0,0]},\"blend\":\"hold\"},{\"at\":40,\"turn\":{\"Head\":[0,0,0]}}]}",NAMES));
    for x,i in [0,10,40,40] { close(value(sheet,10*i).x,x); }
    // X keeps moving through the breakdown at frame 10. Y peaks there.
    assert(value(sheet,10.5).x-value(sheet,9.5).x > 1);
    assert(abs(value(sheet,10.5).y-value(sheet,9.5).y) < 0.1);
    var before: f32 = 0;
    for i in 1..81 {
        let p = value(sheet,0.25*i);
        assert(p.x >= before && p.x <= 40.0001 && p.y >= 0 && p.y <= 30.0001);
        before = p.x;
    }
    close(value(sheet,39.9).x,40);
    close(value(sheet,40).x,0);
    close(value(sheet,99).x,0);

    // A loop has no pause or jump at the seam, before zero or after many turns.
    ok(poses::read(sheet,"{\"version\":1,\"loop\":true,\"length\":40,\"poses\":[{\"at\":5,\"name\":\"a\",\"turn\":{\"HipL\":[-30,4,2],\"HipR\":[30,0,0]}},{\"at\":25,\"mirror\":\"a\"}]}",NAMES));
    assert(sheet.tracks.len == 2);
    let l,_ = poses::at_time(sheet,sheet.tracks[0],25/30.0);
    let r,_ = poses::at_time(sheet,sheet.tracks[1],25/30.0);
    assert(l == v(30,0,0) && r == v(-30,-4,-2));
    for x in [0,17,40] {
        close(value(sheet,x).x,value(sheet,x+80).x,1e-3);
        close(value(sheet,x).x,value(sheet,x-40).x,1e-3);
        let left = value(sheet,x)-value(sheet,x-0.02);
        let right = value(sheet,x+0.02)-value(sheet,x);
        close(left.x,right.x,2e-3);
    }
}

fn check_biped() {
    var actor = rig::Skeleton {};
    let ids,err = body::build(actor,body::adult());
    assert(err == "");
    var sheet = poses::Sheet {};
    ok(poses::read(sheet,"{\"version\":1,\"plant\":[\"FootL\",\"FootR\"],\"poses\":[{\"at\":0,\"move\":{\"Pelvis\":[0,0,0]},\"reach\":{\"HandR\":null}},{\"at\":10,\"move\":{\"Pelvis\":[0,-0.25,-0.1]},\"turn\":{\"Pelvis\":[12,20,0]},\"reach\":{\"HandR\":[0.3,1.2,0.35]}},{\"at\":20,\"reach\":{\"HandR\":null}}]}",NAMES));
    let foot = actor.joints[ids.foot_l].world;
    let hand = actor.joints[ids.paw].world.translation;
    for i in 41 {
        rig::reset(actor);
        let r = poses::apply(actor,sheet,i/60.0);
        assert(r.message == "" && r.residual < 1e-5);
        close(distance(actor.joints[ids.foot_l].world.translation,foot.translation),0,1e-5);
        close(abs(dot(actor.joints[ids.foot_l].world.rotation,foot.rotation)),1,1e-5);
    }
    rig::reset(actor);
    assert(poses::apply(actor,sheet,10/30.0).message == "");
    close(distance(actor.joints[ids.paw].world.translation,v(0.3,1.2,0.35)),0,1e-5);
    // Both knees point forward and the elbow hangs below a raised arm.
    for knee in [ids.knee_l,ids.knee_r] {
        assert(actor.joints[knee].world.translation.z > actor.joints[ids.foot_l].world.translation.z+0.1);
    }
    let elbow = actor.joints[ids.elbow_r].world.translation;
    let shoulder = actor.joints[ids.shoulder_r].world.translation;
    let chord = v(0.3,1.2,0.35)-shoulder;
    let out = elbow-shoulder-chord*(dot(elbow-shoulder,chord)/length_sq(chord));
    assert(out.y < 0);
    // An impossible goal reports its distance.
    ok(poses::read(sheet,"{\"version\":1,\"poses\":[{\"at\":0,\"reach\":{\"HandR\":[3,1,0]}}]}",NAMES));
    rig::reset(actor);
    let far = poses::apply(actor,sheet,0);
    assert(far.joint == ids.paw && far.residual > 2);
    assert(hand.y < 1);
    var short = rig::Skeleton {};
    rig::joint(short,-1,float3_0);
    assert(poses::apply(short,sheet,0).message != "");
}

fn check_animals() {
    for shape in [quad::cat(),quad::dog(),quad::horse()] {
        var actor = rig::Skeleton {};
        let ids,err = quad::build(actor,shape);
        assert(err == "");
        let names = quad::labels(shape);
        var sheet = poses::Sheet {};
        // Drop the chest with all four feet planted.
        ok(poses::read(sheet,"{\"version\":1,\"plant\":[\"ForeL\",\"ForeR\",\"HindL\",\"HindR\"],\"poses\":[{\"at\":0,\"turn\":{\"Pelvis\":[0,0,0],\"Neck\":[0,0,0]}},{\"at\":15,\"turn\":{\"Pelvis\":[9,0,0],\"Neck\":[-20,25,0]}}]}",names));
        var start: float3[4] = [float3_0;4];
        for limb,i in ids.legs { start[i] = actor.joints[limb.foot].world.translation; }
        let chest = actor.joints[ids.chest].world.translation.y;
        for i in 31 {
            rig::reset(actor);
            let r = poses::apply_quad(actor,ids,shape,sheet,i/60.0);
            assert(r.message == "" && r.residual < 1e-5*shape.fore.height);
            for limb,k in ids.legs { close(distance(actor.joints[limb.foot].world.translation,start[k]),0,2e-5*shape.fore.height); }
        }
        assert(actor.joints[ids.chest].world.translation.y < chest-0.05*shape.fore.height);

        // Turn the head over a gait. The feet follow the gait exactly.
        ok(poses::read(sheet,"{\"version\":1,\"plant\":[\"ForeL\",\"ForeR\",\"HindL\",\"HindR\"],\"poses\":[{\"at\":0,\"turn\":{\"Head\":[0,40,0]}}]}",names));
        let motion = gait::walk(shape);
        for i in 40 {
            var plain = rig::Skeleton {};
            let _,problem = quad::build(plain,shape);
            assert(problem == "");
            gait::pose(plain,ids,shape,i/30.0,motion);
            rig::reset(actor);
            let report = gait::pose(actor,ids,shape,i/30.0,motion);
            var ratios: f32[4] = [0;4];
            for k in 4 { ratios[k] = gait::swing_leg(shape,k,report.feet[k]).ratio; }
            let r = poses::apply_quad(actor,ids,shape,sheet,i/30.0,ratios);
            assert(r.message == "");
            for j,k in actor.joints {
                let same = plain.joints[k].world;
                close(distance(j.world.translation,same.translation),0,1e-4*shape.fore.height);
                if k != ids.head { close(abs(dot(j.world.rotation,same.rotation)),1,1e-4); }
            }
            let bend = abs(dot(actor.joints[ids.head].world.rotation,plain.joints[ids.head].world.rotation));
            close(bend,0.9396926,1e-3);
        }
    }
}

// Angle between two links of a leg in degrees, zero when they line up.
fn bent(actor: const rig::Skeleton&, a: i64, b: i64, c: i64) -> f32 {
    let p = actor.joints[a].world.translation;
    let q = actor.joints[b].world.translation;
    let r = actor.joints[c].world.translation;
    let u = normalize(q-p);
    let w = normalize(r-q);
    trig::atan2(length(cross(u,w)),dot(u,w))*(180/PI) as f32
}

// Dogs and cats bow on straight wrists with the paws far in front. Folding
// every link of the foreleg holds the forearm in the air above a hoof.
fn check_bow() {
    for shape in [quad::cat(),quad::dog()] {
        let h = shape.fore.height;
        var actor = rig::Skeleton {};
        let ids,err = quad::build(actor,shape);
        assert(err == "");
        let limb = ids.legs[0];
        let stand = bent(actor,limb.bend,limb.ankle,limb.foot);
        var sheet = poses::Sheet {};
        sheet.scale = h;
        ok(poses::read(sheet,"{\"version\":1,\"plant\":[\"ForeL\",\"ForeR\",\"HindL\",\"HindR\"],\"poses\":[{\"at\":0},{\"at\":30,\"move\":{\"Pelvis\":[0,0.03,-0.05],\"ForeL\":[0,0,0.54],\"ForeR\":[0,0,0.54]},\"turn\":{\"Pelvis\":[18,0,0],\"Spine\":[7,0,0]}},{\"at\":60,\"move\":{\"ForeL\":[0,0.15,0.2]}},{\"at\":90,\"move\":{\"ForeL\":[0,0,0]}}]}",quad::labels(shape)));
        var before: f32 = stand;
        for i in 181 {
            rig::reset(actor);
            let r = poses::apply_quad(actor,ids,shape,sheet,i/60.0);
            assert(r.message == "" && r.residual < 1e-4*h);
            let wrist = bent(actor,limb.bend,limb.ankle,limb.foot);
            if i == 0 { close(wrist,stand,0.01); }
            assert(abs(wrist-before) < 6);
            before = wrist;
            if i == 60 {
                assert(wrist < 2);
                let elbow = actor.joints[limb.bend].world.translation;
                let paw = actor.joints[limb.foot].world.translation;
                assert(elbow.y > paw.y && elbow.y < 0.4*h && paw.z-elbow.z > 0.55*h);
            }
            // A lifted paw hangs from a bent wrist.
            if i == 120 { assert(wrist > 20); }
        }
        // Paws that stay under a sinking chest still reach the ground.
        ok(poses::read(sheet,"{\"version\":1,\"plant\":[\"ForeL\",\"ForeR\",\"HindL\",\"HindR\"],\"poses\":[{\"at\":0},{\"at\":30,\"turn\":{\"Pelvis\":[21,0,0],\"Spine\":[12,0,0]}}]}",quad::labels(shape)));
        for i in 61 {
            rig::reset(actor);
            let r = poses::apply_quad(actor,ids,shape,sheet,i/60.0);
            assert(r.message == "" && r.residual < 1e-4*h);
            let wrist = bent(actor,limb.bend,limb.ankle,limb.foot);
            assert(abs(wrist-before) < 6 || i == 0);
            before = wrist;
        }
    }
}

fn main() {
    check_bow();
    check_reader();
    check_curves();
    check_biped();
    check_animals();
    print("Pose sheets, planted feet, reaches, loops and gait layers passed");
}
