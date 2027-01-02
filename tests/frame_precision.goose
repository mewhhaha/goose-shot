// Reapplying f32 normalization can change the last bit, enough to
// redirect a later reflection. Check file values before rendering.
import shot from "../src";

fn poses() {
    var s = Scene {};
    var mesh = Mesh {};
    sphere(mesh,0.5,4);
    for &n in mesh.normals { n = normalize(n); }
    let id = add_mesh(s,mesh);
    let slot = add_material(s,Material {});
    for i in 256 {
        let axis = normalize(v(i+1,60-i,95));
        let local = Transform { translation:v(i,0,0),rotation:spin(axis,0.024*i) };
        instance(s,id,local,slot);
        add_node(s,-1,local,str("pose ",i),i);
    }
    var copy = Scene {};
    let path = "build/pose-precision.glb";
    assert(save_scene(s,path) == "");
    for format in ["build/pose-precision.gltf","build/pose-precision.glb","build/pose-precision.gltf"] {
        let previous = if file_format::has_suffix(format,".glb") { "build/pose-precision.gltf" } else { path };
        assert(load_scene(copy,previous) == "");
        var rotations = 0;
        var normals = 0;
        assert(s.nodes.len == copy.nodes.len && s.normals.len == copy.normals.len);
        for &node,i in s.nodes { if node.local != copy.nodes[i].local { rotations++; } }
        for n,i in s.normals { if n != copy.normals[i] { normals++; } }
        print("Changed ",normals," of ",s.normals.len," normals and ",rotations," of ",s.nodes.len," local poses");
        assert(normals == 0 && rotations == 0);
        assert(save_scene(copy,format) == "");
    }
}

fn morph_scale() {
    for scale in [0.25,0.9999998,2.0] {
        var mesh = Mesh {};
        rectangle(mesh,float3_0,v(1,0,0),v(0,1,0));
        let n = v(0,0,scale as f32);
        mesh.normals[0] = n;
        var s = Scene {};
        let id = add_mesh(s,mesh);
        instance(s,id,Transform {},Material {});
        let delta = v(0,0.25,-0.75);
        let edit = [rig::Delta { 0,float3_0,delta }];
        let path = "build/pose-morph.glb";
        let err,_ = save_morphs(s,path,id,[MorphTarget { "Turn",edit[..],1.0 }]);
        assert(err == "");
        var copy = Scene {};
        assert(load_scene(copy,path) == "");
        let first = copy.meshes[copy.instances[0].mesh].first_vertex;
        assert(copy.normals[first] == normalize(n+delta));
    }
}

// Check the serialized values before our own reader can correct them.
fn check_hinges(path: const u8[:], diagonal: bool = false) {
    var data: u8[>..] = [];
    assert(read_file(path,data));
    let text,_,ok = asset::glb_chunks(data);
    assert(ok);
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root .= asset::gltf_json(text,doc,decoded);
    guard root else { assert(false); return; }
    let nodes = json::member(root,"nodes");
    assert(asset::array_len(nodes) == 64);
    var node = asset::array_first(nodes);
    while node {
        let rotation = json::member(node,"rotation");
        var q: f32[4] = [0;4];
        assert(asset::numbers(rotation,q));
        if diagonal && json::member(node,"children") {
            assert(abs(q[0]-0.6) < 1e-6 && abs(q[1]-0.8) < 1e-6);
            var component = asset::array_first(rotation);
            var length2: f64 = 0;
            while component {
                let value,number = json::as_f64(component);
                assert(number);
                length2 += value*value;
                component .= component.next;
            }
            assert(abs(length2-1.0) < 1e-14);
        } else {
            assert(q[0] == 1.0 && q[1] == 0.0 && q[2] == 0.0 && q[3] == 0.0);
        }
        node .= node.next;
    }
}

fn hierarchy() {
    // Composing this half-turn as-is 64 times changes the scale by
    // about 1e-4 even though one quaternion passes glTF validation.
    let q = floatq { 0.9999996,0,0,0 };
    let half_turn = floatq { 1,0,0,0 };
    var s = Scene {};
    var mesh = Mesh {};
    rectangle(mesh,float3_0,v(1,0,0),v(0,1,0));
    instance(s,add_mesh(s,mesh),Transform {},Material {});
    for i in 64 {
        add_node(s,i-1,Transform { rotation:q },"hinge",if i == 63 { 0 } else { -1 });
    }
    let path = "build/hinges.glb";
    assert(save_scene(s,path) == "");
    check_hinges(path);
    var copy = Scene {};
    assert(load_scene(copy,path) == "");
    assert(copy.nodes.len == 64 && copy.instances.len == 1);
    for &node in copy.nodes {
        assert(node.local.rotation == half_turn);
        node.local.rotation = q;
    }
    assert(copy.instances[0].transform.scale == float3_1);
    assert(evaluate_nodes(copy) == "" && copy.instances[0].transform.scale == float3_1);
    s.nodes[0].local.rotation = floatq { 0.99999994,0,0,0 };
    assert(save_scene(s,path) == "");
    check_hinges(path);
    let diagonal = floatq { 0.5999998,0.7999997,0,0 };
    s.nodes[0].local.rotation = diagonal;
    assert(save_scene(s,path) == "" && load_scene(copy,path) == "");
    assert(length(copy.nodes[0].local.rotation-normalize(diagonal)) < 2e-7);
    assert(abs(length_sq(copy.nodes[0].local.rotation)-1) < 2e-7);
    for value in [1.00002,1.0000004,-1.0000004] {
        let x = value as f32;
        s.nodes[0].local.rotation = floatq { x,0,0,0 };
        s.normals[0] = v(x,0,0);
        assert(save_scene(s,path) == "" && load_scene(copy,path) == "");
        assert(copy.nodes[0].local.rotation == floatq { sign(x),0,0,0 });
        assert(copy.normals[0] == v(sign(x),0,0));
    }
    s.nodes[0].local.rotation = floatq { 1.1,0,0,0 };
    assert(save_scene(s,path) != "");
    s.nodes[0].local.rotation = q;
    assert(save_scene(s,path) == "");
    check_hinges(path);
    for direction in [-1,1] {
        let diff = direction*1e-7;
        let turn = floatq { 0.6+diff,0.8+diff,0,0 };
        for &node,i in s.nodes { node.local.rotation = if i == 63 { half_turn } else { turn }; }
        let chain = if direction < 0 { "build/turns-short.glb" } else { "build/turns-long.glb" };
        assert(save_scene(s,chain) == "");
        check_hinges(chain,true);
        assert(load_scene(copy,chain) == "");
        assert(save_scene(copy,chain) == "");
        check_hinges(chain,true);
    }
}

fn parent_lanes() {
    // Rounding a unit double back to floats can select a different
    // largest component or lose a tiny contribution to length_sq.
    for q in [normalize(floatq { 1,1,3,3 }),floatq { 1,0.000141,0.000141,0.000141 },
              floatq { 0.50000006,-0.5,-0.50000006,0.5 },floatq { 0,0,-0.99999994,0.0001 }] {
        let a = asset::parent_rotation(asset::file_rotation(q));
        let f = floatq { a[0] as f32,a[1] as f32,a[2] as f32,a[3] as f32 };
        assert(length(f-q) < 5e-7);
        assert(abs(a[0]*a[0]+a[1]*a[1]+a[2]*a[2]+a[3]*a[3]-1.0) < 1e-14);
        assert(a == asset::parent_rotation(asset::file_rotation(f)));
    }
}

fn inverse_binds() {
    var actor = rig::Skeleton {};
    var rest: rig::Pose[>..] = [];
    var inverse: float4x4[>..] = [];
    var exposed = 0;
    for i in 64 {
        let q = floatq { i+1,60-i,95,11 };
        rig::joint(actor,-1,v(1,-2,3),q);
        let joint .= actor.joints[i];
        assert(rig::append_bind(joint,rest,inverse) == "");
        let back = joint.inverse_bind;
        assert(inverse[i] == compose(back.translation,back.rotation,float3_1));
        if inverse[i] != compose(back.translation,normalize(back.rotation),float3_1) { exposed++; }
    }
    assert(exposed > 0);
}

fn reflection(path: const u8[:], out: float3[>..]&) {
    var s = Scene {};
    assert(load_scene(s,path) == "");
    s.camera = Camera { eye:v(0,0,6), aim:float3_0, fov:17 };
    s.environment = v(0.06,0.08,0.10);
    area_light(s,v(-2,3,2),float3_0,v(0,1,0),1.8,2.6,v(119,101,87));
    area_light(s,v(2,3,-2),float3_0,v(0,1,0),0.9,2.4,v(107,128,157));
    render(s,Render { width:160, height:64, spp:4, bounces:5 },out);
}

fn fixture(sockets: bool) {
    var s = Scene {};
    var band = Mesh {};
    torus(band,0.51,0.12,80,30);
    let id = add_mesh(s,band);
    for i in 5 {
        let axis = normalize(v(0.8,i*0.19,0.25));
        let q = if sockets && i == 2 { normalize(floatq { 1,1,3,3 }) } else { spin(axis,0.7+i*0.33) };
        let local = Transform { translation:v((i-2)*0.86,0,0),rotation:q };
        let tint = if i%2 == 0 { v(0.8,0.45,0.15) } else { v(0.12,0.4,0.54) };
        instance(s,id,local,Material { albedo:tint,roughness:0.14,metallic:0.88,clearcoat:0.25 });
        add_node(s,-1,local,str("ring ",i),i);
    }
    if sockets { for i in 5 { add_node(s,i,Transform {},str("socket ",i)); } }
    let path = if sockets { "build/socket-rings.glb" } else { "build/rings.glb" };
    let copy = if sockets { "build/socket-rings-copy.glb" } else { "build/rings-copy.glb" };
    assert(save_scene(s,path) == "");
    var imported = Scene {};
    assert(load_scene(imported,path) == "");
    assert(save_scene(imported,copy) == "");
    var before: u8[>..] = [];
    var after: u8[>..] = [];
    assert(read_file(path,before) && read_file(copy,after));
    assert(before[..] == after[..]);
    var first: float3[>..] = [];
    var second: float3[>..] = [];
    reflection(path,first);
    reflection(copy,second);
    var changed = 0;
    for pixel,i in first { if pixel != second[i] { changed++; } }
    print("Changed ",changed," of ",first.len," scene-linear pixels");
    assert(first.len == 160*64 && changed == 0);
}

fn main() {
    poses();
    fixture(false);
    fixture(true);
    parent_lanes();
    morph_scale();
    hierarchy();
    inverse_binds();
}
