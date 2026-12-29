import interchange from "../src";

fn close3(a: float3, b: float3) -> bool { length_sq(a - b) < 0.0000001 }

fn triangle(m: Mesh&) {
    m.positions.append([v(0,0,0), v(1,0,0), v(0,1,0)]);
    m.normals.append([v(0,0,1), v(0,0,1), v(0,0,1)]);
    m.uvs.append([float2 { 0,1 }, float2 { 1,1 }, float2 { 0,0 }]);
    m.faces.push(int3 { 0,1,2 });
}

fn check_round_trip() {
    var m = Mesh {};
    triangle(m);
    var s = Scene {};
    let id = add_mesh(s, m);
    let coat = Material {
        albedo: v(0.5, 0.25, 0.125), roughness: 0.31, metallic: 0.7,
        emission: v(1, 2, 4), ior: 1.43, clearcoat: 0.75, coat_roughness: 0.25, transmission: 0.3,
    };
    instance(s, id, at(v(1,2,3)), coat);
    let q = normalize(floatq { 0, 0, 1, 1 });
    instance(s, id, Transform { v(-1.0,0,0), q, v(-2.0,3,1) }, Material {});
    s.instances.push(Instance { mesh: id, material: 0, transform: at(v(0,1,2)) });
    // The second mesh has nonzero first_vertex and first_face.
    m.positions[1] = v(2,0,0);
    let other = add_mesh(s, m);
    instance(s, other, Transform {}, Material {});
    var result = Scene {};
    result.camera.eye = v(12, 13, 14);
    for path in ["build/round.GLb", "build/round.gltf"] {
        assert(save_scene(s, path) == "");
        assert(load_scene(result, path) == "");
        assert(result.meshes.len == 2 && result.instances.len == 4 && result.materials.len == 3);
        assert(result.positions == s.positions && result.faces == s.faces);
        assert(result.normals == s.normals && result.uvs == s.uvs);
        assert(result.materials[0] == coat);
        assert(result.instances[0].mesh == result.instances[1].mesh);
        assert(result.instances[1].material == 1 && result.instances[2].material == 0);
        assert(result.camera.eye == v(12,13,14));
        assert(load_mesh(m, path) == "");
        assert(m.positions.len == 12 && m.faces.len == 4);
        assert(close3(m.positions[0], v(1,2,3)));
        assert(close3(m.positions[4], v(-1.0,-2.0,0)));
        assert(close3(m.positions[5], v(-4.0,0,0)));
        // A negative scale must reverse winding when transforms are baked.
        assert(m.faces[1] == int3 { 3, 5, 4 });
        assert(close3(m.normals[4], v(0,0,1)));
        assert(m.faces[3] == int3 { 9,10,11 } && m.positions[10] == v(2,0,0));
    }
    assert(save_scene(s, "build/round.obj") == "");
    assert(load_scene(result, "build/round.obj") == "");
    assert(result.meshes.len == 4 && result.instances.len == 4);
    assert(result.positions.len == 12 && result.faces.len == 4);
    assert(close3(result.positions[4], v(-4.0,0,0)));
    assert(result.uvs[0] == float2 { 0,1 });
    assert(save_mesh(m, "build/flat.glb") == "");
    assert(load_mesh(m, "build/flat.glb") == "");
    assert(m.faces.len == 4 && m.positions.len == 12);
    m.faces[0].x = -1;
    assert(save_mesh(m, "build/flat.glb") != "");
    assert(load_mesh(m, "build/flat.glb") == "" && m.faces[0].x == 0);
    assert(save_mesh(m, "build/unknown.fbx") != "");
}

fn check_obj() {
    var m = Mesh {};
    let path = "build/corners.obj";
    var source: u8[>..] = [];
    source.append("# Polygon with negative indices, CRLF and inline comment\r\n");
    source.append("v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvt 0 .25\nvn 0 0 1\n");
    source.append("f -4 -3 -2 -1 # quad\nf 1/1/1\t2//1 3/1/1");
    assert(write_file(path, source));
    assert(load_mesh(m, path) == "");
    assert(m.faces.len == 3 && m.positions.len == 7);
    assert(m.faces[1] == int3 { 0,2,3 });
    assert(m.uvs[4] == float2 { 0,0.75 });
    for n in m.normals { assert(n == v(0,0,1)); }
    for bad in ["v 0 0 0\nf 1 0 1", "v nan 2 4", "v 0 0 0\nf 1 1", "v 0 0 0\nf 1 1 -2"] {
        assert(write_file(path, bad));
        assert(load_mesh(m, path) != "");
        assert(m.positions.len == 7 && m.faces.len == 3);
    }
    // A fan would cross the gap in this U-shaped face.
    source.clear();
    source.append("v 0 0 0\nv 3 0 0\nv 3 3 0\nv 2 3 0\nv 2 1 0\nv 1 1 0\nv 1 3 0\nv 0 3 0\n");
    source.append("f 1 2 3 4 5 6 7 8");
    assert(write_file(path, source));
    assert(load_mesh(m, path) == "");
    assert(m.faces.len == 6);
    var area: f32 = 0.0;
    for f in m.faces {
        let a = m.positions[f.x];
        let twice = cross(m.positions[f.y] - a, m.positions[f.z] - a).z;
        assert(twice > 0.0);
        area += twice * 0.5;
    }
    assert(area == 7.0);
}

fn check_glb_errors() {
    var data: u8[>..] = [];
    assert(read_file("build/round.GLb", data));
    var scene = Scene {};
    assert(load_scene(scene, "build/round.GLb") == "");
    let file = "build/invalid.glb";
    for n in [0, 4, 12, 17, 24, data.len - 1] {
        assert(write_file(file, data[..n]));
        assert(load_scene(scene, file) != "");
    }
    for offset in [0, 4, 8, 12, 16] {
        let saved = data[offset];
        data[offset] = 255;
        assert(write_file(file, data));
        assert(load_scene(scene, file) != "");
        data[offset] = saved;
    }
    let bin = 28 + binary::u32le(data, 12);
    data[bin + 96] = 254;
    assert(write_file(file, data));
    assert(load_scene(scene, file) != "");
    assert(scene.positions.len == 6 && scene.instances.len == 4);
}

// A hand-authored local glTF fixture exercises features beyond the writer.
// The four vertices start at zero. Three sparse overrides form a square.
fn check_gltf() {
    var data: u8[>..] = [1,2,3,0];
    for p in [v(1,0,0), v(0,1,0), v(1,1,0)] { asset::write3(data, p); }
    data.append([0,0,0,0, 255,0,0,0, 0,255,0,0, 255,255,0,0]);
    data.append([0,1,3,2]);
    let bin = "build/interchange sample.bin";
    let path = "build/external.gltf";
    assert(write_file(bin, data));
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"uri\":\"interchange%20sample.bin\",\"byteLength\":60}],");
    text.append("\"bufferViews\":[{\"buffer\":0,\"byteLength\":3},{\"buffer\":0,\"byteOffset\":4,\"byteLength\":36},");
    text.append("{\"buffer\":0,\"byteOffset\":40,\"byteLength\":16,\"byteStride\":4},{\"buffer\":0,\"byteOffset\":56,\"byteLength\":4}],");
    text.append("\"accessors\":[{\"componentType\":5126,\"count\":4,\"type\":\"VEC3\",\"min\":[0,0,0],\"max\":[1,1,0],");
    text.append("\"sparse\":{\"count\":3,\"indices\":{\"bufferView\":0,\"componentType\":5121},\"values\":{\"bufferView\":1}}},");
    text.append("{\"bufferView\":2,\"componentType\":5121,\"normalized\":true,\"count\":4,\"type\":\"VEC2\"},");
    text.append("{\"bufferView\":3,\"componentType\":5121,\"count\":4,\"type\":\"SCALAR\"}],");
    text.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"TEXCOORD_0\":1},\"mode\":5},");
    text.append("{\"attributes\":{\"POSITION\":0},\"mode\":6,\"indices\":2}]}],");
    text.append("\"nodes\":[{\"children\":[1],\"translation\":[1,2,3],\"scale\":[2,3,1]},");
    text.append("{\"mesh\":0,\"rotation\":[0,0,0.38268343,0.92387953]},{\"mesh\":0}],");
    text.append("\"scenes\":[{\"nodes\":[2]},{\"nodes\":[0]}],\"scene\":1}");
    assert(write_file(path, text));
    var m = Mesh {};
    assert(load_mesh(m, path) == "");
    assert(m.faces.len == 4 && m.positions.len == 8);
    assert(m.faces[0] == int3 { 0,1,2 } && m.faces[1] == int3 { 2,1,3 });
    assert(m.faces[2] == int3 { 4,5,7 } && m.faces[3] == int3 { 4,7,6 });
    assert(close3(m.positions[0], v(1,2,3)));
    assert(close3(m.positions[1], v(2.41421356,4.12132034,3)));
    assert(m.uvs[1] == float2 { 1,0 } && m.uvs[2] == float2 { 0,1 });
    for normal in m.normals { assert(close3(normal, v(0,0,1))); }
    data[2] = 2;
    assert(write_file(bin, data));
    assert(load_mesh(m, path) != "" && m.positions.len == 8);
    data[2] = 3;
    assert(write_file(bin, data));
    var dest: u8[>..] = [];
    assert(!asset::local_uri(path, "%2e%2e/outside.bin", dest));
    dest.clear();
    assert(!asset::local_uri(path, "https://example.org/buffer.bin", dest));
}

fn main() {
    check_round_trip();
    check_obj();
    check_glb_errors();
    check_gltf();
    print("interchange tests passed");
}
