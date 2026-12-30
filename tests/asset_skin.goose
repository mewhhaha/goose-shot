import interchange from "../src";

let path = "build/skinned.gltf";
let binary_path = "build/skinned.bin";
let skin = "{\"skeleton\":1,\"joints\":[2,3],\"inverseBindMatrices\":4}";
let attributes = "\"NORMAL\":1,\"JOINTS_0\":2,\"WEIGHTS_0\":3";

fn fixture(data: u8[>..]&) {
    for p in [v(0,0,0),v(1,1,0),v(0,0,1)] { asset::write3(data,p); }
    for i in 3 { asset::write3(data,normalize(v(1,-1.0,0))); }
    for i in 3 { data.append([0,1,0,0]); }
    for i in 3 {
        for w in [0.5,0.5,0.0,0.0] { binary::write_f32le(data,w as f32); }
    }
    for x in [0,-1] {
        for f in [1,0,0,0, 0,1,0,0, 0,0,1,0, x,0,0,1] { binary::write_f32le(data,f); }
    }
    for t in [0,2] { binary::write_f32le(data,t); }
    for x in [2,6] { asset::write3(data,v(x,0,0)); }
    for i in 3 { asset::write3(data,v(1,0,0)); }
    for x in [0,1] { binary::write_f32le(data,x); }
    // A second encoding uses one influence per set, with sparse indices
    // and weights in different sets. The packed weights sum to exactly 1.
    for i in 12 { binary::write_u16le(data,0); }
    for i in 3 { data.append([1,0,0,0]); }
    for i in 3 { data.append([127,0,0,0]); }
    for i in 3 { for w in [32896,0,0,0] { binary::write_u16le(data,w as u16); } }
    data.append([0,1,2,0]);
    assert(data.len == 412);
}

fn document(attrs: const u8[:] = attributes, skeleton: const u8[:] = skin,
            scale: i64 = 3, roots: const u8[:] = "0,1,4,5,6", hidden_parent: bool = false) {
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":412,\"uri\":\"skinned.bin\"}],");
    let offset = [0,36,72,84,132,260,268,292,328,336,360,372,384,408,412];
    let components = [5126,5126,5121,5126,5126,5126,5126,5126,5126,5123,5121,5121,5123];
    let types = ["VEC3","VEC3","VEC4","VEC4","MAT4","SCALAR","VEC3","VEC3","SCALAR","VEC4","VEC4","VEC4","VEC4"];
    let counts = [3,3,3,3,2,2,2,3,2,3,3,3,3];
    text.append("\"bufferViews\":[");
    for i in offset.len-1 {
        if i > 0 { text.push(','); }
        format(text,"{\"buffer\":0,\"byteOffset\":",offset[i],",\"byteLength\":",offset[i+1]-offset[i],"}");
    }
    text.append("],\"accessors\":[");
    for t, i in types {
        if i > 0 { text.push(','); }
        format(text,"{\"componentType\":",components[i],",\"count\":",counts[i],",\"type\":\"",t,"\"");
        if i == 10 || i == 11 {
            text.append(",\"sparse\":{\"count\":3,\"indices\":{\"bufferView\":13,\"componentType\":5121},");
            format(text,"\"values\":{\"bufferView\":",i,"}}");
        } else { format(text,",\"bufferView\":",i); }
        if i == 11 || i == 12 { text.append(",\"normalized\":true"); }
        if i == 0 { text.append(",\"min\":[0,0,0],\"max\":[1,1,1]"); }
        if i == 5 { text.append(",\"min\":[0],\"max\":[2]"); }
        if i == 7 { text.append(",\"min\":[1,0,0],\"max\":[1,0,0]"); }
        text.push('}');
    }
    text.append("],\"meshes\":[{\"weights\":[0.25],\"primitives\":[{\"attributes\":{\"POSITION\":0,");
    format(text,attrs,"},\"targets\":[{\"POSITION\":7}]}]}],\"skins\":[",skeleton,",{\"joints\":[2,3]}],");
    format(text,"\"scene\":0,\"scenes\":[{\"nodes\":[",roots,"]}],\"nodes\":[");
    text.append("{\"mesh\":0,\"skin\":0,\"translation\":[99,0,0]},{\"children\":[2],\"translation\":[3,2,0]},");
    format(text,"{\"children\":[3]},{\"translation\":[2,0,0],\"scale\":[",scale,",1,1]},");
    text.append("{\"mesh\":0,\"skin\":0,\"scale\":[0,0,0]},{\"mesh\":0},{\"mesh\":0,\"skin\":1}");
    if hidden_parent { text.append(",{\"children\":[0,5],\"scale\":[0,0,0]}"); }
    text.append("],");
    text.append("\"animations\":[{\"samplers\":[{\"input\":5,\"output\":6},{\"input\":5,\"output\":8}],");
    text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":3,\"path\":\"translation\"}},");
    text.append("{\"sampler\":1,\"target\":{\"node\":0,\"path\":\"weights\"}}]}]}");
    assert(write_file(path,text));
}

fn near(a: float3, b: float3) -> bool { length_sq(a-b) < 1e-9 }

fn first(s: const Scene&, i: i64) -> i64 { s.meshes[s.instances[i].mesh].first_vertex }

// A retained bind pose must not accumulate joint transforms, shape
// changes or face reversals from earlier samples.
fn check_retained() {
    var base = Scene {};
    var pose = Scene {};
    let result = with_input(base,path,0) { doc =>
        for t in [1,2,0,1] {
            var expected = Scene {};
            assert(load_scene_at(expected,path,0,t) == "");
            assert(apply_model(pose,base) == "");
            assert(asset::pose_model(pose,doc,asset::AnimationSample {0,t}) == "");
            assert(pose.instances == expected.instances && pose.positions == expected.positions);
            assert(pose.normals == expected.normals && pose.faces == expected.faces);
        }
    };
    assert(result == "" && pose.instances.len == 4);
}

fn check_pose(s: Scene&) {
    document();
    check_retained();
    assert(load_scene(s,path) == "");
    assert(s.instances.len == 4 && s.meshes.len == 3 && asset::check_scene(s) == "");
    assert(s.instances[0].mesh == s.instances[1].mesh && s.instances[0].transform == Transform {});
    // At rest x maps to the midpoint of x+3 and 3*(x-1)+5.
    let a = first(s,0);
    assert(near(s.positions[a],v(3,2,0)) && near(s.positions[a+1],v(5,3,0)));
    assert(near(s.normals[a],normalize(v(1,-2.0,0))));
    assert(near(s.positions[first(s,2)],v(0.25,0,0))); // Unskinned copy.
    assert(near(s.positions[first(s,3)],v(4.5,2,0))); // Identity inverse bind.
    var mesh = Mesh {};
    assert(load_mesh(mesh,path) == "" && mesh.positions.len == 12);
    assert(near(mesh.positions[0],v(3,2,0)) && near(mesh.positions[9],v(4.5,2,0)));

    // The local morph adds 0.5 before the skin doubles x. Joint 3 has
    // moved two units, contributing another 1.0 after blending.
    for t in [1,2,0,1] {
        assert(load_scene_at(s,path,0,t) == "");
        assert(near(s.positions[first(s,0)],v(2.5+2*t,2,0)));
        assert(near(s.positions[first(s,1)],v(3+t,2,0)));
        assert(near(s.positions[first(s,2)],v(0.25,0,0)));
        assert(near(s.positions[first(s,3)],v(4.5+t,2,0)));
    }
    // Node 7 hides the plain copy (5). The skinned child (0) still
    // follows the external skeleton and its own animated morph weights.
    document(attributes,skin,3,"1,4,6,7",true);
    for t in [1,0,2] {
        assert(load_scene_at(s,path,0,t) == "" && s.instances.len == 3);
        assert(near(s.positions[first(s,0)],v(3+t,2,0)));
        assert(near(s.positions[first(s,1)],v(4.5+t,2,0)));
        assert(near(s.positions[first(s,2)],v(2.5+2*t,2,0)));
    }
    document("\"JOINTS_0\":9,\"WEIGHTS_0\":11,\"JOINTS_1\":10,\"WEIGHTS_1\":12");
    assert(load_scene(s,path) == "");
    assert(near(s.positions[first(s,0)],v(3.25-0.5*128.0/255.0,2,0)));
    assert(near(s.normals[first(s,0)],normalize(v(1,-1.0-2.0*128.0/255.0,0))));
    document(attributes,skin,-1);
    assert(load_scene(s,path) == "");
    assert(near(s.normals[first(s,0)],v(1,0,0))); // Singular blend, generated normal.
    document(attributes,skin,-3);
    assert(load_scene(s,path) == "");
    let r = s.meshes[s.instances[0].mesh];
    assert(s.faces[r.first_face].y == r.first_vertex+2);
    assert(near(s.normals[r.first_vertex],normalize(v(-1.0,-1.0,0))));
}

fn check_errors(s: Scene&, data: u8[>..]&) {
    let original = s.positions[first(s,0)];
    for attrs in ["\"JOINTS_0\":2", "\"WEIGHTS_0\":3", "\"JOINTS_0\":3,\"WEIGHTS_0\":2",
                  "\"JOINTS_0\":2,\"WEIGHTS_0\":2", "\"JOINTS_0\":2,\"WEIGHTS_0\":3,\"JOINTS_2\":2",
                  "\"JOINTS_0\":2,\"WEIGHTS_0\":3,\"WEIGHTS_4\":3"] {
        document(attrs);
        assert(load_scene(s,path) != "");
    }
    for bad in ["{\"joints\":[]}", "{\"joints\":[2,2]}", "{\"joints\":[2,7]}", "{\"joints\":[2,5]}",
                "{\"joints\":[2,3],\"skeleton\":3}", "{\"joints\":[2,3],\"inverseBindMatrices\":3}"] {
        document(attributes,bad);
        assert(load_scene_at(s,path,0,1) != "");
    }
    document(attributes,skin,3,"0");
    assert(load_scene(s,path) != ""); // Skeleton is outside the active scene.
    document();
    for i in 7 {
        data.clear();
        fixture(data);
        if i == 0 { data[74] = 2; } // Out of range even at zero weight.
        if i == 1 { data[73] = 0; } // Repeated joint with nonzero weight.
        if i == 2 { for j in 84..100 { data[j] = 0; } }
        if i == 3 { data[87] = 191; } // -0.5
        if i == 4 { data[86] = 192; data[87] = 127; } // NaN
        if i == 5 { data[195] = 0; } // Non-affine inverse bind.
        if i == 6 { data[134] = 192; data[135] = 127; }
        assert(write_file(binary_path,data));
        assert(load_scene_at(s,path,0,1) != "");
    }
    assert(s.instances.len == 4 && s.positions[first(s,0)] == original);
}

fn main() {
    var data: u8[>..] = [];
    var s = Scene {};
    fixture(data);
    assert(write_file(binary_path,data));
    check_pose(s);
    check_errors(s,data);
    data.clear();
    fixture(data);
    assert(write_file(binary_path,data));
    print("asset skinning tests passed");
}
