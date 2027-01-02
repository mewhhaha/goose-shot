import shot from "../src";

// Two fins on one moving pivot, a single-material sibling, two more
// placements of the fins and a named attachment point. The last fin
// deliberately shares the first material but has a different second one.
fn source(named: bool) {
    var bin: u8[>..] = [];
    for p in [v(-0.9,0,0),v(-0.05,0,0),v(-0.25,1.3,0.25),
              v(0.05,0,0),v(0.9,0,0),v(0.25,1.3,0.25)] { asset::write3(bin,p); }
    assert(write_file("build/group.bin",bin));
    var doc: u8[>..] = [];
    doc.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":72,\"uri\":\"group.bin\"}],");
    doc.append("\"bufferViews\":[{\"buffer\":0,\"byteLength\":72,\"byteStride\":12,\"target\":34962}],");
    doc.append("\"accessors\":[{\"bufferView\":0,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[-0.9,0,0],\"max\":[-0.05,1.3,0.25]},");
    doc.append("{\"bufferView\":0,\"byteOffset\":36,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[0.05,0,0],\"max\":[0.9,1.3,0.25]}],");
    doc.append("\"materials\":[");
    for c,i in [v(0.12,0.56,0.93),v(0.98,0.28,0.11),v(0.96,0.64,0.07)] {
        if i > 0 { doc.push(','); }
        format(doc,"{\"doubleSided\":true,\"pbrMetallicRoughness\":{\"metallicFactor\":0,\"baseColorFactor\":[",c.x,",",c.y,",",c.z,",1]}}");
    }
    doc.append("],\"meshes\":[");
    for i in 3 {
        if i > 0 { doc.push(','); }
        doc.append("{\"primitives\":[{\"attributes\":{\"POSITION\":0},\"material\":0}");
        if i != 0 { format(doc,",{\"attributes\":{\"POSITION\":1},\"material\":",i,"}"); }
        doc.append("]}");
    }
    doc.append("],\"scene\":0,\"scenes\":[{\"nodes\":[0,1,2,3]}],\"nodes\":[{");
    if named { doc.append("\"name\":\"Hinge\",\"children\":[4],\"extras\":{\"limit\":50},"); }
    doc.append("\"mesh\":1,\"translation\":[-1.6,0.3,0],\"rotation\":[-0.019730637,0,0,0.9998054]},");
    doc.append("{\"mesh\":0,\"translation\":[0,-1.2,0]},");
    doc.append("{\"mesh\":1,\"translation\":[0,0.5,-1],\"scale\":[-0.7,1,1]},");
    doc.append("{\"mesh\":2,\"translation\":[1.9,0.2,0]}");
    if named { doc.append(",{\"name\":\"Socket\"}"); }
    doc.append("]}");
    assert(write_file("build/group.gltf",doc));
}

fn inspect(path: const u8[:], nodes: i64, meshes: i64) {
    var bytes: u8[>..] = [];
    assert(read_file(path,bytes));
    let text,_,ok = asset::glb_chunks(bytes);
    assert(ok);
    var doc: json::Node[>..] = [];
    var strings: u8[>..] = [];
    let root .= asset::gltf_json(text,doc,strings);
    guard root else { assert(false); return; }
    let list = json::member(root,"meshes");
    assert(asset::array_len(json::member(root,"nodes")) == nodes);
    assert(asset::array_len(list) == meshes);
    if nodes <= 5 {
        var m = asset::array_first(list);
        for count in [2,1,2] {
            assert(asset::array_len(json::member(m,"primitives")) == count);
            if m { m .= m.next; }
        }
    }
}

fn element(array: json::Node?, index: i64) -> json::Node? {
    var entry = asset::array_first(array);
    for i in index { if entry { entry .= entry.next; } }
    entry
}

fn wind_bindings() {
    var s = Scene {};
    assert(load_scene(s,"build/group.gltf") == "");
    // Wind requires positive uniform scales. Keep the three groups,
    // including the socket, and bind the single-mesh sibling too.
    s.nodes[4].local.scale = float3_1;
    assert(evaluate_nodes(s) == "");
    var bundle = wind::Bundle {};
    for mesh,i in s.meshes {
        var binding = wind::Binding {};
        for j in mesh.vertex_count {
            wind::append_vertex(binding,s.positions[mesh.first_vertex+j],
                                wind::Vertex { root: wind::weight(float3_0,0.5) });
        }
        assert(wind::register(bundle,s,i as i32,binding) == "");
    }
    assert(wind::save(bundle,s,wind::Field {},"build/group-wind") == "");
    inspect("build/group-wind.glb",11,3);
    var glb: u8[>..] = [];
    var meta: u8[>..] = [];
    assert(read_file("build/group-wind.glb",glb) && read_file("build/group-wind.wind.json",meta));
    let text,_,ok = asset::glb_chunks(glb);
    assert(ok);
    var a: json::Node[>..] = [];
    var b: json::Node[>..] = [];
    var sa: u8[>..] = [];
    var sb: u8[>..] = [];
    let doc .= asset::gltf_json(text,a,sa);
    let sidecar .= asset::gltf_json(meta,b,sb);
    let rows = json::member(sidecar,"instances");
    assert(asset::array_len(rows) == s.instances.len);
    for item,i in s.instances {
        let row = element(rows,i);
        let index = asset::integer(json::member(row,"node"));
        assert(index >= 0 && index < s.nodes.len && s.nodes[index].instance_id == i);
        let node = element(json::member(doc,"nodes"),index);
        let mesh_id = asset::integer(json::member(node,"mesh"));
        assert(mesh_id >= 0);
        let mesh = element(json::member(doc,"meshes"),mesh_id);
        let parts = json::member(mesh,"primitives");
        assert(asset::array_len(parts) == 1);
        assert(asset::integer(json::member(element(parts,0),"material")) == item.material);
        assert(asset::integer(json::member(row,"binding")) == item.mesh);
    }
}

fn main() {
    for named in [false,true] {
        source(named);
        var s = Scene {};
        assert(load_scene(s,"build/group.gltf") == "");
        assert(s.instances.len == 7);
        // Flat anonymous scenes already store each part with its own TRS.
        // They have no synthetic children and keep the flat export contract.
        let count = if named { 5 } else { 7 };
        assert(s.nodes.len == (if named { 11 } else { 0 }));
        assert(save_scene(s,"build/group.glb") == "");
        inspect("build/group.glb",count,3);
        assert(fit_camera(s,384,320) == "");
        var reload = Scene {};
        assert(load_scene(reload,"build/group.glb") == "");
        assert(reload.instances.len == s.instances.len);
        for item,i in s.instances {
            assert(reload.instances[i].material == item.material);
            assert(reload.instances[i].transform == item.transform);
        }
        assert(fit_camera(reload,384,320) == "" && reload.camera == s.camera);
        if !named { continue; }
        let hinge = find_node(reload,"Hinge");
        assert(hinge == 0 && node_extras(reload,hinge) == "{\"limit\":50}");
        assert(find_node(reload,"Socket",hinge) >= 0);

        // A transform track targets the first synthetic leaf. Its ID must
        // stay valid, including the movement relative to its sibling.
        var poses: Transform[>..] = [];
        for frame in 2 { for &node in s.nodes { poses.push(node.local); } }
        poses[s.nodes.len+1].translation.x = 2;
        assert(save_animation(s,"build/group-track.glb",[0 as f32,1],poses) == "");
        inspect("build/group-track.glb",11,3);
        var animated = Scene {};
        assert(load_scene_at(animated,"build/group-track.glb",0,0.5) == "");
        let moved = find_node(animated,"Hinge");
        var shifted = 0;
        for &node in animated.nodes {
            if node.parent == moved && node.local.translation.x == 1 { shifted++; }
        }
        assert(shifted == 1);
        // Grouping the leaf would also swallow an independently added
        // socket. Other intact groups can still be exported together.
        add_node(s,1,Transform {},"Tip");
        assert(save_scene(s,"build/group-edited.glb") == "");
        inspect("build/group-edited.glb",8,4);
        assert(load_scene(reload,"build/group-edited.glb") == "");
        let tip = find_node(reload,"Tip");
        assert(tip >= 0 && reload.nodes[reload.nodes[tip].parent].instance_id >= 0);
    }
    // Godot instantiates a mesh in preference to a camera or a light
    // attached to the same node. Keep the two roles on separate nodes.
    for camera in [true,false] {
        var rig = Scene {};
        assert(load_scene(rig,"build/group.gltf") == "");
        if camera {
            rig.cameras.push(cutscene::Lens {});
            rig.nodes[0].camera = 0;
        } else {
            rig.punctual.push(cutscene::Lamp { kind:cutscene::Kind.Point });
            rig.nodes[0].light = 0;
        }
        assert(save_scene(rig,"build/group-optics.glb") == "");
        inspect("build/group-optics.glb",7,4);
    }
    wind_bindings();
    print("glTF grouped primitive export and node binding tests passed");
}
