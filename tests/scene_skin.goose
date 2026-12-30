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

fn main() {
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
    print("scene skin tests passed");
}
