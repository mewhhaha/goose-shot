import shot from "../src";

fn triangle(m: Mesh&) {
    m.positions.append([float3_0,v(1,-1,0),v(1,0,-1)]);
    let n = normalize(v(1,1,1));
    m.normals.append([n,n,n]);
    m.uvs.append([float2_0,float2 { 1,0 },float2 { 0,1 }]);
    m.faces.push(int3 { 0,1,2 });
}

fn same(a: const Mesh&, b: const Mesh&) -> bool {
    a.positions == b.positions && a.normals == b.normals && a.uvs == b.uvs && a.faces == b.faces
}

fn assembly() {
    var part = Mesh {};
    triangle(part);
    var group = Mesh {};
    panel(group);
    // Scale, then a half turn about Z. The linear part is diag(2,-3,4).
    let pose = Transform { v(3,4,5),floatq { 0,0,1,0 },v(-2,3,4) };
    assert(append_transformed(group,part,pose) == "");
    assert(group.positions.len == 7 && group.faces.len == 3);
    assert(group.faces[2] == int3 { 4,6,5 } && group.uvs[4..] == part.uvs);
    assert(group.positions[4] == v(3,4,5) && group.positions[5] == v(5,7,5));
    assert(group.positions[6] == v(5,4,1));
    let normal = normalize(v(6,-4,3));
    for n in group.normals[4..] { assert(length_sq(n-normal) < 1e-10); }
    let a = group.positions[4];
    assert(dot(cross(group.positions[6]-a,group.positions[5]-a),normal) > 0.0);

    var s = Scene {};
    add_mesh(s,group);
    let id = add_mesh(s,part);
    instance(s,id,pose,Material {});
    var copy = Mesh {};
    panel(copy);
    assert(extract_mesh(copy,s,id) == "" && same(copy,part));
    copy.uvs[0].x = 0.5;
    assert(s.uvs[7] == float2_0 && part.uvs[0] == float2_0);
    assert(extract_mesh(copy,s,s.instances[0]) == "");
    assert(copy.positions == group.positions[4..] && copy.normals == group.normals[4..]);
    assert(copy.faces[0] == int3 { 0,2,1 });
    twist(copy,0.2);
    assert(copy.positions[1] != group.positions[5]);
    assert(extract_mesh(copy,s,id) == "" && same(copy,part));

    // Bad arguments and an overflow at the second vertex leave no partial part.
    assert(extract_mesh(copy,s,-1) != "" && extract_mesh(copy,s,2) != "");
    s.faces[3].x = 6;
    assert(extract_mesh(copy,s,id) != "");
    s.faces[3].x = 7;
    s.meshes[id].first_face = 4;
    assert(extract_mesh(copy,s,id) != "");
    s.meshes[id].first_face = 3;
    s.positions[8].x = 2e38;
    assert(extract_mesh(copy,s,s.instances[0]) != "" && same(copy,part));
    assert(append_transformed(copy,part,Transform { scale: v(0,1,1) }) != "");
    var bad = Mesh {};
    triangle(bad);
    bad.positions[1].x = 2e38;
    assert(append_transformed(copy,bad,pose) != "" && same(copy,part));
    bad.faces[0].z = 3;
    assert(append_transformed(copy,bad,Transform {}) != "");
    bad.uvs.pop();
    assert(append_transformed(copy,bad,Transform {}) != "" && same(copy,part));

    // Reusing the destination as the source must only visit the old faces.
    assert(append_transformed(group,group,at(v(0,0,1))) == "");
    assert(group.positions.len == 14 && group.faces.len == 6);
    assert(group.faces[5] == int3 { 11,13,12 } && group.positions[11] == v(3,4,6));
}

// Self-contained glTF. The parent moves from (1,2,3) to (5,2,1) over
// two seconds while the child mirrors its triangle about the YZ plane.
fn animated_prop() {
    var data: u8[>..] = [];
    for p in [float3_0,v(1,0,0),v(0,1,0)] { asset::write3(data,p); }
    for f in [0,0,1,0,0,1, 0,2] { binary::write_f32le(data,f); }
    asset::write3(data,v(1,2,3));
    asset::write3(data,v(5,2,1));
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":92,");
    text.append("\"uri\":\"data:application/octet-stream;base64,");
    base64::encode(text,data);
    text.append("\"}],\"bufferViews\":[{\"buffer\":0,\"byteLength\":36,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":36,\"byteLength\":24,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":60,\"byteLength\":32}],\"accessors\":[");
    text.append("{\"bufferView\":0,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[0,0,0],\"max\":[1,1,0]},");
    text.append("{\"bufferView\":1,\"componentType\":5126,\"count\":3,\"type\":\"VEC2\"},");
    text.append("{\"bufferView\":2,\"componentType\":5126,\"count\":2,\"type\":\"SCALAR\",\"min\":[0],\"max\":[2]},");
    text.append("{\"bufferView\":2,\"byteOffset\":8,\"componentType\":5126,\"count\":2,\"type\":\"VEC3\"}],");
    text.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"TEXCOORD_0\":1}}]}],");
    text.append("\"nodes\":[{\"children\":[1]},{\"mesh\":0,\"scale\":[-2,3,1]}],\"scenes\":[{\"nodes\":[0]}],\"scene\":0,");
    text.append("\"animations\":[{\"samplers\":[{\"input\":2,\"output\":3}],");
    text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"translation\"}}]}]}");
    let path = "build/assembly.gltf";
    assert(write_file(path,text));
    var s = Scene {};
    assert(load_scene_at(s,path,0,1.0) == "");
    let item = s.instances[0];
    var local = Mesh {};
    var posed = Mesh {};
    assert(extract_mesh(local,s,item.mesh) == "" && local.positions[1] == v(1,0,0));
    assert(extract_mesh(posed,s,item) == "");
    assert(posed.positions[0] == v(3,2,2) && posed.positions[1] == v(1,2,2));
    assert(posed.positions[2] == v(3,5,2) && posed.uvs == local.uvs);
    assert(posed.faces[0] == int3 { 0,2,1 });
    var assembled = Mesh {};
    assert(append_transformed(assembled,local,item.transform) == "" && same(assembled,posed));
    // The exported tangent basis must follow the mirrored U axis.
    var scene = Scene {};
    add_mesh(scene,posed);
    var stream: u8[>..] = [];
    asset::tangent_stream(scene,scene.meshes[0],stream);
    for i in 3 {
        assert(binary::f32_of_bits(binary::u32le(stream,16*i)) == -1.0);
        assert(binary::f32_of_bits(binary::u32le(stream,16*i+12)) == -1.0);
    }
    assert(save_mesh(posed,"build/assembly.glb") == "");
    assert(load_mesh(local,"build/assembly.glb") == "" && same(local,posed));
}

fn main() {
    assembly();
    animated_prop();
    print("mesh assembly tests passed");
}
