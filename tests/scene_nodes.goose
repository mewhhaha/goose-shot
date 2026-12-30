import shot from "../src";

fn check(path: const u8[:]) {
    var s = Scene {};
    var m = Mesh {};
    box(m, v(1,2,0.2));
    let mesh = add_mesh(s,m);
    let slot = add_material(s,Material {});
    for _ in 0..3 { instance(s,mesh,Transform {},slot); }
    let quarter = spin(v(0,1,0),1.570796327);
    let room = add_node(s,-1,Transform { translation: v(3,0,2),rotation: quarter },"Room");
    let hinge = add_node(s,room,at(v(1,0,0)),"Hinge");
    add_node(s,hinge,at(v(0.5,0,0)),"Door",0);
    let extra = "{\"role\":\"spawn\",\"teams\":[1,2],\"config\":{\"enabled\":true}}";
    add_node(s,room,at(v(0,0,2)),"Player\"Spawn",-1,extra);
    add_node(s,room,at(v(0,0,1)),"Prop",1);
    add_node(s,-1,at(v(0,0,2)),"Prop",2);
    assert(evaluate_nodes(s) == "");
    assert(length(s.instances[0].transform.translation - v(3,0,0.5)) < 1e-4);
    assert(save_scene(s,path) == "");
    var t = Scene {};
    assert(load_scene(t,path) == "");
    assert(t.nodes.len == 6 && t.instances.len == 3 && t.meshes.len == 1);
    let r = find_node(t,"Room",-1);
    let h = find_node(t,"Hinge",r);
    let d = find_node(t,"Door",h);
    let spawn = find_node(t,"Player\"Spawn",r);
    assert(r >= 0 && h >= 0 && d >= 0 && spawn >= 0);
    assert(t.nodes[spawn].instance_id == -1 && node_extras(t,spawn) == extra);
    assert(t.nodes[d].local.translation == v(0.5,0,0));
    assert(length(t.instances[t.nodes[d].instance_id].transform.translation - v(3,0,0.5)) < 1e-4);
    assert(find_node(t,"Prop") == -1 && find_node(t,"NoSuchNode") == -1);
    let a = find_node(t,"Prop",r);
    let b = find_node(t,"Prop",-1);
    assert(t.instances[t.nodes[a].instance_id].mesh == t.instances[t.nodes[b].instance_id].mesh);
    // Mix a legacy unbound root into the imported graph.
    instance(t,0,at(v(9,8,7)),slot);
    var poses: Transform[>..] = [];
    append_pose(poses,t);
    let rest = t.nodes[h].local;
    t.nodes[h].local.rotation = quarter;
    append_pose(poses,t);
    t.nodes[h].local = rest;
    assert(save_animation(t,path,[0.0,1.0],poses) == "");
    // A bad graph must never replace a good export.
    t.nodes[r].parent = h;
    assert(save_scene(t,path) == "invalid node parent or cycle");
    t.nodes[r].parent = -1;
    t.nodes[h].parent = 100;
    assert(evaluate_nodes(t) == "invalid node parent or cycle");
    t.nodes[h].parent = r;
    add_node(t,-1,Transform {},"Invalid",-1,"{\"x\":9} []");
    assert(save_scene(t,path) == "invalid node extras JSON");
    assert(load_scene_at(s,path,0,1) == "");
    let root = find_node(s,"Room");
    let door = find_node(s,"Door",find_node(s,"Hinge",root));
    assert(door >= 0 && s.instances.len == 4 && s.nodes.len == 7);
    assert(length(s.instances[s.nodes[door].instance_id].transform.translation - v(2.5,0,1)) < 1e-4);
    assert(node_extras(s,find_node(s,"Player\"Spawn",root)) == extra);
}

fn main() {
    check("build/nodes.glb");
    check("build/nodes.gltf");
}
