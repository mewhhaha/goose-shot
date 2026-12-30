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
    let shared = add_material(s, coat);
    assert(shared == 0);
    instance(s, id, at(v(1,2,3)), shared);
    let q = normalize(floatq { 0, 0, 1, 1 });
    instance(s, id, Transform { v(-1.0,0,0), q, v(-2.0,3,1) }, Material {});
    instance(s, id, at(v(0,1,2)), shared);
    // The second mesh has nonzero first_vertex and first_face.
    m.positions[1] = v(2,0,0);
    let other = add_mesh(s, m);
    instance(s, other, Transform {}, Material {});
    // Equal Material values passed by value still receive independent slots.
    assert(s.materials.len == 3 && s.instances[1].material != s.instances[3].material);
    s.materials[shared].roughness = 0.62;
    var result = Scene {};
    result.camera.eye = v(12, 13, 14);
    for path in ["build/round.GLb", "build/round.gltf"] {
        assert(save_scene(s, path) == "");
        assert(load_scene(result, path) == "");
        assert(result.meshes.len == 2 && result.instances.len == 4 && result.materials.len == 3);
        assert(result.positions == s.positions && result.faces == s.faces);
        assert(result.normals == s.normals && result.uvs == s.uvs);
        assert(result.materials[0] == s.materials[shared]);
        assert(result.instances[0].material == result.instances[2].material);
        assert(result.instances[0].mesh == result.instances[2].mesh);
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
    instance(s, id, Transform {}, s.materials.len as i32);
    assert(asset::check_scene(s) != "");
}

fn check_obj_normals() {
    let path = "build/smoothing.obj";
    let vertices = "v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 2\nvt 0 0\nvt 1 0\nvn 1 0 0\n";
    let z = v(0,0,1);
    let y = v(0,1,0);
    var m = Mesh {};
    var source: u8[>..] = [];
    // Perpendicular triangles. The second has twice the first one's area.
    for faces in ["f 1 2 3\nf 1 4 2", "s off\nf 1 2 3\ns 0\nf 1 4 2",
                  "s 3\nf 1 2 3\ns 4\nf 1 4 2", "s 1\nf 1 2 3\ns off\nf 1 4 2"] {
        source.clear();
        source.append(vertices);
        source.append(faces);
        assert(write_file(path, source) && load_mesh(m, path) == "");
        assert(m.positions.len == 6 && m.faces.len == 2);
        for i in 3 { assert(m.normals[i] == z && m.normals[i+3] == y); }
    }
    assert(save_mesh(m, "build/obj-hard.glb") == "");
    assert(load_mesh(m, "build/obj-hard.glb") == "");
    assert(m.normals[m.faces[0].x] == z && m.normals[m.faces[1].x] == y);

    // Sharing a position across a UV seam still gives a single smooth normal.
    source.clear();
    source.append(vertices);
    source.append("s on\nf 1/1 2 3\ns 1 # same group\nf 1/2 4 2\n");
    assert(write_file(path, source) && load_mesh(m, path) == "");
    let smooth = normalize(v(0,2,1));
    assert(m.positions.len == 5 && m.uvs[0] != m.uvs[3]);
    for i in [0,1,3] { assert(close3(m.normals[i], smooth)); }
    assert(m.normals[2] == z && m.normals[4] == y);

    // Explicit normals take precedence even on a partially specified face.
    source.clear();
    source.append(vertices);
    source.append("s 8\nf 1//1 2 3\ng side\nf 1 4 2");
    assert(write_file(path, source) && load_mesh(m, path) == "");
    assert(m.positions.len == 6 && m.normals[0] == v(1,0,0));
    assert(close3(m.normals[1], smooth) && close3(m.normals[5], smooth));
    assert(m.normals[2] == z && m.normals[3] == y);
    assert(write_file(path, "s -1\nv 0 0 0\nf 1 1 1"));
    assert(load_mesh(m, path) != "" && m.positions.len == 6);

    // Collinear leading corners cannot determine this pentagon's normal.
    assert(write_file(path, "v 0 0 0\nv 1 0 0\nv 2 0 0\nv 2 0 1\nv 0 0 1\nf 1 2 3 4 5"));
    assert(load_mesh(m, path) == "" && m.faces.len == 3);
    for n in m.normals { assert(n == v(0,-1,0)); }
    assert(write_file(path, "v 0 0 0\nf 1 1 1"));
    assert(load_mesh(m, path) == "" && m.normals[0] == z);
}

fn check_obj() {
    check_obj_normals();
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

fn check_image_maps() {
    var m = Mesh {};
    triangle(m);
    var s = Scene {};
    let id = add_mesh(s, m);
    let checker = pattern_texture(s, Pattern { kind: PatternKind.Checker });
    var pixels: u8[>..] = [];
    // Every sRGB code should survive the actual linear scene representation.
    for i in 256 { pixels.append([i as u8, (255-i) as u8, (i % 31) as u8]); }
    let tex, err = texture_rgb(s, 16, 16, pixels);
    assert(err == "" && tex == 1);
    let paint = Material {
        albedo: v(0.9, 0.7, 0.5), texture: tex, uv_scale: float2 { 2, 0.5 },
        uv_offset: float2 { -0.5, 0.25 }, uv_rotation: -0.375,
    };
    instance(s, id, Transform {}, paint);
    let mirror = Transform { v(1,2,3), floatq { 0,0.6,0,0.8 }, v(1,-2.0,3) };
    instance(s, id, mirror, Material { texture: tex });
    instance(s, id, at(v(4,5,6)), Material { texture: checker });
    var copy = Scene {};
    // The existing environment follows unrelated texels in the buffer.
    let old, old_error = texture_rgb(copy, 1, 1, [1,2,3]);
    let sky, sky_error = texture_linear(copy, 2, 1, [v(2,3,4), v(5,6,7)]);
    assert(old_error == "" && old == 0 && sky_error == "" && sky == 1);
    copy.environment_texture = sky;
    copy.environment_rotation = 0.75;
    copy.environment_strength = 1.5;
    for path in ["build/paint.glb", "build/paint.gltf"] {
        assert(save_scene(s, path) == "");
        assert(load_scene(copy, path) == "");
        assert(copy.textures.len == 2 && copy.texels.len == 258);
        assert(copy.environment_texture == 0 && copy.environment_rotation == 0.75);
        assert(copy.environment_strength == 1.5 && copy.texels[0] == v(2,3,4) && copy.texels[1] == v(5,6,7));
        assert(copy.texels[2..] == s.texels);
        assert(copy.materials[0] == paint && copy.materials[1].texture == 1);
        assert(copy.materials[2].texture == -1);
        assert(copy.instances[1].transform == mirror);
        // Restoring the same model on a later frame must rebase
        // map indices on the panorama exactly once.
        var retained = Scene {};
        let result = with_input(retained,path,-1) { doc =>
            for i in 3 {
                assert(apply_model(copy,retained) == "");
                assert(copy.materials[0] == paint && retained.materials[0].texture == 0);
                assert(copy.textures.len == 2 && copy.texels[2..] == s.texels);
            }
        };
        assert(result == "");
        assert(copy.uvs == s.uvs);
        let uv = float2 { 0.3, 0.4 };
        assert(material_color(copy, copy.materials[0], uv, float3_0) == material_color(s, paint, uv, float3_0));
    }
    // A bad model map cannot replace a working file or destroy a scene.
    s.materials[0].texture = 9;
    assert(save_scene(s, "build/paint.glb") != "");
    assert(load_scene(copy, "build/paint.glb") == "");
    var bytes: u8[>..] = [];
    assert(read_file("build/paint.glb", bytes));
    // The PNG follows a padded triangle in the GLB binary chunk.
    let image = 28 + binary::u32le(bytes, 12) + 104;
    assert(bytes[image+12..image+16] == "IHDR");
    bytes[image+29] ^= 1;
    assert(write_file("build/bad-paint.glb", bytes));
    assert(load_scene(copy, "build/bad-paint.glb") != "");
    assert(copy.textures.len == 2 && copy.materials[0] == paint && copy.texels[2..] == s.texels);
    assert(load_mesh(m, "build/bad-paint.glb") == "" && m.faces.len == 3);
}

fn check_image_uris() {
    var png_bytes: u8[>..] = [];
    png::encode(png_bytes, 2, 1, [255,0,0, 0,255,0]);
    assert(write_file("build/paint swatch.png", png_bytes));
    var data_uri: u8[>..] = [];
    data_uri.append("data:image/png;base64,");
    base64::encode(data_uri, png_bytes);

    var bin: u8[>..] = [];
    for p in [v(0,0,0), v(1,0,0), v(0,1,0)] { asset::write3(bin, p); }
    for p in [float2 { 0.25, 0.5 }, float2 { 0.75, 0.5 }, float2 { 0.5, 0.5 }] {
        binary::write_f32le(bin, p.x);
        binary::write_f32le(bin, p.y);
    }
    assert(write_file("build/maps.bin", bin));
    let path = "build/maps.gltf";
    var s = Scene {};
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"extensionsRequired\":[\"KHR_texture_transform\"],");
    text.append("\"extensionsUsed\":[\"KHR_texture_transform\"],\"buffers\":[{\"uri\":\"maps.bin\",\"byteLength\":60}],");
    text.append("\"bufferViews\":[{\"buffer\":0,\"byteLength\":36},{\"buffer\":0,\"byteOffset\":36,\"byteLength\":24}],");
    text.append("\"accessors\":[{\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"bufferView\":0},");
    text.append("{\"componentType\":5126,\"count\":3,\"type\":\"VEC2\",\"bufferView\":1}],");
    text.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"TEXCOORD_1\":1},\"material\":0}]}],");
    text.append("\"nodes\":[{\"mesh\":0,\"rotation\":[0,0,0.707,0.707]}],\"scenes\":[{\"nodes\":[0]}],");
    text.append("\"materials\":[{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0,\"extensions\":{");
    text.append("\"KHR_texture_transform\":{\"texCoord\":1,\"offset\":[0.5,0]}}}}}],");
    text.append("\"textures\":[{\"source\":0}],\"images\":[{\"uri\":\"");
    let start = text.len;
    for uri in ["paint%20swatch.png", data_uri[..], "optional.webp",
                "%2e%2e/outside.png", "data:image/png;base64,YQ=="] {
        text.resize(start);
        text.append(uri);
        text.append("\"}]}");
        assert(write_file(path, text));
        let err = load_scene(s, path);
        var geometry = Mesh {};
        assert(load_mesh(geometry, path) == "" && geometry.uvs[0] == float2 { 0.25, 0.5 });
        if uri == "optional.webp" {
            assert(err == "" && s.textures.len == 0 && s.materials[0].texture == -1);
        } else if uri == "paint%20swatch.png" || uri == data_uri {
            assert(err == "" && s.textures.len == 1 && s.texels.len == 2);
            assert(s.uvs[0] == float2 { 0.25, 0.5 });
            assert(material_color(s, s.materials[0], s.uvs[0], float3_0) == v(0,1,0));
        } else { assert(err != ""); }
    }
}

fn check_pbr_maps() {
    var m = Mesh {};
    triangle(m);
    var s = Scene {};
    let mesh = add_mesh(s, m);
    var ramp: u8[>..] = [];
    for i in 256 { ramp.append([i as u8, (255-i) as u8, (i % 31) as u8]); }
    let base, e0 = texture_rgb(s, 1, 1, [15,90,175]);
    let normal, e1 = texture_rgb(s, 2, 1, [128,128,255,200,119,211], false);
    let packed, e2 = texture_rgb(s, 16, 16, ramp, false);
    let glow, e3 = texture_rgb(s, 1, 1, [207,250,116]);
    assert(e0 == "" && e1 == "" && e2 == "" && e3 == "");
    let paint = Material {
        albedo: v(0.7,0.6,0.5), metallic: 0.9, roughness: 0.4,
        emission: v(2,1,0.25), clearcoat: 0.75, coat_roughness: 0.5, transmission: 0.375,
        texture: base, uv_scale: float2 { 2,0.5 },
        uv_offset: float2 { -0.4,0.2 }, uv_rotation: 0.36,
        normal_texture: normal, normal_scale: -0.75,
        metallic_roughness_texture: packed, emission_texture: glow,
        clearcoat_texture: packed, coat_roughness_texture: packed, transmission_texture: normal,
    };
    instance(s, mesh, at(v(0,0,2)), paint);
    instance(s, mesh, Transform { scale: v(-1.0,2,1) }, paint);
    var copy = Scene {};
    let env, err = texture_linear(copy, 1, 1, [v(5,6,7)]);
    assert(err == "");
    copy.environment_texture = env;
    for file in ["build/slots.glb", "build/slots.gltf"] {
        assert(save_scene(s, file) == "");
        assert(load_scene(copy, file) == "");
        assert(copy.textures.len == 5 && copy.texels[1..] == s.texels);
        assert(copy.environment_texture == 0 && copy.texels[0] == v(5,6,7));
        var shifted = paint;
        shifted.texture++;
        shifted.normal_texture++;
        shifted.metallic_roughness_texture++;
        shifted.emission_texture++;
        shifted.clearcoat_texture++;
        shifted.coat_roughness_texture++;
        shifted.transmission_texture++;
        assert(copy.materials[0] == shifted && copy.materials[1] == shifted);
        assert(copy.instances[0].mesh == copy.instances[1].mesh);
        assert(copy.instances[1].transform.scale == v(-1.0,2,1));
    }

    // The same linear scene image used in two transfer curves needs two
    // different PNG byte streams. Each stream can still serve two slots.
    var dual = Scene {};
    let shared, ok = texture_linear(dual, 1, 1, [v(0.5,0.25,1.0)]);
    assert(ok == "");
    instance(dual, add_mesh(dual, m), Transform {}, Material {
        texture: shared, normal_texture: shared, metallic_roughness_texture: shared,
        emission_texture: shared, emission: float3_1,
    });
    let path = "build/two-curves.glb";
    var result = Scene {};
    assert(save_scene(dual, path) == "" && load_scene(result, path) == "");
    let mat = result.materials[0];
    assert(result.textures.len == 2 && result.texels.len == 2);
    assert(mat.texture == 0 && mat.emission_texture == 0);
    assert(mat.normal_texture == 1 && mat.metallic_roughness_texture == 1);
    assert(close3(result.texels[0], v(0.50288646,0.25015828,1)));
    assert(close3(result.texels[1], v(128,64,255)/255.0));
    dual.materials[0].normal_texture = 5;
    assert(save_scene(dual, path) != "" && load_scene(result, path) == "");
}

// Reuse a textured triangle. Mark the extension with a map as optional
// while keeping the other required, then require both on the same asset.
fn check_required_maps(prefix: const u8[:]) {
    let path = "build/required-maps.gltf";
    let all = "\"KHR_materials_transmission\",\"KHR_materials_clearcoat\",\"KHR_materials_ior\",\"KHR_materials_emissive_strength\"";
    var s = Scene {};
    for slot, i in ["", "transmissionTexture", "clearcoatTexture", "clearcoatRoughnessTexture", "clearcoatNormalTexture"] {
        for required in [false,true] {
            var text: u8[>..] = [];
            text.append(prefix);
            let names = if required { all } else if i == 1 { "\"KHR_materials_clearcoat\"" }
                        else { "\"KHR_materials_transmission\"" };
            format(text, "\"extensionsUsed\":[",all,"],\"extensionsRequired\":[",names,"],");
            text.append("\"materials\":[{\"emissiveFactor\":[1,0,0],\"extensions\":{");
            text.append("\"KHR_materials_ior\":{\"ior\":1.25},\"KHR_materials_emissive_strength\":{\"emissiveStrength\":2},");
            text.append("\"KHR_materials_transmission\":{\"transmissionFactor\":0.5");
            if i == 1 { format(text,",\"",slot,"\":{\"index\":0}"); }
            text.append("},\"KHR_materials_clearcoat\":{\"clearcoatFactor\":0.75,\"clearcoatRoughnessFactor\":0.25");
            if i > 1 { format(text,",\"",slot,"\":{\"index\":0}"); }
            text.append("}}}]}");
            assert(write_file(path,text));
            let unsupported = required && slot == "clearcoatNormalTexture";
            if unsupported { s.instances[0].transform.translation = v(5,6,7); }
            let err = load_scene(s,path);
            if unsupported {
                assert(err == "unsupported clearcoatNormalTexture in required KHR_materials_clearcoat");
                assert(s.instances[0].transform.translation == v(5,6,7));
                var mesh = Mesh {};
                assert(load_mesh(mesh,path) == "" && mesh.faces.len == 1);
            } else { assert(err == ""); }
            let mapped = i >= 1 && i <= 3;
            assert(s.instances.len == 1 && s.textures.len == (if mapped { 1 } else { 0 }));
            let m = s.materials[0];
            assert(m.transmission == 0.5 && m.clearcoat == 0.75 && m.coat_roughness == 0.25);
            assert(m.ior == 1.25 && m.emission == v(2,0,0));
            let sample = sample_material(s,m,float2_0,float3_0);
            let red: f32 = 128.0/255.0;
            let green: f32 = 64.0/255.0;
            let expected = v(if i == 1 { 0.5*red } else { 0.5 },
                             if i == 2 { 0.75*red } else { 0.75 },
                             if i == 3 { 0.25*green } else { 0.25 });
            assert(close3(v(sample.transmission,sample.clearcoat,sample.coat_roughness),expected));
        }
    }
    // Extension textures must share the UV transform, even without a base map.
    for bad in ["{\"index\":1}",
                "{\"index\":0,\"extensions\":{\"KHR_texture_transform\":{\"rotation\":1}}}"] {
        var text: u8[>..] = [];
        text.append(prefix);
        text.append("\"materials\":[{\"extensions\":{\"KHR_materials_clearcoat\":{\"clearcoatTexture\":{\"index\":0}},");
        format(text,"\"KHR_materials_transmission\":{\"transmissionTexture\":",bad,"}}}]}");
        assert(write_file(path,text));
        assert(load_scene(s,path) != "" && s.instances[0].transform.translation == v(5,6,7));
        var mesh = Mesh {};
        assert(load_mesh(mesh,path) == "" && mesh.faces.len == 1);
    }
    for list in ["\"KHR_materials_clearcoat\"", "[0]", "[\"EXT_unknown\"]"] {
        var text: u8[>..] = [];
        text.append(prefix);
        format(text, "\"extensionsRequired\":",list,",\"materials\":[{}]}");
        assert(write_file(path,text));
        assert(load_scene(s,path) != "");
    }
}

fn check_unlit() {
    // UV0 is constant. The unlit base map uses a transformed UV1 instead.
    var bin: u8[>..] = [];
    for p in [v(0,0,0),v(1,0,0),v(0,1,0)] { asset::write3(bin,p); }
    for i in 6 { binary::write_f32le(bin,0); }
    for x in [0,0,1,0,0,1] { binary::write_f32le(bin,x); }
    assert(write_file("build/unlit.bin",bin));
    var png_bytes: u8[>..] = [];
    png::encode(png_bytes,2,1,[128,64,255,255,0,0]);
    assert(write_file("build/unlit.png",png_bytes));
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"uri\":\"unlit.bin\",\"byteLength\":84}],");
    text.append("\"bufferViews\":[{\"buffer\":0,\"byteLength\":36,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":36,\"byteLength\":24,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":60,\"byteLength\":24,\"target\":34962}],");
    text.append("\"accessors\":[{\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"bufferView\":0,");
    text.append("\"min\":[0,0,0],\"max\":[1,1,0]},");
    for i in [1,2] {
        if i == 2 { text.push(','); }
        format(text,"{\"componentType\":5126,\"count\":3,\"type\":\"VEC2\",\"bufferView\":",i,"}");
    }
    text.append("],\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"TEXCOORD_0\":1,\"TEXCOORD_1\":2},\"material\":0}]}],");
    text.append("\"nodes\":[{\"mesh\":0}],\"scenes\":[{\"nodes\":[0]}],\"scene\":0,");
    text.append("\"textures\":[{\"source\":0}],\"images\":[{\"uri\":\"unlit.png\"}],");
    text.append("\"extensionsUsed\":[\"KHR_materials_unlit\",\"KHR_texture_transform\"],");
    let start = text.len;
    var s = Scene {};
    for variant in ["optional","required","white","invalid","range"] {
        text.resize(start);
        if variant == "required" { text.append("\"extensionsRequired\":[\"KHR_materials_unlit\"],"); }
        text.append("\"materials\":[{\"extensions\":{\"KHR_materials_unlit\":");
        text.append(if variant == "invalid" { "false}" } else { "{}}" });
        if variant != "white" {
            // These fallback PBR maps have different UVs and must be ignored.
            text.append(",\"normalTexture\":{\"index\":0},\"emissiveFactor\":[0,1,0],\"emissiveTexture\":{\"index\":0},");
            text.append("\"pbrMetallicRoughness\":{\"metallicRoughnessTexture\":{\"index\":0},\"baseColorFactor\":");
            text.append(if variant == "range" { "[2,1,1,1]" } else { "[0.5,0.75,1,1]" });
            text.append(",\"baseColorTexture\":{\"index\":0,\"extensions\":{\"KHR_texture_transform\":{");
            text.append("\"texCoord\":1,\"scale\":[0.5,2],\"rotation\":-1.57079633,\"offset\":[0.25,0.5]}}}}");
        }
        text.append("}]}");
        let path = if variant == "optional" || variant == "required" { "build/unlit.gltf" } else { "build/unlit-other.gltf" };
        assert(write_file(path,text));
        let err = load_scene(s,path);
        if variant == "invalid" || variant == "range" {
            assert(err != "" && s.materials[0].emission == float3_1);
            continue;
        }
        assert(err == "");
        let m = s.materials[0];
        assert(m.ior == 1.0 && m.albedo == float3_0 && m.metallic == 0.0 && m.clearcoat == 0.0);
        if variant == "white" { assert(m.emission == float3_1 && s.textures.len == 0); continue; }
        assert(m.emission_texture == 0 && m.texture == -1 && s.textures.len == 1);
        assert(m.normal_texture == -1 && m.metallic_roughness_texture == -1);
        assert(s.uvs[1] == float2_0 && s.uvs[2] == float2_0);
        assert(s.uvs1[1] == float2 { 1,0 } && s.uvs1[2] == float2 { 0,1 });
        assert(m.uv_sets.emission == 1);
        let first = sample_material(s,m,float2_0,float3_0);
        let second = sample_material(s,m,float2 { 0,0.25 },float3_0);
        assert(close3(first.emission,v(0.10793025,0.0384521,1)));
        assert(close3(second.emission,v(0.5,0,0)));
        for out in ["build/unlit-round.glb","build/unlit-round.gltf"] {
            var copy = Scene {};
            assert(save_scene(s,out) == "" && load_scene(copy,out) == "");
            assert(copy.materials[0] == m && copy.texels == s.texels && copy.uvs == s.uvs);
        }
    }
}

fn check_map_sources() {
    // One external PNG is interpreted as both sRGB and linear data.
    var bytes: u8[>..] = [];
    png::encode(bytes, 1, 1, [128,64,255]);
    assert(write_file("build/slots.png", bytes));
    var bin: u8[>..] = [];
    for p in [v(0,0,0), v(1,0,0), v(0,1,0)] { asset::write3(bin, p); }
    for p in [float2 { 0,0 }, float2 { 1,0 }, float2 { 0,1 }] {
        binary::write_f32le(bin, p.x);
        binary::write_f32le(bin, p.y);
    }
    assert(write_file("build/slots.bin", bin));
    let path = "build/map-source.gltf";
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"uri\":\"slots.bin\",\"byteLength\":60}],");
    text.append("\"bufferViews\":[{\"buffer\":0,\"byteLength\":36},{\"buffer\":0,\"byteOffset\":36,\"byteLength\":24}],");
    text.append("\"accessors\":[{\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"bufferView\":0},");
    text.append("{\"componentType\":5126,\"count\":3,\"type\":\"VEC2\",\"bufferView\":1}],");
    text.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"TEXCOORD_0\":1,\"TEXCOORD_1\":1},\"material\":0}]}],");
    text.append("\"textures\":[{\"source\":0}],\"images\":[{\"uri\":\"slots.png\"}],");
    check_required_maps(text[..]);
    text.append("\"materials\":[{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0},");
    text.append("\"metallicRoughnessTexture\":{\"index\":0}},\"emissiveTexture\":{\"index\":0},\"normalTexture\":");
    let start = text.len;
    var s = Scene {};
    for suffix, i in ["{\"index\":0}", "{\"index\":0,\"texCoord\":1}",
                      "{\"index\":0,\"extensions\":{\"KHR_texture_transform\":{\"rotation\":0.1}}}",
                      "{\"index\":0,\"scale\":\"bad\"}", "{\"index\":2}"] {
        text.resize(start);
        format(text, suffix, "}]}");
        assert(write_file(path, text));
        let err = load_scene(s, path);
        if i <= 1 { assert(err == ""); } else { assert(err != ""); }
        if i == 1 { assert(s.materials[0].uv_sets.normal == 1 && s.uvs1 == s.uvs); }
        if i == 2 { assert(err == "glTF material maps must share one KHR_texture_transform"); }
        assert(s.textures.len == 2 && s.texels.len == 2);
        let mat = s.materials[0];
        assert(mat.texture == 0 && mat.emission_texture == 0 && mat.normal_scale == 1.0);
        assert(mat.normal_texture == 1 && mat.metallic_roughness_texture == 1);
        assert(close3(s.texels[0], v(0.2158605,0.05126946,1)));
        assert(close3(s.texels[1], v(128,64,255)/255.0));
    }
}

fn main() {
    check_round_trip();
    check_obj();
    check_glb_errors();
    check_gltf();
    check_image_maps();
    check_image_uris();
    check_pbr_maps();
    check_unlit();
    check_map_sources();
    print("interchange tests passed");
}
