import interchange from "../src";

// Two targets share the same mesh. The second has no moving vertices.
// An explicit all-zero buffer and an omitted buffer view must agree.
let corners = [float3 {1,1,1},float3 {1,-1,-1},float3 {-1,1,-1},float3 {-1,-1,1}];

fn fixture(path: const u8[:], extra: const u8[:]) {
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"uri\":\"zero.bin\",\"byteLength\":204}],");
    text.append("\"bufferViews\":[{\"buffer\":0,\"target\":34962,\"byteLength\":48},{\"buffer\":0,\"target\":34962,\"byteOffset\":48,\"byteLength\":48},");
    text.append("{\"buffer\":0,\"target\":34963,\"byteOffset\":96,\"byteLength\":12},{\"buffer\":0,\"target\":34962,\"byteOffset\":108,\"byteLength\":48},");
    text.append("{\"buffer\":0,\"target\":34962,\"byteOffset\":156,\"byteLength\":48}],\"accessors\":[");
    let vec = "\"componentType\":5126,\"count\":4,\"type\":\"VEC3\"";
    format(text,"{\"bufferView\":0,",vec,",\"min\":[-1,-1,-1],\"max\":[1,1,1]},");
    format(text,"{\"bufferView\":1,",vec,"},");
    text.append("{\"bufferView\":2,\"componentType\":5121,\"count\":12,\"type\":\"SCALAR\"},");
    format(text,"{\"bufferView\":3,",vec,",\"min\":[0,0,0],\"max\":[0,1,0]},");
    format(text,"{",extra,vec,",\"min\":[0,0,0],\"max\":[0,0,0]}],");
    text.append("\"meshes\":[{\"weights\":[0.5,1],\"primitives\":[{\"indices\":2,");
    text.append("\"attributes\":{\"POSITION\":0,\"NORMAL\":1},");
    text.append("\"targets\":[{\"POSITION\":3,\"NORMAL\":4},{\"POSITION\":4,\"NORMAL\":4}]}]}],");
    text.append("\"nodes\":[{\"mesh\":0}],\"scenes\":[{\"nodes\":[0]}],\"scene\":0}");
    assert(write_file(path,text));
}

fn check_budget(count: i64, valid: bool) {
    var text: u8[>..] = [];
    format(text,"{\"componentType\":5126,\"count\":",count,",\"type\":\"SCALAR\"}");
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    var accessors: json::Node?[>..] = [];
    accessors.push(asset::gltf_json(text,doc,decoded));
    var scratch: u8[>..] = [];
    let value = asset::stream([],accessors,0,1,scratch,asset::StreamRole.Animation);
    if valid {
        assert(value.count == count && value.stride == 0 && value.bytes.len == 4);
        assert(asset::component_float(value,(count-1)*value.stride) == 0);
    } else { assert(value.count == 0 && scratch.len == 0); }
}

fn no_payload() {
    var s = Scene {};
    for extra in ["","\"bufferViews\":[],","\"bufferViews\":1,","\"buffers\":{},","\"buffers\":[],"] {
        var doc: u8[>..] = [];
        format(doc,"{\"asset\":{\"version\":\"2.0\"},",extra);
        doc.append("\"accessors\":[{\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[0,0,0],\"max\":[0,0,0]}],");
        doc.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0}}]}],");
        doc.append("\"nodes\":[{\"mesh\":0}],\"scenes\":[{\"nodes\":[0]}],\"scene\":0}");
        assert(write_file("build/empty-base.gltf",doc));
        let err = load_scene(s,"build/empty-base.gltf");
        assert((err == "") == (extra == ""));
        assert(s.positions.len == 3);
        for p in s.positions { assert(p == float3_0); }
    }
}

fn main() {
    no_payload();
    check_budget(134217728,true);
    check_budget(134217729,false);
    var bytes: u8[>..] = [];
    for p in corners { asset::write3(bytes,p); }
    for p in corners { asset::write3(bytes,normalize(p)); }
    bytes.append([0,1,2,0,2,3,0,3,1,1,3,2]);
    for i in 4 { asset::write3(bytes,if i == 0 { v(0,1,0) } else { float3_0 }); }
    for i in 4 { asset::write3(bytes,float3_0); }
    assert(bytes.len == 204 && write_file("build/zero.bin",bytes));
    fixture("build/dense-zero.gltf","\"bufferView\":4,");
    fixture("build/implicit-zero.gltf","");
    var s = Scene {};
    assert(load_scene(s,"build/dense-zero.gltf") == "");
    assert(s.positions.len == 4 && s.positions[0] == v(1,1.5,1));
    var other = Scene {};
    let error = load_scene(other,"build/implicit-zero.gltf");
    if error.len != 0 { abort(error); }
    assert(s.positions == other.positions && s.normals == other.normals);
    for invalid in ["\"byteOffset\":0,","\"byteOffset\":4,","\"bufferView\":-1,","\"bufferView\":5,",
                    "\"normalized\":true,","\"sparse\":{},"] {
        fixture("build/bad-zero.gltf",invalid);
        assert(load_scene(other,"build/bad-zero.gltf") != "");
        assert(s.positions == other.positions && s.normals == other.normals);
    }
    print("dense and implicit zero morphs match");
}
