import asset_json from "../src";

fn valid(s: const u8[:]) -> bool {
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root .= asset::gltf_json(s,nodes,decoded);
    guard root else { return false; }
    return true;
}

fn main() {
    assert(valid("{}"));
    assert(valid(" \n\t { \"a\": [true, false, null, {}, [], -123, 4e+5, -0.5] }  "));
    for text in ["", "[]", "true", "{", "{}!", "{,}", "{\"a\":}", "{\"x\":01}",
                 "{\"a\":[],}", "{\"a\":[1,]}", "{\"x\":0.}", "{\"x\":[1 2]}",
                 "{\"k\":1 \"l\":2}", "{\"x\":nul}", "{\"x\":tru}", "{\"a\":-}",
                 "{\"x\":\"\\x\"}", "{\"x\":1e}", "{\"a\":[]]"] {
        assert(!valid(text));
    }
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root .= asset::gltf_json("{\"a\\u0073set\":{\"version\":\"2.\\u0030\"},\"extensionsRequired\":[]}",nodes,decoded);
    guard root else { abort("missing object"); }
    let version, ok = json::as_string(json::member(json::member(root,"asset"),"version"));
    assert(ok && version == "2.0");
    let ext .= json::member(root,"extensionsRequired");
    guard ext else { abort("missing sibling"); }
    match ext.val { Arr a => { assert(a.count == 0); }, _ => { abort("expected array"); } }
    var deep: u8[>..] = [];
    deep.append("{\"items\":");
    for i in 2000 { deep.push('['); }
    for i in 2000 { deep.push(']'); }
    deep.push('}');
    assert(valid(deep));
    print("glTF JSON tests passed");
}
