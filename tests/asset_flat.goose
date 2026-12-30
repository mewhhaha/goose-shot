import interchange from "../src";

let path = "build/implicit-flat.gltf";

// Two indexed triangles share a bent edge. Vertex 0 is intentionally
// unused. The morph flattens the bend and one joint adds a second bend.
fn fixture() {
    var data: u8[>..] = [];
    for p in [v(9,9,9),v(0,0,0),v(1,0,0),v(0,1,0),v(1,1,1)] { asset::write3(data,p); }
    for i in 5 { binary::write_f32le(data,i*0.25); binary::write_f32le(data,0); }
    for i in 5 { data.append([if i == 4 { 1 } else { 0 },0,0,0]); }
    for i in 5 { data.append([255,0,0,0]); }
    data.append([1,2,3,3,2,4,0,0]);
    for i in 5 { asset::write3(data,if i == 4 { v(0,0,-1.0) } else { float3_0 }); }
    for i in 5 { asset::write3(data,v(0,0.6,0.8)); }
    for i in 2 { binary::write_f32le(data,0); binary::write_f32le(data,1); }
    asset::write3(data,float3_0);
    asset::write3(data,v(0,0,2));
    assert(data.len == 308 && write_file("build/implicit-flat.bin",data));
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":308,\"uri\":\"implicit-flat.bin\"}],");
    let offsets = [0,60,100,120,140,148,208,268,276,284,308];
    let types = ["VEC3","VEC2","VEC4","VEC4","SCALAR","VEC3","VEC3","SCALAR","SCALAR","VEC3"];
    let sizes = [5,5,5,5,6,5,5,2,2,2];
    text.append("\"bufferViews\":[");
    for i in types.len {
        if i > 0 { text.push(','); }
        format(text,"{\"buffer\":0,\"byteOffset\":",offsets[i],",\"byteLength\":",offsets[i+1]-offsets[i]);
        if i < 7 { format(text,",\"target\":",if i == 4 { 34963 } else { 34962 }); }
        text.push('}');
    }
    text.append("],\"accessors\":[");
    for kind,i in types {
        if i > 0 { text.push(','); }
        let component = if i >= 2 && i <= 4 { 5121 } else { 5126 };
        format(text,"{\"bufferView\":",i,",\"componentType\":",component,",\"count\":",sizes[i],",\"type\":\"",kind,"\"");
        if i == 0 { text.append(",\"min\":[0,0,0],\"max\":[9,9,9]"); }
        if i == 3 { text.append(",\"normalized\":true"); }
        if i == 5 { text.append(",\"min\":[0,0,-1],\"max\":[0,0,0]"); }
        if i == 7 { text.append(",\"min\":[0],\"max\":[1]"); }
        text.push('}');
    }
    text.append("],\"meshes\":[");
    for i in 4 {
        if i > 0 { text.push(','); }
        text.append("{\"primitives\":[{\"indices\":4,\"attributes\":{\"POSITION\":0,\"TEXCOORD_0\":1");
        if i == 1 { text.append(",\"NORMAL\":6"); }
        if i == 2 { text.append(",\"JOINTS_0\":2,\"WEIGHTS_0\":3"); }
        text.push('}');
        if i >= 2 { text.append(",\"targets\":[{\"POSITION\":5}]"); }
        text.append("}]}");
    }
    text.append("],\"skins\":[{\"joints\":[5,6]}],\"scene\":0,\"scenes\":[{\"nodes\":[0,1,2,3,4,5,7]}],");
    text.append("\"nodes\":[{\"mesh\":0},{\"mesh\":1},{\"mesh\":2,\"skin\":0},{\"mesh\":2,\"skin\":0},{\"mesh\":3},");
    text.append("{\"children\":[6]},{},{\"children\":[8],\"scale\":[2,1,1]},{\"mesh\":0,\"rotation\":[0,0,0.38268343,0.92387953]}],");
    text.append("\"animations\":[{\"samplers\":[{\"input\":7,\"output\":8},{\"input\":7,\"output\":9}],\"channels\":[");
    for i in [2,3,4] { format(text,"{\"sampler\":0,\"target\":{\"node\":",i,",\"path\":\"weights\"}},"); }
    text.append("{\"sampler\":1,\"target\":{\"node\":6,\"path\":\"translation\"}}]}]}");
    assert(write_file(path,text));
}

fn near(a: float3, b: float3) -> bool { length_sq(a-b) < 1e-10 }

fn check(s: const Scene&, t: f32) {
    assert(asset::check_scene(s) == "");
    assert(s.instances.len == 6 && s.meshes.len == 5 && s.faces.len == 10);
    assert(s.instances[2].mesh == s.instances[3].mesh);
    for item,i in s.instances {
        let r = s.meshes[item.mesh];
        let flat = i != 1;
        let split = flat && (i != 4 || t != 1.0);
        assert(r.vertex_count == (if split { 7 } else { 5 }));
        let a = r.first_vertex;
        if i < 2 { assert(near(s.positions[a+4],v(1,1,1))); }
        if i == 2 || i == 3 { assert(near(s.positions[a+4],v(1,1,1+t))); }
        if i == 4 { assert(near(s.positions[a+4],v(1,1,1-t))); }
        if split {
            for j in [0,1] {
                assert(s.positions[a+5+j] == s.positions[a+3-j]);
                assert(s.uvs[a+5+j] == s.uvs[a+3-j]);
            }
        }
        for f in s.faces[r.first_face..r.first_face+2] {
            let p = s.positions[f.x];
            let n = if flat { normalize(cross(s.positions[f.y]-p,s.positions[f.z]-p)) } else { v(0,0.6,0.8) };
            for id in [f.x,f.y,f.z] { assert(near(s.normals[id],n)); }
        }
    }
}

fn main() {
    fixture();
    var s = Scene {};
    assert(load_scene(s,path) == "");
    check(s,0);
    var base = Scene {};
    let result = with_input(base,path,0) { doc =>
        for t in [1.0,0.5,0.0,1.0] {
            assert(apply_model(s,base) == "");
            assert(asset::pose_model(s,doc,asset::AnimationSample {0,t as f32}) == "");
            check(s,t as f32);
        }
    };
    assert(result == "");
    assert(load_scene_at(s,path,0,0.5) == "");
    check(s,0.5);
    assert(save_scene(s,"build/posed-flat.glb") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/posed-flat.glb") == "");
    check(copy,0.5);
    assert(save_scene(s,"build/posed-flat.obj") == "");
    var mesh = Mesh {};
    assert(load_mesh(mesh,"build/posed-flat.obj") == "" && mesh.faces.len == 12);
    for f,i in mesh.faces {
        let p = mesh.positions[f.x];
        let n = if i == 2 || i == 3 { v(0,0.6,0.8) }
                else { normalize(cross(mesh.positions[f.y]-p,mesh.positions[f.z]-p)) };
        for id in [f.x,f.y,f.z] { assert(near(mesh.normals[id],n)); }
    }
    print("glTF flat normal tests passed");
}
