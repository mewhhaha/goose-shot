import shot from "../src";
import crest from "../studies";

fn main() {
    var s = Scene {};
    crest::shield(s,Transform {},128);
    let issue = decal::bake(s,0,[11],512,256);
    if issue != "" { print(issue); }
    assert(issue == "" && s.decals.len == 1 && s.decals[0].id == 23);
    assert(decal::bake(s,0,[],512,256) == "");
    assert(save_scene(s,"build/test-shield.glb") == "");
}
