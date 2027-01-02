// Fit skeletons to models whose joints are known, walk them and check
// every refusal that a user can run into.
import shot from "../src";

fn say(message: const u8[:]) { if message != "" { abort(message); } }

fn limb(s: Scene&, a: float3, b: float3, ra: f32, rb: f32) {
    var rings: SweepPoint[>..] = [];
    for k in 9 { let t: f32 = k/8.0; rings.push(SweepPoint { lerp(a,b,t),lerp(ra,rb,t) }); }
    var mesh = Mesh {};
    sweep(mesh,rings,18,true);
    instance(s,add_mesh(s,mesh),Transform {},Material {});
}

// A person of overlapping capsules around a body::build skeleton.
fn figure(s: Scene&, joints: rig::Skeleton&, shape: body::Shape, front: f32 = 1) -> body::Ids {
    let ids,err = body::build(joints,shape);
    say(err);
    var p: float3[>..] = [];
    for &j in joints.joints { p.push(j.world.translation); }
    let h: f32 = shape.pelvis.y/0.53;
    limb(s,p[ids.pelvis]-v(0,0.03*h,0),p[ids.head]-v(0,0.07*h,0),0.07*h,0.085*h);
    limb(s,p[ids.head]-v(0,0.09*h,0),p[ids.head]+v(0,0.02*h,0),0.028*h,0.028*h);
    limb(s,p[ids.head]+v(0,0.01*h,0),p[ids.head]+v(0,0.12*h,0),0.05*h,0.05*h);
    limb(s,p[ids.shoulder_l],p[ids.shoulder_r],0.036*h,0.036*h);
    for side in 2 {
        let hip = if side == 0 { ids.hip_l } else { ids.hip_r };
        let arm = if side == 0 { ids.shoulder_l } else { ids.shoulder_r };
        limb(s,p[hip],p[hip+1],0.046*h,0.036*h);
        limb(s,p[hip+1],p[hip+2]-v(0,0.02*h,0),0.036*h,0.025*h);
        limb(s,p[hip+2]+v(0,-0.02*h,-0.02*h*front),p[hip+2]+v(0,-0.02*h,0.08*h*front),0.02*h,0.02*h);
        limb(s,p[arm]+(p[arm]-p[arm+1])*0.16,p[arm+1],0.03*h,0.024*h);
        limb(s,p[arm+1],p[arm+2]+(p[arm+2]-p[arm+1])*0.35,0.024*h,0.018*h);
    }
    ids
}

fn worst(fitted: const rig::Skeleton&, truth: const rig::Skeleton&, tall: f32, count: i64, skip: const i64[:]) -> f32 {
    var most: f32 = 0;
    for i in count {
        var use = true;
        for k in skip { if k == i { use = false; } }
        let d = distance(fitted.joints[i].world.translation,truth.joints[i].world.translation)/tall;
        if use { most = max(most,d); }
    }
    most
}

// Skin weights must be whole, and planted feet must stay on their marks.
fn check_steps(s: Scene&, actor: rig::Skeleton&, fit: const stance::Fit&, gait: stance::Gait) {
    let act,err = stance::plan(actor,fit,gait);
    say(err);
    var home: float3[4] = [float3_0;4];
    var down: bool[4] = [false;4];
    let person = fit.kind == stance::Kind.Person;
    let feet = if person { [fit.person_ids.foot_l,fit.person_ids.foot_r,-1,-1] } else { [12 as i32,16,20,24] };
    for k in 60 {
        let r = stance::perform(actor,fit,act,act.period*k/30.0);
        say(r.message);
        assert(r.miss < 0.002*fit.tall);
        for id,i in feet {
            if id < 0 { continue; }
            let at = actor.joints[id].world.translation;
            if gait != stance::Gait.Gallop && r.planted[i] && down[i] { assert(distance(at,home[i]) < 0.002*fit.tall); }
            if r.planted[i] && !down[i] { home[i] = at; }
            down[i] = r.planted[i];
        }
    }
    // Seeking is independent of history, and a cycle closes.
    let start = stance::quiet(actor,fit,act,act.period/40);
    let a = stance::perform(actor,fit,act,start);
    var first = rig::Skeleton {};
    first.joints.append(actor.joints);
    let b = stance::perform(actor,fit,act,start+act.period);
    assert(abs(b.travel-a.travel-act.stride) < 1e-4*fit.tall);
    for &j,i in actor.joints {
        let d = j.world.translation-first.joints[i].world.translation-v(0,0,act.stride);
        assert(length(d) < 1e-3*fit.tall);
    }
}

fn check_weights(s: const Scene&) {
    assert(s.palettes.len == 1 && s.attachments.len == s.instances.len);
    for &b in s.bind_vertices {
        var sum: f32 = 0;
        for link in b.weights.links { sum += link.weight; }
        assert(abs(sum-1) < 1e-4);
    }
}

fn check_people() {
    for spread in [0.2 as f32,0.75,1.5] {
        var s = Scene {};
        var truth = rig::Skeleton {};
        var shape = body::adult(1.7,v(0.4,0.3,-0.2));
        shape.arm_spread = spread;
        figure(s,truth,shape);
        let parts = s.instances.len;
        // A glTF can have additional meshes in another scene. Give the
        // active first placement and an unplaced copy separate frames.
        var offstage = Mesh {};
        say(extract_mesh(offstage,s,s.instances[0]));
        let hidden = add_mesh(s,offstage);
        for id in [s.instances[0].mesh,hidden] {
            s.tangent_streams.push(TangentStream { id,s.tangents.len });
            for n in offstage.normals {
                s.tangents.push(asset::orthogonal_tangent(v(1,0,0),n,-1));
            }
        }
        s.instances[0].tangent = 0;
        let direction = xyz(s.tangents[0]);
        var actor = rig::Skeleton {};
        var fit = stance::Fit {};
        say(stance::bind(s,actor,fit));
        assert(fit.kind == stance::Kind.Person && s.instances.len == parts);
        say(asset::check_scene(s));
        assert(s.tangent_streams.len == 1 && s.tangents.len == offstage.positions.len);
        assert(s.instances[0].tangent == 0 && s.instances[1].tangent == -1);
        assert(s.tangents[0].w == -1 && distance(direction,xyz(s.tangents[0])) < 1e-6);
        let off = worst(actor,truth,1.7,truth.joints.len,[]);
        print("person ",spread," worst joint ",100*off,"% of height");
        assert(off < 0.03);
        check_weights(s);
        check_steps(s,actor,fit,stance::Gait.Walk);
        let run,err = stance::plan(actor,fit,stance::Gait.Gallop);
        assert(err == "a person can only walk for now");
    }
}

fn refuse(s: Scene&, expected: const u8[:]) {
    var actor = rig::Skeleton {};
    var fit = stance::Fit {};
    let count = s.instances.len;
    let message = stance::bind(s,actor,fit);
    if message != expected { print("got: ",message); }
    assert(message == expected && s.instances.len == count && s.nodes.len == 0 && actor.joints.len == 0);
}

fn table(s: Scene&, across: i64, along: i64) {
    limb(s,v(-0.5,0.62,0),v(0.5,0.62,0),0.12,0.12);
    for x in across { for z in along {
        limb(s,v(0.4*(x-0.5*(across-1)),0.6,0.3*(z-0.5*(along-1))),
             v(0.4*(x-0.5*(across-1)),0,0.3*(z-0.5*(along-1))),0.05,0.05);
    } }
    for z in along { limb(s,v(-0.4,0.62,0.3*(z-0.5*(along-1))),v(0.4,0.62,0.3*(z-0.5*(along-1))),0.08,0.08); }
}

fn check_refusals() {
    var empty = Scene {};
    refuse(empty,"the model has no surface");
    var cube = Scene {};
    var mesh = Mesh {};
    box(mesh,v(1,1,1));
    instance(cube,add_mesh(cube,mesh),Transform {},Material {});
    refuse(cube,"found one foot on the floor. Stand the legs apart, for two or four separate feet");
    var insect = Scene {};
    table(insect,3,2);
    refuse(insect,"found more than four feet on the floor. Only people and four-legged animals can be rigged");
    var stool = Scene {};
    table(stool,3,1);
    refuse(stool,"found three feet on the floor. Put every foot down, for two or four separate feet");
    var open = Scene {};
    var sheet = Mesh {};
    plane(sheet,1,1);
    instance(open,add_mesh(open,sheet),Transform { rotation:spin(v(1,0,0),1.2) },Material {});
    refuse(open,"the model needs closed surfaces, close its holes first");
    var bird = Scene {};
    limb(bird,v(0,0.5,-0.2),v(0,0.6,0.2),0.14,0.12);
    limb(bird,v(0,0.6,0.2),v(0,0.9,0.3),0.06,0.06);
    for x in [-0.08 as f32,0.08] { limb(bird,v(x,0.5,0),v(x,0,0),0.03,0.04); }
    refuse(bird,"found no arms. Hold them away from the body");
    var back = Scene {};
    var joints = rig::Skeleton {};
    var shape = body::adult();
    shape.arm_spread = 0.3;
    figure(back,joints,shape,-1);
    refuse(back,"the model faces away, add --turn 180");
}

fn check_walk_limits() {
    var s = rig::Skeleton {};
    var shape = body::adult();
    shape.arm_spread = 0.1;
    let ids,err = body::build(s,shape);
    say(err);
    let walk = body::walk(shape,body::Sole { 0.07,0.18,0.05 });
    assert(walk.stride > 1.1*(shape.thigh+shape.shin) && walk.drop < 0.051*(shape.thigh+shape.shin));
    for time in [-1 as f32,NAN,1e9] { assert(body::pose(s,ids,shape,time,walk).message != ""); }
    var bad = walk;
    bad.duty = 0.4;
    assert(body::pose(s,ids,shape,0,bad).message == "invalid walk or time");
    assert(body::pose(s,body::Ids {},shape,0,walk).message == "walk needs the biped it was built for");
    for &j in s.joints { assert(j.delta == (rig::Pose {})); }
    // The sole never dips below the floor, even while the foot rolls.
    for k in 200 {
        let r = body::pose(s,ids,shape,walk.period*k/100.0,walk);
        assert(r.message == "" && !r.limited);
        for foot in r.feet {
            for z in [-walk.sole.heel,0.7*walk.sole.toe] {
                let p = foot.target+rotate(foot.rotation,v(0,-walk.sole.height,z));
                assert(p.y > 0.04*1.75-0.07-0.002);
            }
        }
    }
}

fn main() {
    check_walk_limits();
    check_refusals();
    check_people();
    print("stance, binding and first steps passed");
}
