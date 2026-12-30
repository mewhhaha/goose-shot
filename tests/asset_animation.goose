import interchange from "../src";

fn near(a: float3, b: float3) -> bool { length_sq(a-b) < 1e-9 }

fn keys(data: u8[>..]&, reveal: bool = false) {
    for p in [v(0,0,0), v(1,0,0), v(0,1,0)] { asset::write3(data,p); }
    // Two keys at seconds 1 and 3. The second rotation is the negative
    // quaternion for +120 degrees, so a long-arc implementation fails.
    binary::write_f32le(data,1.0);
    binary::write_f32le(data,3.0);
    for p in [v(2,0,0), v(6,0,0)] { asset::write3(data,p); }
    for f in [0.0,0,0,1, 0,0,-0.8660254,-0.5] { binary::write_f32le(data,f as f32); }
    for p in [v(1,1,1), v(2,3,1)] { asset::write3(data,p); }
    // Each spline key contains incoming tangent, value, outgoing tangent.
    for x in [0,1,2, -1,5,0] { asset::write3(data,v(x,0,0)); }
    for f in [0,0,0,0, 0,0,0,1, 0,0,0,0, 0,0,0,0, 0,0,1,0, 0,0,0,0] {
        binary::write_f32le(data,f);
    }
    data.append([0,0,0,127, 0,0,128,0]); // Signed normalized quaternion.
    asset::write3(data,if reveal { float3_0 } else { float3_1 });
    asset::write3(data,if reveal { float3_1 } else { float3_0 });
    assert(data.len == 324);
}

fn document(text: u8[>..]&, glb: bool, extra: const u8[:] = "", node: const u8[:] = "",
            parent: const u8[:] = "", bin: const u8[:] = "pose.bin") {
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":324");
    if !glb { format(text,",\"uri\":\"",bin,"\""); }
    text.append("}],\"bufferViews\":[{\"buffer\":0,\"byteLength\":36,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":36,\"byteLength\":288}],\"accessors\":[");
    text.append("{\"bufferView\":0,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[0,0,0],\"max\":[1,1,0]},");
    text.append("{\"bufferView\":1,\"componentType\":5126,\"count\":2,\"type\":\"SCALAR\",\"min\":[1],\"max\":[3]},");
    text.append("{\"bufferView\":1,\"byteOffset\":8,\"componentType\":5126,\"count\":2,\"type\":\"VEC3\"},");
    text.append("{\"bufferView\":1,\"byteOffset\":32,\"componentType\":5126,\"count\":2,\"type\":\"VEC4\"},");
    text.append("{\"bufferView\":1,\"byteOffset\":64,\"componentType\":5126,\"count\":2,\"type\":\"VEC3\"},");
    text.append("{\"bufferView\":1,\"byteOffset\":88,\"componentType\":5126,\"count\":6,\"type\":\"VEC3\"},");
    text.append("{\"bufferView\":1,\"byteOffset\":160,\"componentType\":5126,\"count\":6,\"type\":\"VEC4\"},");
    text.append("{\"bufferView\":1,\"byteOffset\":256,\"componentType\":5120,\"normalized\":true,\"count\":2,\"type\":\"VEC4\"},");
    text.append("{\"bufferView\":1,\"byteOffset\":264,\"componentType\":5126,\"count\":2,\"type\":\"VEC3\"}],");
    text.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0}}]}],\"scene\":0,\"scenes\":[{\"nodes\":[0,2]}],");
    text.append("\"nodes\":[{\"children\":[1],\"translation\":[9,0,0]");
    text.append(parent);
    text.append("},{\"mesh\":0,\"translation\":[1,0,0]},{\"mesh\":0");
    text.append(node);
    text.append("}],");
    text.append("\"animations\":[{\"samplers\":[{\"input\":1,\"output\":2},{\"input\":1,\"output\":3,\"interpolation\":\"LINEAR\"},");
    text.append("{\"input\":1,\"output\":4,\"interpolation\":\"STEP\"}],\"channels\":[");
    text.append("{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"translation\"}},");
    text.append("{\"sampler\":1,\"target\":{\"node\":0,\"path\":\"rotation\"}},");
    text.append("{\"sampler\":2,\"target\":{\"node\":1,\"path\":\"scale\"}}]},");
    text.append("{\"samplers\":[{\"input\":1,\"output\":5,\"interpolation\":\"CUBICSPLINE\"}],");
    text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":1,\"path\":\"translation\"}}]},");
    text.append("{\"samplers\":[{\"input\":1,\"output\":6,\"interpolation\":\"CUBICSPLINE\"}],");
    text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":1,\"path\":\"rotation\"}}]},");
    text.append("{\"samplers\":[{\"input\":1,\"output\":7}],\"channels\":[{\"sampler\":0,\"target\":{\"node\":1,\"path\":\"rotation\"}},");
    text.append("{\"sampler\":0,\"target\":{\"node\":2,\"path\":\"rotation\"}}]},");
    text.append("{\"samplers\":[{\"input\":1,\"output\":8}],\"channels\":[{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"scale\"}}]}");
    text.append(extra);
    text.append("]}");
}

fn write_glb(data: const u8[:]) {
    var text: u8[>..] = [];
    document(text, true);
    asset::align4(text, ' ');
    var out: u8[>..] = [];
    binary::write_u32le(out, asset::GLB_MAGIC);
    binary::write_u32le(out, 2);
    binary::write_u32le(out, (28 + text.len + data.len) as u32);
    binary::write_u32le(out, text.len as u32);
    binary::write_u32le(out, asset::GLB_JSON);
    out.append(text);
    binary::write_u32le(out, data.len as u32);
    binary::write_u32le(out, asset::GLB_BIN);
    out.append(data);
    assert(write_file("build/pose.glb",out));
}

fn check_samples(path: const u8[:]) {
    var scene = Scene {};
    scene.camera.eye = v(5,6,7);
    assert(load_scene(scene,path) == "");
    assert(scene.instances.len == 2 && scene.meshes.len == 1);
    var mesh = Mesh {};
    assert(load_mesh(mesh,path) == "" && mesh.positions[3] == v(10,0,0));
    // The second root precedes the child in breadth-first order.
    assert(scene.instances[1].transform.translation == v(10,0,0));
    assert(load_scene_at(scene,path,0,-1) == "");
    assert(scene.instances[1].transform.translation == v(3,0,0));
    assert(load_scene_at(scene,path,0,1.5) == "");
    assert(near(scene.instances[1].transform.translation,v(3.8660254,0.5,0)));
    assert(load_scene_at(scene,path,0,2) == "");
    assert(near(scene.instances[1].transform.translation,v(4.5,0.8660254,0)));
    assert(near(scene.instances[1].transform.scale,v(1,1,1)));
    for t in [3,20] {
        assert(load_scene_at(scene,path,0,t) == "");
        assert(near(scene.instances[1].transform.translation,v(5.5,0.8660254,0)));
        assert(near(scene.instances[1].transform.scale,v(2,3,1)));
    }
    // Midpoint Hermite displacement is 3 + (2 - (-1)) * 0.125 * 2 seconds.
    assert(load_scene_at(scene,path,1,2) == "");
    assert(near(scene.instances[1].transform.translation,v(12.75,0,0)));
    assert(load_scene_at(scene,path,2,2) == "");
    assert(near(xyz(asset::matrix(scene.instances[1].transform)[0]),v(0,1,0)));
    assert(load_scene_at(scene,path,3,2) == "");
    for item in scene.instances { assert(near(xyz(asset::matrix(item.transform)[0]),v(0,-1,0))); }
    assert(load_scene_at(scene,path,4,3) == "");
    assert(scene.instances.len == 1 && scene.instances[0].transform == Transform {});
    assert(load_scene_at(scene,path,4,1) == "");
    assert(scene.instances.len == 2 && scene.camera.eye == v(5,6,7));
    assert(load_scene(scene,path) == "");
    assert(scene.instances[1].transform.translation == v(10,0,0));
}

// A retained input must be independent of sampling order, even when
// the previous pose hid part of the node hierarchy.
fn check_retained(path: const u8[:]) {
    var base = Scene {};
    var pose = Scene {};
    pose.camera.eye = v(5,6,7);
    let result = with_input(base,path,0) { doc =>
        for sample in [asset::AnimationSample {0,2}, asset::AnimationSample {4,3},
                       asset::AnimationSample {0,-1}, asset::AnimationSample {0,2},
                       asset::AnimationSample {4,1}, asset::AnimationSample {4,2}] {
            var expected = Scene {};
            assert(load_scene_at(expected,path,sample.clip,sample.time) == "");
            assert(apply_model(pose,base) == "");
            assert(asset::pose_model(pose,doc,sample) == "");
            assert(pose.camera.eye == v(5,6,7));
            assert(pose.instances == expected.instances && pose.positions == expected.positions);
            assert(pose.normals == expected.normals && pose.faces == expected.faces);
            assert(base.instances.len == 0 && base.positions.len == 3);
            pose.positions[0] = v(12,13,14);
        }
    };
    assert(result == "" && pose.instances.len == 2);
}

fn check_visibility() {
    let path = "build/reveal.gltf";
    let hidden = ",\"scale\":[0,0,0]";
    var data: u8[>..] = [];
    keys(data,true);
    assert(write_file("build/reveal.bin",data));
    var text: u8[>..] = [];
    document(text,false,"","",hidden,"reveal.bin");
    assert(write_file(path,text));
    var s = Scene {};
    var mesh = Mesh {};
    assert(load_mesh(mesh,path) == "" && mesh.faces.len == 1);
    assert(load_scene(s,path) == "" && s.instances.len == 1);
    // Clip 0 changes the parent's translation and rotation and gives its
    // child a nonzero scale. None of those keys reveals the parent.
    assert(load_scene_at(s,path,0,3) == "" && s.instances.len == 1);
    assert(s.instances[0].transform == Transform {});
    for t in [0.98,1.0,1.02,2.0,3.0,1.0] {
        assert(load_scene_at(s,path,4,t as f32) == "");
        assert(s.instances[0].transform == Transform {});
        if t <= 1.0 { assert(s.instances.len == 1); continue; }
        assert(s.instances.len == 2);
        let k: f32 = (t as f32 - 1.0)*0.5;
        let child = s.instances[1].transform;
        assert(near(child.scale,v(k,k,k)) && near(child.translation,v(9+k,0,0)));
    }
    check_retained(path);

    // The usual clip hides the parent at t=3. If its sibling is already
    // hidden, this would leave no visible mesh. Keep the last good pose.
    text.clear();
    document(text,false,"",hidden);
    let edge = "build/visibility-edge.gltf";
    assert(write_file(edge,text));
    assert(load_scene_at(s,edge,4,2.99) == "" && s.instances.len == 1);
    let previous = s.instances[0];
    for t in [3.0,3.01] {
        assert(load_scene_at(s,edge,4,t as f32) == "glTF pose has no visible mesh instances");
        assert(s.instances.len == 1 && s.instances[0] == previous);
    }
    text.clear();
    document(text,false,"",",\"scale\":[0,1,1]");
    assert(write_file(edge,text));
    assert(load_scene(s,edge) == "invalid glTF node transform");
}

fn check_errors(data: u8[>..]&) {
    let path = "build/pose.gltf";
    var s = Scene {};
    assert(load_scene_at(s,path,1,2) == "");
    let original = s.instances[1];
    let nan = binary::f32_of_bits(0x7fc00000);
    assert(load_scene_at(s,path,-1,0) != "");
    assert(load_scene_at(s,path,5,0) != "");
    assert(load_scene_at(s,path,0,nan) != "");
    assert(load_scene_at(s,"build/missing.obj",0,0) != "");
    var extra: u8[>..] = [];
    for mode in ["BAD","CUBICSPLINE"] {
        format(extra,",{\"samplers\":[{\"input\":1,\"output\":2,\"interpolation\":\"",mode,"\"}],");
        extra.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":1,\"path\":\"translation\"}}]}");
    }
    for target in ["weights","rotation","translation"] {
        extra.append(",{\"samplers\":[{\"input\":1,\"output\":2}],\"channels\":[");
        format(extra,"{\"sampler\":0,\"target\":{\"node\":1,\"path\":\"",target,"\"}},");
        extra.append("{\"sampler\":0,\"target\":{\"node\":1,\"path\":\"translation\"}}]}");
    }
    var text: u8[>..] = [];
    document(text,false,extra);
    assert(write_file("build/bad-pose.gltf",text));
    for i in 5..10 { assert(load_scene_at(s,"build/bad-pose.gltf",i,2) != ""); }
    for property in [",\"matrix\":[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]",",\"skin\":0"] {
        text.clear();
        document(text,false,"",property);
        assert(write_file("build/bad-node.gltf",text));
        assert(load_scene_at(s,"build/bad-node.gltf",3,2) != "");
    }
    // A duplicated timestamp and a zero-length rotation key are both
    // invalid even when seeking before the first key.
    for i in 4 { data[40+i] = data[36+i]; }
    assert(write_file("build/pose.bin",data));
    assert(load_scene_at(s,path,0,0) != "");
    data.clear();
    keys(data);
    for i in 84..100 { data[i] = 0; }
    assert(write_file("build/pose.bin",data));
    assert(load_scene_at(s,path,0,0) != "");
    data.clear();
    keys(data);
    data[46] = 192;
    data[47] = 127; // Quiet NaN as the first translation component.
    assert(write_file("build/pose.bin",data));
    assert(load_scene_at(s,path,0,1) != "");
    assert(s.instances.len == 2 && s.instances[1] == original && s.faces.len == 1);
    assert(load_scene(s,"build/bad-pose.gltf") == "");
    assert(s.instances[1].transform.translation == v(10,0,0));
    data.clear();
    keys(data);
    assert(write_file("build/pose.bin",data));
}

fn main() {
    var data: u8[>..] = [];
    keys(data);
    write_glb(data);
    var text: u8[>..] = [];
    document(text,false);
    assert(write_file("build/pose.bin",data));
    assert(write_file("build/pose.gltf",text));
    check_samples("build/pose.glb");
    check_samples("build/pose.gltf");
    check_retained("build/pose.glb");
    check_retained("build/pose.gltf");
    check_visibility();
    check_errors(data);
    print("asset animation tests passed");
}
