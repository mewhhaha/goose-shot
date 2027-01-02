import interchange from "../src";

fn near(a: float3, b: float3) -> bool { length_sq(a-b) < 1e-9 }

// An interleaved triangle bends at one corner via a sparse displacement.
// A second target translates all three vertices along Y.
fn make_data(data: u8[>..]&) {
    for p in [v(0,0,0),v(1,0,0),v(0,1,0)] {
        asset::write3(data,p);
        asset::write3(data,v(0,0,1));
    }
    data.append([1,0,0,0]);
    asset::write3(data,v(0,0,1));
    for i in 3 { asset::write3(data,v(-0.70710678,0,-0.29289322)); }
    for i in 3 { asset::write3(data,v(0,2,0)); }
    for t in [1,3] { binary::write_f32le(data,t); }
    for w in [0.0,0,1,0.5] { binary::write_f32le(data,w as f32); }
    data.append([0,127,128,0]); // Signed normalized STEP keys.
    // CUBICSPLINE triples contain two-lane tangents and weights.
    for w in [0.0,0, 0,0, 1,2, -1,-1, 1,0.5, 0,0] { binary::write_f32le(data,w as f32); }
    asset::write3(data,v(0,0,0));
    asset::write3(data,v(0,2,0));
    assert(data.len == 260);
}

fn fixture(path: const u8[:], variant: const u8[:] = "") {
    var text: u8[>..] = [];
    let uv = variant == "uv";
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":260,\"uri\":\"morph.bin\"}");
    if uv { text.append(",{\"byteLength\":24,\"uri\":\"morph-uv.bin\"}"); }
    text.append("],");
    text.append("\"bufferViews\":[{\"buffer\":0,\"byteLength\":72,\"target\":34962,\"byteStride\":24},");
    text.append("{\"buffer\":0,\"byteOffset\":72,\"byteLength\":1},{\"buffer\":0,\"byteOffset\":76,\"byteLength\":12},");
    text.append("{\"buffer\":0,\"byteOffset\":88,\"byteLength\":36,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":124,\"byteLength\":36,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":160,\"byteLength\":100}");
    if uv {
        text.append(",{\"buffer\":1,\"byteLength\":12,\"byteStride\":4,\"target\":34962},");
        text.append("{\"buffer\":1,\"byteOffset\":12,\"byteLength\":12,\"byteStride\":4,\"target\":34962}");
    }
    text.append("],\"accessors\":[");
    let vertices = if variant == "oversized" { 4294967295 } else { 3 };
    format(text,"{\"bufferView\":0,\"componentType\":5126,\"count\":",vertices,",\"type\":\"VEC3\",\"min\":[0,0,0],\"max\":[1,1,0]},");
    text.append("{\"bufferView\":0,\"byteOffset\":12,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\"},");
    text.append("{\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[0,0,0],\"max\":[0,0,1],");
    text.append("\"sparse\":{\"count\":1,\"indices\":{\"bufferView\":1,\"componentType\":5121},\"values\":{\"bufferView\":2}}},");
    text.append("{\"bufferView\":3,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\"},");
    text.append("{\"bufferView\":4,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[0,2,0],\"max\":[0,2,0]},");
    text.append("{\"bufferView\":5,\"componentType\":5126,\"count\":2,\"type\":\"SCALAR\",\"min\":[1],\"max\":[3]},");
    text.append("{\"bufferView\":5,\"byteOffset\":8,\"componentType\":5126,\"count\":4,\"type\":\"SCALAR\"},");
    text.append("{\"bufferView\":5,\"byteOffset\":24,\"componentType\":5120,\"normalized\":true,\"count\":4,\"type\":\"SCALAR\"},");
    text.append("{\"bufferView\":5,\"byteOffset\":28,\"componentType\":5126,\"count\":12,\"type\":\"SCALAR\"},");
    text.append("{\"bufferView\":5,\"byteOffset\":76,\"componentType\":5126,\"count\":2,\"type\":\"VEC3\"}");
    if uv {
        text.append(",{\"bufferView\":6,\"componentType\":5121,\"normalized\":true,\"count\":3,\"type\":\"VEC2\"},");
        text.append("{\"bufferView\":7,\"componentType\":5120,\"normalized\":true,\"count\":3,\"type\":\"VEC2\"}");
    }
    text.append("],");
    text.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0");
    if variant != "mixed" && variant != "missing" { text.append(",\"NORMAL\":1"); }
    if uv { text.append(",\"TEXCOORD_0\":10"); }
    text.append("},\"targets\":[");
    if variant == "too-many" { for i in 255 { text.append("{},"); } }
    text.append("{\"POSITION\":2");
    if uv { text.append(",\"TEXCOORD_0\":11"); }
    if variant != "mixed" { text.append(",\"NORMAL\":3"); }
    if variant == "target" { text.append("},{\"POSITION\":9}]}"); }
    else { text.append("},{\"POSITION\":4}]}"); }
    if variant == "mixed" { text.append(",{\"attributes\":{\"POSITION\":0}}"); }
    if variant == "count" { text.append(",{\"attributes\":{\"POSITION\":0},\"targets\":[{}]}"); }
    if variant == "zero" { text.append("]}],"); }
    else if variant == "defaults" { text.append("],\"weights\":[1]}],"); }
    else { text.append("],\"weights\":[0.5,0.25]}],"); }
    text.append("\"nodes\":[{\"mesh\":0},{\"mesh\":0,\"translation\":[3,0,0],\"weights\":[1,0]},{\"mesh\":0,");
    if variant == "node" { text.append("\"weights\":[1],"); }
    else { text.append("\"weights\":[0.5,0.25],"); }
    text.append("\"translation\":[-3,0,0]}],\"scenes\":[{\"nodes\":[0,1,2]}],\"scene\":0,");
    let output = if variant == "keys" { 5 } else { 6 };
    format(text,"\"animations\":[{\"samplers\":[{\"input\":5,\"output\":",output,"},{\"input\":5,\"output\":9}],");
    text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"weights\"}},");
    let node = if variant == "duplicate" { 0 } else { 2 };
    format(text,"{\"sampler\":0,\"target\":{\"node\":",node,",\"path\":\"weights\"}},");
    text.append("{\"sampler\":1,\"target\":{\"node\":0,\"path\":\"translation\"}}]},");
    text.append("{\"samplers\":[{\"input\":5,\"output\":7,\"interpolation\":\"STEP\"}],");
    text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"weights\"}}]},");
    text.append("{\"samplers\":[{\"input\":5,\"output\":8,\"interpolation\":\"CUBICSPLINE\"}],");
    text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"weights\"}}]}]}");
    assert(write_file(path,text));
}

fn check_pose(s: const Scene&, item: i64, bend: f32, lift: f32) {
    let r = s.meshes[s.instances[item].mesh];
    let i = r.first_vertex;
    assert(near(s.positions[i],v(0,2*lift,0)));
    assert(near(s.positions[i+1],v(1,2*lift,bend)));
    assert(near(s.positions[i+2],v(0,1+2*lift,0)));
    let n = normalize(v(-0.70710678*bend,0,1-0.29289322*bend));
    assert(near(s.normals[i+1],n));
}

fn main() {
    var data: u8[>..] = [];
    make_data(data);
    let path = "build/morph.gltf";
    assert(write_file("build/morph.bin",data));
    fixture(path);
    var s = Scene {};
    s.camera.eye = v(5,6,7);
    assert(load_scene(s,path) == "");
    assert(s.instances.len == 3 && s.meshes.len == 2);
    assert(s.instances[0].mesh == s.instances[2].mesh);
    check_pose(s,0,0.5,0.25);
    check_pose(s,1,1,0);
    var flat = Mesh {};
    assert(load_mesh(flat,path) == "");
    assert(near(flat.positions[1],v(1,0.5,0.5)));
    assert(near(flat.positions[4],v(4,0,1)));

    assert(load_scene_at(s,path,0,-1) == "");
    check_pose(s,0,0,0);
    assert(load_scene_at(s,path,0,2.5) == "");
    check_pose(s,0,0.75,0.375);
    check_pose(s,1,1,0);
    check_pose(s,2,0.75,0.375);
    assert(s.instances[0].mesh == s.instances[2].mesh && s.meshes.len == 2);
    assert(near(s.instances[0].transform.translation,v(0,1.5,0)));
    assert(save_scene(s,"build/morph-pose.glb") == "");
    assert(load_mesh(flat,"build/morph-pose.glb") == "");
    assert(near(flat.positions[1],v(1,2.25,0.75)));
    assert(load_scene_at(s,path,1,2.999) == "");
    check_pose(s,0,0,1);
    assert(load_scene_at(s,path,1,3) == "");
    check_pose(s,0,-1,0);
    check_pose(s,2,0.5,0.25);
    // At the midpoint the two-second tangent contributions are 0.5 and 0.75.
    assert(load_scene_at(s,path,2,2) == "");
    check_pose(s,0,1,1);
    assert(load_scene_at(s,path,2,10) == "");
    check_pose(s,0,1,0.5);

    // Every failure leaves the last successful pose intact.
    let bad = "build/morph-variant.gltf";
    for variant in ["keys","duplicate","defaults","node","target","count","missing","oversized","too-many"] {
        fixture(bad,variant);
        let error = load_scene_at(s,bad,0,1);
        assert(error != "");
        if variant == "too-many" { assert(error == "glTF mesh exceeds 256 morph targets"); }
        check_pose(s,0,1,0.5);
    }
    data[178] = 192;
    data[179] = 127; // Non-finite second animation key.
    assert(write_file("build/morph.bin",data));
    assert(load_scene_at(s,path,0,1) != "");
    check_pose(s,0,1,0.5);
    data.clear();
    make_data(data);
    data[86] = 192;
    data[87] = 127; // NaN displacement on a sparse vertex, even at zero weight.
    assert(write_file("build/morph.bin",data));
    assert(load_scene_at(s,path,0,1) != "");
    check_pose(s,0,1,0.5);
    data.clear();
    make_data(data);
    assert(write_file("build/morph.bin",data));
    fixture(bad,"zero");
    assert(load_scene(s,bad) == "");
    check_pose(s,0,0,0);
    check_pose(s,1,1,0);
    let uv: u8[24] = [255,0,0,0, 0,255,0,0, 0,0,0,0, 128,127,0,0, 127,0,0,0, 0,0,0,0];
    assert(write_file("build/morph-uv.bin",uv));
    fixture(bad,"uv");
    assert(load_scene(s,bad) == "");
    let start = s.meshes[s.instances[0].mesh].first_vertex;
    assert(s.uvs[start] == float2 { 0.5,0.5 } && s.uvs[start+1] == float2 { 0.5,1.0 });
    fixture(bad,"mixed");
    assert(load_scene(s,bad) == "");
    assert(s.instances.len == 6 && s.meshes.len == 3);
    let i = s.meshes[s.instances[0].mesh].first_vertex;
    let j = s.meshes[s.instances[1].mesh].first_vertex;
    assert(near(s.normals[i],normalize(v(-0.5,0,1))));
    assert(near(s.normals[j],v(0,0,1)));
    assert(s.instances[1].mesh == s.instances[3].mesh && s.camera.eye == v(5,6,7));
    print("glTF morph tests passed");
}
