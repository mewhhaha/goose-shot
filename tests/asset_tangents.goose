import shot from "../src";

fn chart(m: Mesh&, origin: float3, u: float3, v0: float3, mirror: bool, collapsed: bool) {
    let i = m.positions.len as i32;
    m.positions.append([origin, origin + u, origin + v0]);
    let n = normalize(cross(u,v0));
    m.normals.append([n,n,n]);
    if collapsed {
        m.uvs.append([float2_0, float2_0, float2_0]);
    } else {
        let start: f32 = if mirror { 1.0 } else { 0.0 };
        m.uvs.append([float2 { start,0 }, float2 { 1.0-start,0 }, float2 { start,1 }]);
    }
    m.faces.push(int3 { i,i+1,i+2 });
}

fn element(array: json::Node?, n: i64) -> json::Node? {
    var item = asset::array_first(array);
    for i in n { if item { item .= item.next; } }
    return item;
}

fn read_component(data: const u8[:], at: i64) -> f32 {
    binary::f32_of_bits(binary::u32le(data, at))
}

fn inspect_glb(path: const u8[:]) {
    var data: u8[>..] = [];
    assert(read_file(path, data));
    let text, bin, ok = asset::glb_chunks(data);
    assert(ok);
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root .= asset::gltf_json(text, doc, decoded);
    guard root else { assert(false); return; }
    var buffers: asset::Buffer[>..] = [];
    var views: asset::View[>..] = [];
    var storage: u8[>..] = [];
    assert(asset::load_buffers(root, path, bin, storage, buffers) == "");
    assert(asset::load_views(root, buffers, bin, storage, views) == "");
    let meshes = json::member(root, "meshes");
    assert(asset::array_len(meshes) == 3);
    for i in 3 {
        let primitive = element(json::member(element(meshes,i), "primitives"), 0);
        let attributes = json::member(primitive, "attributes");
        let index = asset::integer(json::member(attributes, "TANGENT"));
        if i != 1 { assert(index == -1); continue; }
        let accessor = element(json::member(root, "accessors"), index);
        let kind, valid = json::as_string(json::member(accessor, "type"));
        assert(valid && kind == "VEC4" && asset::integer(json::member(accessor, "count")) == 12);
        let view = asset::integer(json::member(accessor, "bufferView"));
        let stream = views[view].bytes;
        assert(stream.len == 12*16);
        for j in 12 {
            let at = j*16;
            let xyz = v(read_component(stream, at), read_component(stream, at+4), read_component(stream, at+8));
            let w = read_component(stream, at+12);
            if j < 3 { assert(xyz == v(1,0,0) && w == 1.0); }
            else if j < 6 { assert(xyz == v(-1.0,0,0) && w == -1.0); }
            else { assert(xyz == v(0,1,0) && w == 1.0); }
        }
    }
    // A single scene image can be referenced as both color and raw data.
    let images = json::member(root, "images");
    assert(asset::array_len(images) == 2);
    for i in 2 {
        let view = asset::integer(json::member(element(images,i), "bufferView"));
        let bytes = views[view].bytes;
        let marker = bytes[37..41];
        assert(marker == (if i == 0 { "sRGB" } else { "IDAT" }));
        var pixels: u8[>..] = [];
        let width, height, err = png::decode(bytes, pixels);
        assert(err == "" && width == 1 && height == 1);
        assert(pixels[0] == (if i == 0 { 188 } else { 128 }));
    }
}

fn morph_frames() {
    var s = Scene {};
    var m = Mesh {};
    chart(m,float3_0,v(1,0,0),v(0,1,0),true,false);
    instance(s,add_mesh(s,m),at(v(0,0,-1)),Material {});
    // UV1 runs opposite to UV0. Only point 1 moves. All three tangents
    // must rotate, including those on vertices omitted by both shapes.
    m.uvs1.append([float2_0,float2 { 1,0 },float2 { 0,1 }]);
    let id = add_mesh(s,m);
    let image, issue = texture_linear(s,1,1,[v(0.5,0.5,1.0)]);
    assert(issue == "");
    let mat = Material { normal_texture:image,uv_sets:UVSets { normal:1 } };
    instance(s,id,Transform {},mat);
    let up = [rig::Delta { 1,v(0,1,0) }];
    let down = [rig::Delta { 1,v(0,-1,0) }];
    let shapes = [MorphTarget { "Up",up[..] },MorphTarget { "Down",down[..] }];
    let path = "build/tangent-morph.glb";
    let ok,_ = save_morphs(s,path,id,shapes,[],[],"Tilt",true);
    assert(ok == "");
    let flip = [rig::Delta { 1,v(-2,0,0) }];
    let bad,_ = save_morphs(s,path,id,[MorphTarget { "Flip",flip[..] }],[],[],"Flip",true);
    assert(bad == "morph cannot reverse tangent handedness");
    instance(s,id,at(v(1,0,0)),Material { normal_texture:image });
    let mixed,_ = save_morphs(s,path,id,shapes,[],[],"Mixed",true);
    assert(mixed == "morph tangents need one shared tangent UV set on all mesh placements");

    var data: u8[>..] = [];
    assert(read_file(path,data));
    let text,bin,valid = asset::glb_chunks(data);
    assert(valid);
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root .= asset::gltf_json(text,doc,decoded);
    guard root else { assert(false); return; }
    let mesh = element(json::member(root,"meshes"),1);
    let prim = element(json::member(mesh,"primitives"),0);
    let targets = json::member(prim,"targets");
    assert(asset::array_len(targets) == 2);
    for i in 2 {
        let id0 = asset::integer(json::member(element(targets,i),"TANGENT"));
        let accessor = element(json::member(root,"accessors"),id0);
        let buffer = asset::integer(json::member(accessor,"bufferView"));
        let view = element(json::member(root,"bufferViews"),buffer);
        let start = asset::integer(json::member(view,"byteOffset"));
        assert(start >= 0 && asset::integer(json::member(view,"byteLength")) == 36);
        for j in 3 {
            let at = start+12*j;
            let t = v(1+read_component(bin,at),read_component(bin,at+4),read_component(bin,at+8));
            assert(distance(t,normalize(v(1,1-2*i,0))) < 0.000001);
        }
    }
}

// A continuous chart with UV determinants 15, 3, 6, 2. At the shared
// centre, cross(sumU,sumV) points backwards. No triangle is mirrored
// unless the entire chart is reflected.
fn skewed_chart() {
    var m = Mesh {};
    m.positions.append([float3_0,v(-1,3,0),v(-1,1,0),v(-3,-1,0),v(1,0,0)]);
    m.normals.resize(5,v(0,0,1));
    m.faces.append([int3 { 0,1,2 },int3 { 0,2,3 },int3 { 0,3,4 },int3 { 0,4,1 }]);
    m.uvs.append([float2_0,float2 { 3,2 },float2 { -3,3 },float2 { -2,1 },float2 { -2,-2 }]);
    for uv in m.uvs { m.uvs1.push(float2 { uv.x,-uv.y }); }
    var s = Scene {};
    let image, issue = texture_linear(s,1,1,[v(0.5,0.86,0.85)]);
    assert(issue == "");
    let id = add_mesh(s,m);
    instance(s,id,Transform {},Material { normal_texture:image });
    assert(save_scene(s,"build/tangent-skew.glb") == "");
    // The centre stays inside all four edges. Its old averaged sign
    // changed during the movement and incorrectly rejected this shape.
    let up = [rig::Delta { 0,v(0,0.25,0) }];
    let shapes = [MorphTarget { "Slide",up[..] }];
    let result,_ = save_morphs(s,"build/tangent-slide.glb",id,shapes,[],[],"Slide",true);
    assert(result == "");
    // Fit both charts inside the bake tile. The same reflection must
    // not produce an artificial seam or leave a hole in the normal map.
    for &uv in m.uvs { uv = float2 { 0.5+uv.x/8,0.5+uv.y/8 }; }
    for &uv in m.uvs1 { uv = float2 { 0.5+uv.x/8,0.5+uv.y/8 }; }
    var high = Mesh {};
    rectangle(high,v(0,0,0.03),v(12,0,0),v(0,12,0));
    var out = normal_bake::Result {};
    // Overturn only the third face. Its three neighbours dominate the
    // vertex averages and previously concealed the reversed orientation.
    let flip = [rig::Delta { 0,v(0.75,-0.25,0) }];
    var sums: asset::TangentSum[>..] = [];
    for second in [false,true] {
        s.materials[0].uv_sets.normal = if second { 1 } else { 0 };
        let bad,_ = save_morphs(s,"build/tangent-slide.glb",id,[MorphTarget { "Flip",flip[..] }],[],[],"Flip",true);
        assert(bad == "morph cannot reverse tangent handedness");
        let expected: f32 = if second { -1.0 } else { 1.0 };
        asset::tangent_sums(m,asset::whole_mesh(m),sums,second);
        for &sum,i in sums {
            let t = asset::tangent_frame(m.normals[i],sum);
            assert(t.w == expected);
            assert(abs(length(xyz(t))-1) < 1e-6 && abs(t.z) < 1e-6);
        }
        let cfg = normal_bake::Settings { width:128,height:128,uv_set:s.materials[0].uv_sets.normal };
        assert(normal_bake::project(out,high,m,cfg) == "");
        assert(out.stats.hits == 3328 && out.stats.missed == 0);
    }
}

fn main() {
    skewed_chart();
    morph_frames();
    var s = Scene {};
    var plain = Mesh {};
    let x = v(1,0,0);
    let y = v(0,1,0);
    let z = v(0,0,1);
    chart(plain, v(-2.0,0,0), x,y, false,false);
    let image, err = texture_linear(s, 1, 1, [v(0.5,0.5,1.0)]);
    assert(err == "");
    instance(s, add_mesh(s, plain), Transform {}, Material { texture: image });

    var m = Mesh {};
    chart(m, float3_0, x,y, false,false);
    chart(m, v(2,0,0), x,y, true,false);
    chart(m, float3_0, y,z, false,false); // Hard edge along Y.
    chart(m, v(4,0,0), y,z, false,true);  // No usable UV derivative.
    let mesh = add_mesh(s,m);
    instance(s, mesh, Transform { scale: v(-1.0,2,1) }, Material { texture: image, normal_texture: image });
    instance(s, mesh, at(v(0,0,2)), Material { texture: image });
    let path = "build/tangent-test.glb";
    assert(save_scene(s, path) == "");
    inspect_glb(path);
    var copy = Scene {};
    assert(load_scene(copy, path) == "" && copy.meshes.len == 2);
    assert(copy.instances[1].mesh == copy.instances[2].mesh);
    assert(copy.instances[1].transform.scale == v(-1.0,2,1));
    // A non-uniform parent and a rotated child need a baked render mesh.
    // Export must still write tangents for the shared, local mesh.
    let root = add_node(s,-1,Transform { scale: v(2,1,1) });
    add_node(s,root,Transform {},"Plain",0);
    add_node(s,root,Transform { rotation: spin(z,0.6) },"Mapped",1);
    add_node(s,root,at(v(0,0,2)),"Shared",2);
    assert(save_scene(s,path) == "");
    assert(load_scene(copy,path) == "");
    let mapped = find_node(copy,"Mapped");
    assert(mapped >= 0 && copy.nodes[mapped].source_mesh == copy.instances[2].mesh);
    assert(copy.instances[1].mesh != copy.instances[2].mesh);
    assert(save_scene(copy,path) == "");
    inspect_glb(path);
    print("glTF tangent tests passed");
}
