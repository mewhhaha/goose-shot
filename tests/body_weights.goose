import shot from "../src";
import binary;

fn part(w: rig::Weights, joint: i32) -> f32 {
    for link in w.links { if link.joint == joint { return link.weight; } }
    0
}

fn valid(w: rig::Weights, limit: i64 = 4) {
    var sum: f32 = 0;
    assert(w.links.len > 0 && w.links.len <= limit);
    for link,i in w.links {
        assert(link.weight > 0 && link.weight <= 1);
        for before in w.links[..i] { assert(link.joint != before.joint && link.weight <= before.weight); }
        sum += link.weight;
    }
    assert(abs(sum-1) < 1e-6);
}

fn transitions() {
    // Deliberately put the legs closer than the blend radius.
    for spread in [0.83 as f32,1.57079633] {
        for jaw in [false,true] {
            for tail in [false,true] {
                var s = rig::Skeleton {};
                var shape = body::adult(1.8,v(-0.2,0.15,0.37));
                shape.has_jaw = jaw;
                shape.has_tail = tail;
                shape.width = 0.035;
                shape.arm_spread = spread;
                let id,err = body::build(s,shape);
                assert(err == "");
                var points = Mesh {};
                for joint in [id.elbow_l,id.elbow_r,id.knee_l,id.knee_r] {
                    let bend = s.joints[joint].world;
                    for k in -10..11 {
                        // Off-axis samples through a cylinder including the bend plane.
                        points.positions.push(bend.translation+rotate(bend.rotation,v(0,-k*0.016,0.022)));
                    }
                }
                for joint in [id.head,id.jaw,id.tail,id.pelvis] {
                    if joint >= 0 { points.positions.push(s.joints[joint].world.translation); }
                }
                var data = weights::Binding {};
                assert(weights::biped(data,s,id,points) == "" && data.unmapped == 0 && data.warnings == 0);
                for i in 4 {
                    let joint = [id.elbow_l,id.elbow_r,id.knee_l,id.knee_r][i];
                    let parent = s.joints[joint].parent;
                    var previous: f32 = 0;
                    for k in 21 {
                        let w = data.weights[i*21+k];
                        valid(w,2);
                        let t = part(w,joint);
                        assert(abs(t+part(w,parent)-1) < 1e-6 && t >= previous && t-previous < 0.30);
                        if k == 0 { assert(t == 0); }
                        if k == 10 { assert(abs(t-0.5) < 1e-5); }
                        if i%2 == 1 {
                            let other = if i == 1 { id.elbow_l } else { id.knee_l };
                            assert(abs(part(data.weights[(i-1)*21+k],other)-t) < 1e-5);
                        }
                        previous = t;
                    }
                    assert(previous == 1);
                }
                for w in data.weights[84..] { valid(w); }
                if jaw { assert(part(data.weights[85],id.jaw) > 0.5); }
                if tail { assert(part(data.weights[data.weights.len-2],id.tail) > 0.5); }
                // An evaluated pose, a pending delta and an appended helper do not change the result.
                s.joints[id.elbow_l].delta.rotation = spin(v(0,0,1),1.2);
                rig::evaluate(s);
                rig::joint(s,id.head,v(0,0,0.2));
                s.joints[id.pelvis].delta.translation.x = -3;
                var again = weights::Binding {};
                assert(weights::biped(again,s,id,points) == "");
                assert(again.weights == data.weights && again.reports == data.reports);
            }
        }
    }
}

fn profile() {
    var s = rig::Skeleton {};
    var shape = body::adult();
    shape.arm_spread = 1.57079633;
    let id,err = body::build(s,shape);
    assert(err == "");
    let elbow = s.joints[id.elbow_r].world.translation;
    let width: f32 = 0.25*shape.forearm;
    var points = Mesh {};
    let links = [id.elbow_r,id.shoulder_r];
    for radius in [0 as f32,0.07] {
        for k in -2..3 { points.positions.push(elbow+v(0.5*k*width,0,radius)); }
    }
    var data = weights::Binding {};
    let limits = weights::Settings { inspect_joint:id.elbow_r };
    assert(weights::biped(data,s,id,points,limits,links,[],0.25) == "");
    for &report,i in data.reports {
        let expected = [0.0,0.15625,0.5,0.84375,1.0][i%5];
        assert(abs(report.inspected-expected) < 1e-5);
    }
    assert(weights::biped(data,s,id,points,limits,links,[],0.5) == "");
    assert(data.reports[1].inspected > 0.3 && data.reports[1].inspected < 0.5);

    let paint = rig::Weights { links:[rig::Influence { id.paw,2 },rig::Influence { id.head,2 },
                                      rig::Influence { id.chest,2 },rig::Influence { id.pelvis,2 }] };
    for limit in 1..5 {
        let settings = weights::Settings { max_influences:limit };
        assert(weights::biped(data,s,id,points,settings,links,[weights::Correction { 0,paint }]) == "");
        valid(data.weights[0],limit);
        assert(data.weights[0].links.len == limit && data.weights[0].links[0].joint == id.pelvis);
        assert(data.reports[0].dropped == 1-0.25*limit);
    }
}

fn controls() {
    var s = rig::Skeleton {};
    let id,err = body::build(s,body::Shape { arm_spread:0.93 });
    assert(err == "");
    let elbow = s.joints[id.elbow_r].world.translation;
    let far = v(2,0,0);
    var points = Mesh {};
    points.positions.append([elbow,elbow+v(0,0,0.09),far,v(2,0,binary::f32_of_bits(0x80000000)),s.joints[id.grip].world.translation]);
    var data = weights::Binding {};
    assert(weights::biped(data,s,id,points) == "" && data.warnings == 2);
    let limits = weights::Settings { max_distance:0.12,warn_distance:0.06,
                                     max_influences:1,inspect_joint:id.shoulder_r };
    let arm = [id.shoulder_r,id.elbow_r];
    assert(weights::biped(data,s,id,points,limits,arm) == "");
    assert(data.warnings == 3 && data.unmapped == 3);
    assert(data.reports[4].status == weights::Status.NoSurface);
    assert(data.reports[2].status == weights::Status.TooFar && data.weights[2].links.len == 0);
    assert(data.reports[1].far && abs(data.reports[1].distance-0.09) < 1e-6);
    assert(data.reports[0].inspected == 1 && data.reports[0].dropped == 0.5);
    valid(data.weights[0],1);

    // One edit repairs both UV copies. It may name a joint outside the automatic mask.
    let edits = [weights::Correction { 2,rig::pair(id.paw,id.elbow_r,0.2) },
                 weights::Correction { 4,rig::pair(id.grip,id.elbow_l,0.0) }];
    assert(weights::biped(data,s,id,points,limits,arm,edits) == "");
    assert(data.unmapped == 0 && data.warnings == 1 && data.weights[2] == data.weights[3]);
    assert(part(data.weights[2],id.paw) == 1 && part(data.weights[4],id.grip) == 1);
    assert(data.reports[3].status == weights::Status.Corrected && abs(data.reports[2].dropped-0.2) < 1e-6);
    let nan = binary::f32_of_bits(0x7fc00000);
    for bad in [weights::Settings { max_influences:0 },weights::Settings { max_influences:5 },
                weights::Settings { max_distance:-1 },weights::Settings { warn_distance:nan },
                weights::Settings { inspect_joint:17 }] {
        assert(weights::biped(data,s,id,points,bad) != "");
    }
    for width in [0 as f32,0.501,nan] { assert(weights::biped(data,s,id,points,limits,[],[],width) != ""); }
    for bad in [[-1 as i32,id.paw],[id.paw,id.paw],[17,id.paw]] {
        assert(weights::biped(data,s,id,points,limits,bad) != "");
    }
    for w in [rig::Weights {},rig::pair(0,19,0.4),rig::Weights { links:[rig::Influence { 0,nan }] }] {
        assert(weights::biped(data,s,id,points,limits,[],[weights::Correction { 0,w }]) != "");
    }
    assert(weights::biped(data,s,id,points,limits,[],[edits[0],weights::Correction { 3,edits[1].value }]) != "");
    var empty = Mesh {};
    assert(weights::biped(data,s,id,empty) != "");
    var bad = id;
    bad.hip_l = -1;
    assert(weights::biped(data,s,bad,points) != "");
    bad = id;
    bad.grip = id.paw;
    assert(weights::biped(data,s,bad,points) != "");
    points.positions[2].x = nan;
    assert(weights::biped(data,s,id,points) != "");
    points.positions[2] = far;
    s.joints[id.head].inverse_bind.translation.z = 4;
    assert(weights::biped(data,s,id,points) != "");
    // No validation failure replaces the successful result.
    assert(data.weights.len == 5 && part(data.weights[3],id.paw) == 1 && data.warnings == 1);
}

fn sleeve(scene: Scene&, actor: rig::Skeleton&, ids: body::Ids, t: f32, rest: const Mesh&,
          binding: const weights::Binding&, labels: const u8[:][:]) {
    actor.joints[ids.elbow_r].delta.rotation = spin(v(0,0,1),t*1.25);
    rig::evaluate(actor);
    for &joint,i in actor.joints {
        let local = rig::combine(joint.bind,joint.delta);
        add_node(scene,joint.parent,Transform { local.translation,local.rotation },labels[i]);
    }
    let fabric = add_material(scene,Material {});
    assert(rig::attach(scene,actor,rest,binding.weights,fabric,"Sleeve") == "");
    assert(evaluate_nodes(scene) == "");
    for i in 25 { assert(scene.positions[i*13] == scene.positions[i*13+12]); }
}

fn animation() {
    var actor = rig::Skeleton {};
    var shape = body::adult();
    shape.arm_spread = 1.57079633;
    let ids,err = body::build(actor,shape);
    assert(err == "");
    let labels = body::labels(shape);
    let pivot = actor.joints[ids.elbow_r].world.translation;
    var path: float3[>..] = [];
    for k in -12..13 { path.push(pivot+v(k*0.016,0,0)); }
    var rest = Mesh {};
    sweep(rest,path,0.038,12,false);
    var binding = weights::Binding {};
    let links = [ids.shoulder_r,ids.elbow_r];
    assert(weights::biped(binding,actor,ids,rest,weights::Settings {},links) == "");
    assert(binding.unmapped == 0 && binding.weights.len == 25*13);
    for i in 25 {
        assert(rest.uvs[i*13] != rest.uvs[i*13+12]);
        assert(binding.weights[i*13] == binding.weights[i*13+12]);
    }
    assert(abs(part(binding.weights[12*13],ids.elbow_r)-0.5) < 1e-5);
    var first = Scene {};
    var last = Scene {};
    sleeve(first,actor,ids,0,rest,binding,labels);
    sleeve(last,actor,ids,1,rest,binding,labels);
    assert(check_animation_pose(first,last) == "");
    assert(distance(last.positions[0],rest.positions[0]) < 1e-5);
    assert(last.positions[24*13].y-pivot.y > 0.175);
    var poses: Transform[>..] = [];
    append_pose(poses,first);
    append_pose(poses,last);
    let file = "build/biped-sleeve.glb";
    let issue = save_animation(first,file,[0.0,1.0],poses);
    if issue != "" { abort(issue); }
    // A skinned mesh with both its bind geometry and the animated joint
    // tracks must survive the round trip, even between the two export keys.
    var model = character::Model {};
    assert(character::load(model,file).message == "");
    assert(model.palette.len == actor.joints.len && model.positions.len == rest.positions.len);
    for time in [1.0,0.5,0.0,0.25,0.75] {
        let t = time as f32;
        var expected = Scene {};
        sleeve(expected,actor,ids,t,rest,binding,labels);
        var actual = Scene {};
        assert(load_scene_at(actual,file,0,t) == "");
        assert(expected.positions.len == actual.positions.len);
        for p,i in expected.positions {
            assert(distance(p,actual.positions[i]) < 1e-5);
            assert(distance(expected.normals[i],actual.normals[i]) < 1e-5);
        }
    }
}

fn main() {
    transitions();
    profile();
    controls();
    animation();
    print("Biped weights, seams and animated sleeve passed");
}
