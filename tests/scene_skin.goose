import shot from "../src";

fn actor_nodes(s: Scene&, actor: rig::Skeleton&, turn: f32, origin: float3) -> i64 {
    let first = s.nodes.len;
    rig::joint(actor,-1,origin);
    rig::joint(actor,0,v(1,0,0));
    actor.joints[0].delta.translation = v(0,turn*0.2,0);
    actor.joints[1].delta.rotation = spin(v(0,0,1),turn);
    rig::evaluate(actor);
    for &j,i in actor.joints {
        let local = rig::combine(j.bind,j.delta);
        let parent = if j.parent < 0 { -1 } else { first+j.parent };
        add_node(s,parent,Transform { local.translation,local.rotation },if i == 0 { "Shoulder" } else { "Elbow" });
    }
    first
}

fn panel(mesh: Mesh&, origin: float3) {
    for p in [v(0,0,0),v(2,0,0),v(1,1,0)] { mesh.positions.push(origin+p); }
    mesh.normals.append([v(0,0,1);3]);
    mesh.faces.push(int3 { 0,1,2 });
}

// Keep the order of the library matrix operations, down to float rounding.
// A reflected surface flips the winding. A singular blend falls back to
// the geometric normal even when the mesh supplied its own normals.
fn check_skin_math() {
    let palette = [
        float4x4_identity,
        asset::matrix(Transform { scale:v(1,1,-1) }),
        asset::matrix(Transform { v(1.7,-0.2,0.1),spin(v(1,1,2),0.38),v(0.4,1.1,0.6) }),
        asset::matrix(Transform { v(-0.2,0.7,1.8),spin(v(-3,4,1),1.2),v(2.4,0.3,1.6) }),
    ];
    let reflected = rig::Weights { links:[rig::Influence { 1,1 }] };
    let mixed = rig::Weights { links:[rig::Influence { 2,0.31 },rig::Influence { 0,0.13 },
                                     rig::Influence { 3,0.17 },rig::Influence { 1,0.09 }] };
    for w in [mixed,reflected,rig::pair(0,1,0.5)] {
        var sum: f32 = 0;
        var blend: float4x4 = [float4_0;4];
        for link in w.links {
            blend += palette[link.joint]*link.weight;
            sum += link.weight;
        }
        let expected = blend/sum;
        let actual,ok = rig::blended(w,palette);
        assert(ok && actual == expected);
        var mesh = Mesh {};
        panel(mesh,v(0.21,0.33,0.17));
        for &n in mesh.normals { n = normalize(v(0.7,0.5,1.2)); }
        var s = Scene {};
        add_mesh(s,mesh);
        let range = s.meshes[0];
        let issue = asset::pose_geometry(s,range,true) { i => rig::blended(w,palette) };
        assert(issue == "");
        let a = to3x3(expected);
        let det = determinant(a);
        assert(s.faces[0] == (if det < 0 { int3 { 0,2,1 } } else { int3 { 0,1,2 } }));
        for p,i in mesh.positions {
            assert(s.positions[i] == mul(a,p)+xyz(expected[3]));
            if det == 0 { assert(s.normals[i] == v(0,0,1)); }
            else {
                let n = mul(transpose(inverse(a)),mesh.normals[i]);
                assert(s.normals[i] == n/sqrt(length_sq(n)));
            }
        }
    }
}

fn check_weights() {
    var s = Scene {};
    var actor = rig::Skeleton {};
    let origin = v(0,1,-0.81);
    let first = actor_nodes(s,actor,1.570796327,origin);
    var mesh = Mesh {};
    panel(mesh,origin);
    let weights = [rig::pair(0,1,0),rig::pair(0,1,1),rig::pair(0,1,0.5)];
    let material = add_material(s,Material {});
    let issue = rig::attach(s,actor,mesh,weights,material,"Sleeve",first);
    if issue != "" { abort(issue); }
    let base = origin+actor.joints[0].delta.translation;
    assert(length(s.positions[1]-base-v(1,1,0)) < 1e-5);
    assert(length(s.positions[2]-base-v(0.5,0.5,0)) < 1e-5);
    assert(s.palettes.len == 1 && s.attachments.len == 1 && s.nodes.len == 3);
    let negative = rig::Weights { links: [rig::Influence { 0,-1 }] };
    for bad in [rig::Weights {},negative,rig::pair(0,0,0.5),rig::pair(0,5,0.5)] {
        assert(rig::attach(s,actor,mesh,[weights[0],weights[1],bad],material,"Bad") != "");
    }
    assert(rig::attach(s,actor,mesh,weights[..2],material,"Bad") != "");
    assert(rig::attach(s,actor,mesh,weights,-1,"Bad") != "");
    assert(rig::attach(s,actor,mesh,weights,material,"") != "");
    assert(rig::attach(s,actor,mesh,weights,material,"Bad",1) != "");
    let start = s.nodes[first].start;
    let saved = s.node_text[start];
    s.node_text[start] = 0xff;
    assert(rig::attach(s,actor,mesh,weights,material,"Bad") != "");
    s.node_text[start] = saved;
    mesh.faces[0].z = 3;
    assert(rig::attach(s,actor,mesh,weights,material,"Bad") != "");
    mesh.faces[0].z = 2;
    actor.joints[1].inverse_bind.translation.y = 5;
    assert(rig::attach(s,actor,mesh,weights,material,"Bad") == "inverse bind does not match joint rest pose");
    assert(s.palettes.len == 1 && s.attachments.len == 1 && s.nodes.len == 3 && s.instances.len == 1);
    assert(s.meshes.len == 1 && s.positions.len == 3 && s.bind_vertices.len == 3 && s.bind_faces.len == 1);
    clear_scene(s);
    assert(s.attachments.len == 0 && s.palettes.len == 0 && s.bind_vertices.len == 0);
    assert(s.bind_faces.len == 0 && s.inverse_binds.len == 0);
}

// Two continuous tubes on one palette, with a rigid child between them.
fn outfit(s: Scene&, turn: f32, change: i32 = 0, second: bool = false) {
    var actor = rig::Skeleton {};
    let origin = v(0,1,-0.81);
    let first = actor_nodes(s,actor,turn,if change == 8 { origin+v(0,0.1,0) } else { origin });
    let fabric = add_material(s,Material { albedo: v(0.7,0.1,0.4) });
    let edge = add_material(s,Material { albedo: v(0.1,0.5,0.7) });
    for side in 2 {
        var tube = Mesh {};
        var spine: SweepPoint[>..] = [];
        for i in 9 { spine.push(SweepPoint { origin+v(0.25*i,side*0.36,0),0.125 }); }
        sweep(tube,spine,12,true);
        var weights: rig::Weights[>..] = [];
        for p,i in tube.positions {
            let t = if change == 1 { 0.3 } else { ramp(p.x,0.5,1.5) };
            weights.push(rig::pair(0,1,t));
            assert(paint_vertex(tube,i,float4 { 1,1,1,1 }));
        }
        if change == 2 { tube.positions[0].x += 0.1; }
        if change == 7 { tube.uvs[1].y += 0.2; }
        let name = if side == 0 { "Sleeve" } else { "Trim" };
        let error = rig::attach(s,actor,tube,weights,if side == 0 { fabric } else { edge },name,first);
        if error != "" { abort(error); }
        if side != 0 { continue; }
        var box0 = Mesh {};
        box(box0,v(if change == 3 { 0.5 } else { 0.23 },0.32,0.32));
        instance(s,add_mesh(s,box0),Transform {},edge);
        add_node(s,first+1,at(v(1,0,0)),if change == 6 { "Changed" } else { "Watch" },s.instances.len-1);
    }
    if change == 4 { s.positions[1].z += 0.2; }
    if change == 5 { s.nodes[first+1].local.translation.y += 0.05; }
    if second {
        var other = rig::Skeleton {};
        let offset = v(0,-1,0);
        let start = s.nodes.len;
        let z = v(0,0,1);
        let bind = spin(z,0.96);
        rig::joint(other,-1,offset,bind);
        rig::joint(other,0,v(1,0,0));
        rig::joint(other,1,v(1,0,0));
        other.joints[0].delta.rotation = spin(z,-turn*0.25);
        other.joints[1].delta.rotation = spin(z,-turn);
        other.joints[2].delta.rotation = spin(v(0,1,0),turn*0.3);
        rig::evaluate(other);
        let names = ["A-Shoulder","A-Elbow","A-Hem"];
        for &joint,i in other.joints {
            let pose = rig::combine(joint.bind,joint.delta);
            let parent = if joint.parent < 0 { -1 } else { start+joint.parent };
            add_node(s,parent,Transform { pose.translation,pose.rotation },names[i]);
        }
        var m = Mesh {};
        panel(m,offset);
        for &p in m.positions { p = offset+rotate(bind,p-offset); }
        let links = [rig::pair(0,1,0),rig::pair(1,2,0.75),rig::pair(0,1,0.5)];
        assert(rig::attach(s,other,m,links,edge,"Other",start) == "");
    }
    // A flat instance follows the explicitly named nodes.
    instance(s,1,at(v(0,-1,0)),fabric);
}

fn draw(s: Scene&, f: Frame) {
    outfit(s,0.2+f.time,if f.number == 0 { 0 } else { f.param("change") as i32 });
    s.camera = Camera { eye: v(1,1.8,4),aim: v(1,1.8,0),ortho_height: 3 };
    point_light(s,v(0,4,3),v(70,70,70));
}

fn compare_surface(s: const Scene&, t: const Scene&, name: const u8[:]) {
    let a = find_node(s,name);
    let b = find_node(t,name);
    assert(a >= 0 && b >= 0);
    let r0 = s.meshes[s.instances[s.nodes[a].instance_id].mesh];
    let r1 = t.meshes[t.instances[t.nodes[b].instance_id].mesh];
    assert(r0.vertex_count == r1.vertex_count && r0.face_count == r1.face_count);
    for j in r0.vertex_count {
        assert(distance(s.positions[r0.first_vertex+j],t.positions[r1.first_vertex+j]) < 1e-5);
        assert(distance(s.normals[r0.first_vertex+j],t.normals[r1.first_vertex+j]) < 1e-5);
    }
}

fn round_trip(path: const u8[:]) {
    var source = Scene {};
    var last = Scene {};
    outfit(source,0.2,0,true);
    outfit(last,1.2,0,true);
    assert(evaluate_nodes(source) == "" && evaluate_nodes(last) == "");
    assert(source.palettes.len == 2 && source.attachments.len == 3);
    assert(check_animation_pose(source,last) == "");
    var poses: Transform[>..] = [];
    append_pose(poses,source);
    append_pose(poses,last);
    var copy = Scene {};
    assert(apply_model(copy,source) == "");
    assert(check_animation_pose(source,copy) == "");
    let err = save_animation(copy,path,[0.0,1.0],poses);
    if err != "" { abort(err); }
    assert(copy.positions == source.positions && copy.normals == source.normals);
    for t in [0.0,0.5,1.0] {
        var expected = Scene {};
        outfit(expected,(0.2+t) as f32,0,true);
        assert(evaluate_nodes(expected) == "");
        var sampled = Scene {};
        let issue = load_scene_at(sampled,path,0,t as f32);
        if issue != "" { abort(issue); }
        for name in ["Sleeve","Trim","Other"] { compare_surface(expected,sampled,name); }
        let a = expected.nodes[find_node(expected,"Watch")].instance_id;
        let b = sampled.nodes[find_node(sampled,"Watch")].instance_id;
        assert(distance(expected.instances[a].transform.translation,sampled.instances[b].transform.translation) < 1e-5);
    }
    let static_path = "build/scene-skin-pose.glb";
    assert(save_scene(last,static_path) == "");
    assert(load_scene(copy,static_path) == "");
    assert(copy.attachments.len == 0 && copy.palettes.len == 0 && copy.bind_vertices.len == 0);
    compare_surface(last,copy,"Trim");
    poses[source.nodes.len+1+source.attachments[0].node].translation.x += 1;
    assert(save_animation(source,path,[0.0,1.0],poses) == "animate the skin joints instead of the mesh node");
}

fn other_tracks() {
    var first = Scene {};
    var last = Scene {};
    var sampled = Scene {};
    outfit(first,0.2);
    outfit(last,1.2);
    assert(evaluate_nodes(first) == "" && evaluate_nodes(last) == "");
    var poses: Transform[>..] = [];
    append_pose(poses,first);
    append_pose(poses,last);
    let actions = [ActionRange { "Raise",0,1,0 }];
    let path = "build/skin-actions.glb";
    assert(save_actions(first,path,[0.0,1.0],poses,actions) == "");
    assert(load_scene_at(sampled,path,0,1) == "");
    compare_surface(last,sampled,"Sleeve");
    let times: f32[2] = [0,1];
    let positions: f32[6] = [0,1.04,-0.81,0,1.24,-0.81];
    let a = first.nodes[1].local.rotation;
    let b = last.nodes[1].local.rotation;
    let turns: f32[8] = [a.x,a.y,a.z,a.w,b.x,b.y,b.z,b.w];
    let move = CurveTrack { 0,"translation",times[..],positions[..] };
    let bend = CurveTrack { 1,"rotation",times[..],turns[..] };
    let curves = "build/skin-curves.glb";
    let err, _ = save_tracks(first,curves,"Raise",[move,bend]);
    assert(err == "");
    assert(load_scene_at(sampled,curves,0,1) == "");
    compare_surface(last,sampled,"Trim");
}

fn main() {
    if args().len > 1 {
        film(Film { title: "Mixed surfaces",frames: 3,fps: 2,params: [Param { "change",0,0,8 }],
                    render: Render { width: 128,height: 128,spp: 1,jobs: 1 } },draw);
        return;
    }
    check_skin_math();
    check_weights();
    other_tracks();
    round_trip("build/scene-skin.glb");
    round_trip("build/scene-skin.gltf");
    print("scene skin tests passed");
}
