import shot from "../src";

fn check(path: const u8[:]) {
    var panel = Mesh {};
    box(panel,v(1,1,1));
    for &p,i in panel.uvs {
        let face = i/4;
        // Six disjoint charts. Swapping the axes makes the second
        // normal-map basis visibly different from the first.
        panel.uvs1.push(float2 { (face%3+0.1+0.8*p.y)/3.0, (face/3+0.1+0.8*p.x)/2.0 });
        p *= 4.0;
    }
    var s = Scene {};
    let id = add_mesh(s,panel);
    let orm, err = texture_rgb(s,2,1,[51,102,153,204,153,102],false);
    assert(err == "");
    let normal, problem = texture_rgb(s,1,1,[180,128,255],false);
    assert(problem == "");
    var mat = Material { roughness: 1,metallic: 1,normal_texture: normal,metallic_roughness_texture: orm,
                         occlusion_texture: orm,occlusion_strength: 0.75,
                         uv_sets: UVSets { normal: 1,occlusion: 1 } };
    instance(s,id,Transform {},mat);
    mat.uv_sets.normal = 0;
    instance(s,id,at(v(2,0,0)),mat);
    assert(save_scene(s,path) == "");
    var copy = Scene {};
    assert(load_scene(copy,path) == "");
    assert(copy.meshes.len == 1 && copy.instances.len == 2 && copy.meshes[0].has_uv1);
    assert(copy.uvs == panel.uvs && copy.uvs1 == panel.uvs1);
    assert(copy.normals == panel.normals && copy.faces == panel.faces);
    let m = copy.materials[0];
    assert(m.uv_sets.normal == 1 && m.uv_sets.occlusion == 1 && m.uv_sets.metallic_roughness == 0);
    assert(m.occlusion_texture == m.metallic_roughness_texture && copy.textures.len == 2);
    let sample = sample_material(copy,m,float2 { 0.25,0.5 },float3_0,float2 { 0.75,0.5 });
    assert(abs(sample.occlusion-0.85) < 1e-5);
    assert(abs(sample.roughness-0.4) < 1e-5 && abs(sample.metallic-0.6) < 1e-5);
    var world = World {};
    bake(world,copy);
    let a = mapped_normal(copy,m,world,0,float2_0,float3_0,v(1,0,0),v(1,0,0));
    let b = mapped_normal(copy,copy.materials[1],world,12,float2_0,float3_0,v(1,0,0),v(1,0,0));
    assert(a.z < -0.3 && b.y > 0.3);
    var extracted = Mesh {};
    assert(extract_mesh(extracted,copy,0) == "" && extracted.uvs1 == panel.uvs1);
    // A material with no map on UV1 must keep the original layout.
    s.materials[0].uv_sets = UVSets {};
    s.materials[1].uv_sets = UVSets {};
    assert(save_scene(s,"build/unreferenced.glb") == "");
    assert(load_scene(copy,"build/unreferenced.glb") == "" && copy.uvs1 == panel.uvs1);
    var one = Mesh {};
    box(one,float3_1);
    instance(s,add_mesh(s,one),at(v(4,0,0)),mat);
    assert(save_scene(s,path) == "material 2 primitive 2 missing TEXCOORD_1");
    assert(load_scene(copy,path) == "" && copy.instances.len == 2);
}

fn main() {
    check("build/lightmap.glb");
    check("build/lightmap.gltf");
    print("multiple UV and occlusion tests passed");
}
