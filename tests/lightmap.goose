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

fn mixed() {
    var plain = Mesh {};
    var mapped = Mesh {};
    panel(plain);
    panel(mapped);
    mapped.uvs1.append(mapped.uvs);
    for &uv in mapped.uvs { uv = float2 { 0.25,0.5 }; }
    var s = Scene {};
    let plain_id = add_mesh(s,plain);
    instance(s,plain_id,at(v(-2,0,0)),Material {});
    // No map is bound here. The UV selector must not affect a factor-only mask.
    s.materials[0].alpha_mask = true;
    s.materials[0].uv_sets.base_color = 1;
    assert(validate(s) == "");
    var pixels: float3[>..] = [];
    let cfg = Render { width:33,height:33,pass:Pass.Albedo,spp:1 };
    s.camera = Camera { eye:v(0,0,1),aim:float3_0,fov:90 };
    render(s,cfg,pixels);

    let mask,err = texture_rgba(s,2,1,[255,255,255,255,255,255,255,0]);
    assert(err == "");
    let card = Material { albedo:v(1,0,0),texture:mask,alpha_mask:true,
                          uv_sets:UVSets { base_color:1 } };
    instance(s,add_mesh(s,mapped),Transform {},card);
    instance(s,add_mesh(s,plain),at(v(0,0,-0.5)),Material { albedo:v(0,1,0) });
    assert(save_scene(s,"build/mixed-uv.glb") == "");
    var other = Scene {};
    assert(load_scene(other,"build/mixed-uv.glb") == "");
    assert(other.uvs1.len == 12 && !other.meshes[0].has_uv1 &&
           other.meshes[1].has_uv1 && !other.meshes[2].has_uv1);
    assert(other.uvs1[4..8] == mapped.uvs1);
    other.camera = s.camera;
    render(other,cfg,pixels);
    assert(pixels[33*16+12].x == 1 && pixels[33*16+20].y == 1);
    var combined = Mesh {};
    assert(load_mesh(combined,"build/mixed-uv.glb") == "");
    assert(combined.uvs1 == other.uvs1);
    subdivide(mapped,1);
    assert(mapped.uvs1.len == mapped.positions.len);
    assert(mapped.uvs1[4] == float2 { 0.5,1.0 });
}

fn main() {
    check("build/lightmap.glb");
    check("build/lightmap.gltf");
    mixed();
    print("multiple UV and occlusion tests passed");
}
