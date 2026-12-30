import shot from "../src";

fn main() {
    var s = Scene {};
    var m = Mesh {};
    sphere(m,0.3,1);
    instance(s,add_mesh(s,m),at(v(0.1,0,0)),Material {});
    var b = rigid::Body { shape: rigid::Shape.Sphere { radius: 0.3 }, mass: 0 };
    var pose = at(v(5,1,0));
    let path = "build/static-sphere.glb";
    assert(rigid::bind_body(s,"Ball",b,pose,[1]) == "body visual index out of bounds");
    assert(rigid::bind_body(s,"Ball",b,pose,[0,0]) == "duplicate body visual");
    pose.scale.x = 2;
    assert(rigid::bind_body(s,"Ball",b,pose,[0]) != "");
    pose.scale = float3_1;
    b.shape = rigid::Shape.Box { v(1,0,1) };
    assert(rigid::bind_body(s,"Box",b,pose,[0]) == "invalid collider box half extents");
    b.shape = rigid::Shape.Sphere { radius: 0.3 };
    assert(s.nodes.len == 0 && s.node_text.len == 0);
    assert(rigid::bind_body(s,"Ball",b,pose,[0],v(0.1,0,0)) == "");
    assert(rigid::bind_body(s,"Second",b,pose,[0]) == "body visual already bound");
    assert(evaluate_nodes(s) == "");
    assert(length(s.instances[0].transform.translation - v(5.1,1,0)) < 1e-5);
    assert(save_scene(s,path) == "");
    var poses: Transform[>..] = [];
    append_pose(poses,s);
    append_pose(poses,s);
    poses[2].scale.x = 2;
    assert(save_animation(s,path,[0.0,1.0],poses) == "physics body cannot animate scale");
    s.nodes[0].local.scale.y = -1;
    assert(save_scene(s,path) == "physics body needs an unscaled meshless root");
    s.nodes[0].local.scale.y = 1;
    // Detaching a visual after binding must leave the prior export intact.
    s.nodes[1].parent = -1;
    assert(save_scene(s,path) == "physics body needs a bound visual");
    s.nodes[1].parent = 0;
    s.nodes[1].instance_id = -1;
    assert(save_scene(s,path) == "physics body needs a bound visual");
    s.nodes[1].instance_id = 4;
    assert(save_scene(s,path) == "invalid node mesh binding");
    assert(load_scene(s,path) == "");
    assert(s.nodes.len == 2 && node_extras(s,find_node(s,"Ball")).len > 0);
    assert(length(s.instances[0].transform.translation - v(5.1,1,0)) < 1e-5);
    print("collision export tests passed");
}
