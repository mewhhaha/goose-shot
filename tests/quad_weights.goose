import shot from "../src";
import binary;

fn share(w: const rig::Weights&, id: i32) -> f32 {
    for link in w.links { if link.joint == id { return link.weight; } }
    0
}

fn check(w: const rig::Weights&, x: float3) {
    var sum: f32 = 0;
    for link,i in w.links {
        assert(link.weight > 0 && link.weight <= 1);
        for prev in w.links[..i] { assert(link.weight <= prev.weight && link.joint != prev.joint); }
        if link.joint >= 9 {
            let leg = (link.joint-9)/4;
            assert((if leg%2 == 0 { x.x > 0 } else { x.x < 0 }));
            assert((if leg < 2 { x.z > 0 } else { x.z < 0 }));
        }
        sum += link.weight;
    }
    assert(abs(sum-1) < 1e-6);
}

fn sample(shape: quad::Shape) {
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    assert(err == "");
    let h = shape.fore.height;
    var mesh = Mesh {};
    for limb,i in ids.legs {
        let leg = if i < 2 { shape.fore } else { shape.hind };
        let foot = quad::neutral(shape,i);
        let x = if i%2 == 0 { 0.003 } else { -0.003 };
        let z = if i < 2 { 0.46 } else { -0.46 };
        mesh.positions.append([foot,foot+v(0,-leg.sole,0.07*h),
            actor.joints[limb.ankle].world.translation,
            actor.joints[limb.bend].world.translation,
            shape.origin+v(x*h,0.65*leg.height,z*shape.length)]);
    }
    mesh.positions.append([actor.joints[ids.head].world.translation+v(0,-0.05,0.22)*h,
        actor.joints[ids.spine].world.translation,actor.joints[ids.pelvis].world.translation]);
    for i in 3 {
        let a = actor.joints[ids.tail[i]].world.translation;
        let b = actor.joints[ids.tail[i+1]].world.translation;
        mesh.positions.push((a+b)*0.5);
    }
    let tip = actor.joints[ids.tail[3]].world.translation;
    let previous = actor.joints[ids.tail[2]].world.translation;
    mesh.positions.push(tip+0.6*(tip-previous));
    var data = weights::Binding {};
    assert(weights::quadruped(data,actor,ids,shape,mesh) == "");
    assert(data.unmapped == 0 && data.weights.len == mesh.positions.len);
    for w,i in data.weights { check(w,mesh.positions[i]-shape.origin); }
    for limb,i in ids.legs {
        let w = data.weights[i*5..i*5+5];
        assert(share(w[0],limb.foot) == 1 && share(w[1],limb.foot) == 1);
        assert(abs(share(w[2],limb.ankle)-share(w[2],limb.bend)) < 0.001);
        assert(share(w[2],limb.ankle) > 0.4);
        assert(share(w[3],limb.bend) > 0.1);
        // A vertex near the belly midline should not jump between legs.
        for link in w[4].links { assert(link.joint < 9 || link.weight < 0.06); }
    }
    assert(share(data.weights[20],ids.head) == 1);
    assert(share(data.weights[21],ids.spine) == 1);
    assert(share(data.weights[22],ids.pelvis) > 0.9);
    for id,i in ids.tail { assert(share(data.weights[23+i],id) > 0.8); }

    // The leg widths, origin and scale differ across the four samples.
    // Even a weak inner crease must keep each contact patch rigid.
    var fitted = weights::Binding {};
    let fit = weights::StrideFit { bend_width:0.21,ankle_width:0.13,
        crease_gain:0.63,inner_width:0.124,taper_offset:0.324,taper_scale:0.673 };
    assert(weights::quadruped(fitted,actor,ids,shape,mesh,true,fit) == "");
    assert(fitted.unmapped == 0);
    for w,i in fitted.weights { check(w,mesh.positions[i]-shape.origin); }
    for limb,i in ids.legs {
        assert(share(fitted.weights[i*5+1],limb.foot) == 1);
        for link in fitted.weights[i*5+4].links { assert(link.joint < 9 || link.weight < 0.002); }
    }
    let result = quad::plant(actor,ids,shape,0,quad::neutral(shape,0)+v(0,0.08,0.13)*h);
    assert(result.message == "");
    actor.joints[ids.head].delta.rotation = spin(v(0,1,0),0.7);
    rig::evaluate(actor);
    rig::joint(actor,ids.head,v(0,0,0.04));
    actor.joints[ids.pelvis].delta.translation.z = 8;
    var posed = weights::Binding {};
    assert(weights::quadruped(posed,actor,ids,shape,mesh) == "");
    assert(data.weights == posed.weights && data.reports == posed.reports);
}

// A lowered neck must not lever up the skin behind its base.
fn withers(shape: quad::Shape) {
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    assert(err == "");
    let h = shape.fore.height;
    let base = actor.joints[ids.neck].world.translation;
    var mesh = Mesh {};
    mesh.positions.append([base+v(0.02,0.15,-0.30)*h,base+v(0.15,0.05,-0.27)*h,lerp(base,actor.joints[ids.head].world.translation,0.6)]);
    var data = weights::Binding {};
    assert(weights::quadruped(data,actor,ids,shape,mesh,true) == "");
    for w in data.weights[..2] { assert(share(w,ids.neck)+share(w,ids.head) < 0.01); }
    assert(share(data.weights[2],ids.neck)+share(data.weights[2],ids.head) > 0.5);
}

fn floor_profile() {
    var actor = rig::Skeleton {};
    let shape = quad::dog(1);
    let ids,err = quad::build(actor,shape);
    assert(err == "");
    // Halfway across the original trunk band, low points between
    // the legs share their weight equally with the body.
    var m = Mesh {};
    for i in 4 {
        m.positions.push(v(if i%2 == 0 { 0.17 } else { -0.17 },0,if i < 2 { 0.208 } else { -0.208 }));
    }
    var old = weights::Binding {};
    var explicit = weights::Binding {};
    var tuned = weights::Binding {};
    let fit = weights::StrideFit { crease_gain:0.6,trunk_band:double2 { 0.20,0.42 } };
    assert(weights::quadruped(old,actor,ids,shape,m,true) == "");
    assert(weights::quadruped(explicit,actor,ids,shape,m,true,weights::StrideFit {}) == "");
    assert(old.weights == explicit.weights && old.reports == explicit.reports);
    assert(weights::quadruped(tuned,actor,ids,shape,m,true,fit) == "");
    for limb,i in ids.legs {
        assert(abs(share(old.weights[i],limb.foot)-0.5) < 1e-6);
        assert(share(tuned.weights[i],limb.foot) == 1);
    }
}

fn seams() {
    var actor = rig::Skeleton {};
    let shape = quad::dog(1);
    let ids,err = quad::build(actor,shape);
    assert(err == "");
    let fore = ids.legs[0];
    let helper = rig::joint(actor,ids.head,v(0,0.1,0));
    let p = actor.joints[fore.bend].world.translation;
    var m = Mesh {};
    // Two copies of the elbow with different neighbours and attributes.
    m.positions.append([p,p+v(0,-0.13,0),p+v(0.02,-0.11,0),p,
                        p+v(0,0.21,0),p+v(0.04,0.17,0),v(-0.1,0.5,-0.3)]);
    m.faces.append([int3 { 0,1,2 },int3 { 3,4,5 },int3 { 2,6,5 }]);
    let settings = weights::Settings { inspect_joint:fore.bend };
    var raw = weights::Binding {};
    var data = weights::Binding {};
    assert(weights::quadruped(raw,actor,ids,shape,m,settings,[],[],0.35,0) == "");
    assert(weights::quadruped(data,actor,ids,shape,m,settings) == "");
    assert(raw.weights[0] != data.weights[0] && data.weights[0] == data.weights[3]);
    assert(data.reports[0] == data.reports[3]);
    var fast = weights::Binding {};
    var explicit = weights::Binding {};
    assert(weights::quadruped(fast,actor,ids,shape,m,true) == "");
    assert(weights::quadruped(explicit,actor,ids,shape,m,settings,[],[],0.35,16,true) == "");
    assert(fast.weights == explicit.weights && fast.weights != data.weights);
    assert(fast.weights[0] == fast.weights[3] && fast.reports[0] == fast.reports[3]);
    for w,i in fast.weights { check(w,m.positions[i]); }
    let slim = weights::StrideFit { inner_width:0.19,trunk_band:double2 { 0.046,0.41 } };
    var tuned = weights::Binding {};
    assert(weights::quadruped(tuned,actor,ids,shape,m,true,slim) == "");
    assert(weights::quadruped(explicit,actor,ids,shape,m,settings,[],[],0.35,16,true,slim) == "");
    assert(explicit.weights == tuned.weights && tuned.weights != fast.weights);
    assert(tuned.weights[0] == tuned.weights[3] && tuned.reports[0] == tuned.reports[3]);
    m.faces.push(int3 { 0,3,6 });
    var flat = weights::Binding {};
    assert(weights::quadruped(flat,actor,ids,shape,m,settings) == "");
    assert(flat.degenerate_faces == 1 && data.weights == flat.weights);
    for w,i in data.weights {
        check(w,m.positions[i]);
        assert(data.reports[i].inspected == share(w,fore.bend));
    }
    let arm = [fore.root,fore.bend];
    let cut = weights::Settings { max_distance:0.09,warn_distance:0.04,max_influences:1,inspect_joint:helper };
    let fixes = [weights::Correction { 3,rig::pair(helper,ids.neck,0.2) },
                 weights::Correction { 6,rig::pair(ids.head,ids.chest,0) }];
    assert(weights::quadruped(data,actor,ids,shape,m,cut,arm) == "");
    assert(data.reports[6].status == weights::Status.NoSurface && data.unmapped >= 1);
    for w in data.weights {
        for link in w.links { assert(link.joint == arm[0] || link.joint == arm[1]); }
    }
    m.positions[4] = v(4,0,5);
    assert(weights::quadruped(data,actor,ids,shape,m,cut,arm,fixes) == "");
    assert(data.reports[0].status == weights::Status.Corrected && data.weights[0] == data.weights[3]);
    assert(data.reports[3].inspected == 1 && abs(data.reports[3].dropped-0.2) < 1e-6);
    assert(data.reports[4].status == weights::Status.TooFar && data.reports[4].far && data.warnings > 0);
    assert(share(data.weights[6],ids.head) == 1);
    assert(weights::quadruped(tuned,actor,ids,shape,m,cut,arm,fixes,0.35,16,true,slim) == "");
    assert(tuned.weights[0] == data.weights[0] && tuned.weights[3] == data.weights[3]);
    assert(tuned.weights[6] == data.weights[6] && tuned.reports[4] == data.reports[4]);
    for i in [1,2,5] {
        for link in tuned.weights[i].links { assert(link.joint == arm[0] || link.joint == arm[1]); }
    }
    let old = data.weights[0];
    let saved = data.reports[4];
    let nan = binary::f32_of_bits(0x7fc00000);
    assert(weights::quadruped(data,actor,ids,shape,m,false,slim) != "");
    for bad in [weights::StrideFit { bend_width:0 },weights::StrideFit { ankle_width:-0.01 },
                weights::StrideFit { crease_gain:nan },weights::StrideFit { crease_height:-1 },
                weights::StrideFit { crease_height:1e200 },weights::StrideFit { inner_width:-0.1 },
                weights::StrideFit { fore_ankle:-0.01 },weights::StrideFit { fore_ball:nan },
                weights::StrideFit { taper_scale:0 },
                weights::StrideFit { taper_offset:nan },weights::StrideFit { foot_band:double2 { 0.1,0.1 } },
                weights::StrideFit { inner_band:double2 { 0.6,0.2 } },
                weights::StrideFit { trunk_band:double2 { 0,nan } }] {
        assert(weights::quadruped(data,actor,ids,shape,m,true,bad) != "");
    }
    for bad in [weights::Settings { inspect_joint:26 },weights::Settings { max_influences:0 },
                weights::Settings { max_distance:-1 },weights::Settings { warn_distance:nan }] {
        assert(weights::quadruped(data,actor,ids,shape,m,bad) != "");
    }
    for mask in [[helper,ids.neck],[ids.neck,ids.neck],[-1,ids.neck]] {
        assert(weights::quadruped(data,actor,ids,shape,m,settings,mask) != "");
    }
    for n in [-1,65] { assert(weights::quadruped(data,actor,ids,shape,m,cut,[],[],0.35,n) != ""); }
    for t in [0 as f32,0.6,nan] { assert(weights::quadruped(data,actor,ids,shape,m,cut,[],[],t) != ""); }
    for bad in [weights::Correction { 0,fixes[0].value },weights::Correction { 1,rig::Weights {} },
                weights::Correction { 1,rig::pair(0,26,0.5) },weights::Correction { -1,fixes[0].value }] {
        assert(weights::quadruped(data,actor,ids,shape,m,settings,arm,[fixes[0],bad]) != "");
    }
    var wrong = ids;
    wrong.tail[3] = 50;
    assert(weights::quadruped(data,actor,wrong,shape,m) != "");
    assert(weights::quadruped(data,actor,ids,quad::cat(),m) != "");
    var bad = shape;
    bad.fore.ratio *= 0.9;
    assert(weights::quadruped(data,actor,ids,bad,m) != "");
    m.faces[0].y = -1;
    assert(weights::quadruped(data,actor,ids,shape,m) != "");
    m.faces[0].y = 1;
    m.positions[0].x = nan;
    assert(weights::quadruped(data,actor,ids,shape,m) != "");
    m.positions[0] = p;
    actor.joints[helper].inverse_bind.translation.y += 1;
    assert(weights::quadruped(data,actor,ids,shape,m) != "");
    assert(data.weights[0] == old && data.reports[4] == saved && data.weights.len == m.positions.len);
}

fn chest(s: Scene&, actor: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape,
         motion: f32, rest: const Mesh&, data: const weights::Binding&) {
    for i in [0,1] {
        let offset = v(0,0.07,if i == 0 { 0.22 } else { -0.22 })*motion;
        let hit = quad::plant(actor,ids,shape,i,quad::neutral(shape,i)+offset);
        assert(hit.message == "" && !hit.limited);
    }
    let names = quad::labels(shape);
    for &j,i in actor.joints {
        let t = rig::combine(j.bind,j.delta);
        assert(add_node(s,j.parent,Transform { t.translation,t.rotation },names[i]) == i);
    }
    let mat = add_material(s,Material {});
    assert(rig::attach(s,actor,rest,data.weights,mat,"Bib") == "");
}

fn export_bib() {
    // Stretch a continuous strip under the chest between two legs that
    // move in opposite directions. A hard side switch would split it.
    var actor = rig::Skeleton {};
    let shape = quad::dog(1);
    let ids,err = quad::build(actor,shape);
    assert(err == "");
    var path: float3[>..] = [];
    for i in -30..31 { path.push(v(i*0.006,0.64,0.49)); }
    var rest = Mesh {};
    sweep(rest,path,0.027,12,false);
    var binding = weights::Binding {};
    assert(weights::quadruped(binding,actor,ids,shape,rest) == "");
    assert(binding.unmapped == 0 && binding.weights.len == 61*13);
    for i in 61 {
        assert(rest.uvs[i*13] != rest.uvs[i*13+12]);
        assert(binding.weights[i*13] == binding.weights[i*13+12]);
    }
    for w,i in binding.weights { check(w,rest.positions[i]); }
    var first = Scene {};
    var last = Scene {};
    chest(first,actor,ids,shape,0,rest,binding);
    chest(last,actor,ids,shape,1,rest,binding);
    assert(check_animation_pose(first,last) == "");
    assert(distance(last.positions[0],first.positions[0]) > 0.02);
    for i in 60 {
        for j in 13 {
            let k = 13*i+j;
            assert(distance(last.positions[k],last.positions[k+13]) < 3*0.006);
        }
    }
    var poses: Transform[>..] = [];
    append_pose(poses,first);
    append_pose(poses,last);
    let file = "build/quad-bib.glb";
    let issue = save_animation(first,file,[0.0,1.0],poses);
    if issue != "" { abort(issue); }
    var model = character::Model {};
    assert(character::load(model,file).message == "");
    assert(model.palette.len == 25 && model.positions.len == rest.positions.len);
    for step in [1,0] {
        var scene = Scene {};
        assert(load_scene_at(scene,file,0,step) == "");
        assert(scene.positions.len == rest.positions.len);
        for p,i in scene.positions {
            if step == 1 {
                assert(distance(p,last.positions[i]) < 1e-5);
                assert(distance(scene.normals[i],last.normals[i]) < 1e-5);
            } else {
                assert(distance(p,first.positions[i]) < 1e-5);
                assert(distance(scene.normals[i],first.normals[i]) < 1e-5);
            }
        }
    }
}

fn main() {
    for shape in [quad::dog(),quad::cat(),quad::horse()] { withers(shape); }
    var custom = quad::dog(1.7);
    custom.origin = v(-2.2,0.87,3.8);
    custom.length *= 1.4;
    custom.fore.width *= 0.26;
    custom.hind.width *= 1.7;
    custom.fore.ratio = 0;
    for shape in [quad::cat(),quad::dog(),quad::horse(),custom] { sample(shape); }
    floor_profile();
    seams();
    export_bib();
    print("Quadruped weights, masks, seams, corrections and animated bib passed");
}
