import shot from "../src";

// Two materials reuse a PNG, three placements and two UV bases share
// one set of indices. An sRGB image used for data needs its own encoding.
fn main() {
    var s = Scene {};
    var m = Mesh {};
    box(m,float3_1);
    m.uvs1.append(m.uvs);
    let id = add_mesh(s,m);
    let tex,err = texture_rgb(s,2,1,[128,128,255,255,127,255]);
    assert(err == "");
    let a = add_material(s,Material { texture:tex });
    let b = add_material(s,Material { texture:tex,roughness:0.23 });
    instance(s,id,Transform {},a);
    instance(s,id,at(v(2,0,0)),b);
    instance(s,id,at(v(-2,0,0)),a);
    assert(cost::save(s,"build/shared.glb","build/shared.json") == "");
    assert(save_scene(s,"build/shared-plain.glb") == "");
    s.materials[a].normal_texture = tex;
    s.materials[b].normal_texture = tex;
    s.materials[b].uv_sets.normal = 1;
    assert(cost::save(s,"build/mixed.glb","build/mixed.json") == "");
    assert(cost::save(s,"build/mixed.gltf","build/mixed-text.json") == "");
    assert(cost::save(s,"build/shared.glb","build/shared.glb") != "");
    // glTF reserves the maximum unsigned index. Only the second mesh
    // needs 32-bit triangle indices, even though the same faces appear.
    var edges = Scene {};
    for vertices in [65535,65536] {
        var plane = Mesh {};
        panel(plane);
        plane.positions.resize(vertices,float3_0);
        plane.normals.resize(vertices,v(0,0,1));
        plane.uvs.resize(vertices,float2_0);
        instance(edges,add_mesh(edges,plane),Transform {},Material {});
    }
    assert(cost::save(edges,"build/index-width.glb","build/index-width.json") == "");
    print("shared image and material budgets passed");
}
