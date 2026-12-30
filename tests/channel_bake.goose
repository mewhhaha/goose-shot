import shot from "../src";

fn raw(s: Scene&, mesh: Mesh&) -> Material {
    let a = pattern_texture(s,Pattern { kind:PatternKind.Checker,a:v(0.01,0.2,0.75),b:v(0.78,0.5,0.09) });
    let b = pattern_texture(s,Pattern { kind:PatternKind.Checker,a:v(0.36,0.125,0.875),b:v(0.9,0.875,0.125) });
    let e = pattern_texture(s,Pattern { kind:PatternKind.Checker,a:v(0.25,0.01,0.7),b:float3_0,scale:v(1,0,1) });
    let m = Material { albedo:v(0.4,0.6,0.94),roughness:0.73,metallic:0.81,emission:v(2,1.5,0.9),
                       texture:a,metallic_roughness_texture:b,emission_texture:e,
                       occlusion_texture:b,occlusion_strength:0.82 };
    let id = add_material(s,m);
    let shape = add_mesh(s,mesh);
    instance(s,shape,Transform {},id);
    instance(s,shape,at(v(2,0,0)),id);
    m
}

fn fail_sample(s: const Scene&, pt: baker::Point, var src: baker::Maps) -> baker::Maps {
    if pt.surface.uv.x > 0.8 { src.roughness = 1.01; }
    src
}

fn check_maps() {
    var s = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    let original = raw(s,mesh);
    assert(name_material(s,0,"Painted steel") == "");
    let cfg = baker::Settings { width:8,height:4,channels:baker::Channels { occlusion:true } };
    assert(baker::save(s,0,"build/chart.glb",cfg) == "");
    assert(save_scene(s,"build/chart.gltf") == "");
    assert(s.instances[0].material == 1 && s.instances[1].material == 0 && s.materials[0] == original);
    assert(material_name(s,1) == "Painted steel");
    let baked = s.materials[1];
    assert(baked.metallic_roughness_texture == baked.occlusion_texture && s.textures.len == 6);
    var copy = Scene {};
    assert(load_scene(copy,"build/chart.glb") == "");
    for y in 4 {
        for x in 8 {
            let uv = float2 { (x+0.5)/8,(y+0.5)/4 };
            let a = sample_material(s,original,uv,float3_0);
            let b = sample_material(s,baked,uv,float3_0);
            assert(length(a.albedo-b.albedo) < 1e-6 && length(a.emission-b.emission) < 1e-6);
            assert(abs(a.roughness-b.roughness) < 1e-6 && abs(a.metallic-b.metallic) < 1e-6);
            assert(abs(a.occlusion-b.occlusion) < 1e-6);
            let c = sample_material(copy,copy.materials[1],uv,float3_0);
            assert(length(a.albedo-c.albedo) < 0.009 && length(a.emission-c.emission) < 0.011);
            assert(abs(a.roughness-c.roughness) < 0.002 && abs(a.metallic-c.metallic) < 0.002);
            assert(abs(a.occlusion-c.occlusion) < 0.002);
        }
    }
    let pixels = s.texels.len;
    assert(baker::bake_with(s,1,cfg,original,fail_sample) == "roughness sample outside [0,1]");
    assert(baker::save(s,1,"build/missing-baker-directory/test.glb",cfg) != "");
    assert(s.instances[1].material == 0 && s.materials.len == 2 && s.materials[0] == original);
    assert(s.material_names.len == 2 && material_name(s,0) == "Painted steel");
    assert(s.texels.len == pixels && s.textures.len == 6);
    s.materials[0].emission_texture = 44;
    assert(baker::save(s,1,"build/chart.glb",cfg) == "invalid emission texture");
    s.materials[0] = original;
    assert(baker::bake(s,1,baker::Settings { uv_set:1 }) != "");
    assert(s.texels.len == pixels && s.textures.len == 6 && s.instances[1].material == 0);
    assert(add_variant(s,"Steel") == "" && bind_variant(s,1,"Steel",1) == "");
    assert(select_variant(s,"Steel") == "");
    assert(baker::bake_with(s,1,cfg,original,fail_sample) == "reset material variant before baking");
    assert(baker::save(s,1,"build/chart.glb",cfg) == "reset material variant before baking");
    assert(s.instances[1].material == 1 && s.materials.len == 2 && s.texels.len == pixels && s.textures.len == 6);
    assert(select_variant(s,"") == "" && s.instances[1].material == 0);
    assert(baker::bake(s,1,baker::Settings { width:4,height:4 }) == "");
    let last = s.materials[s.instances[1].material];
    assert(last.occlusion_texture == original.occlusion_texture);
    assert(texture::sample(s,last.metallic_roughness_texture,float2_0,float3_0).x == 1);
}

fn green(s: const Scene&, pt: baker::Point, var source: baker::Maps) -> baker::Maps {
    assert(pt.surface.n.z > 0.99 && pt.surface.g.z > 0.99);
    source.color = v(0,1,0);
    source.roughness = 0.25;
    source.metallic = 0.0;
    source.alpha = 0.25;
    source
}

fn partial() {
    var s = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    for uv in mesh.uvs { mesh.uvs1.push(uv*0.5+float2 { 0.25,0.25 }); }
    let original = raw(s,mesh);
    s.instances[0].transform.scale.x = -1;
    let cfg = baker::Settings { width:8,height:8,padding:1,uv_set:1,
                                channels:baker::Channels { emission:false,metallic:false } };
    assert(baker::bake_with(s,0,cfg,original,green) == "");
    let result = s.materials[1];
    assert(result.emission_texture == original.emission_texture && result.occlusion_texture == original.occlusion_texture);
    assert(result.uv_sets.base_color == 1 && result.uv_sets.metallic_roughness == 1);
    let uv = float2 { 0.125,0.125 };
    let q = float2 { 0.3125,0.3125 };
    let mid = sample_material(s,result,uv,float3_0,q);
    assert(mid.albedo == v(0,0.6,0) && mid.alpha == 0.25);
    assert(mid.metallic == original.metallic*0.875 && mid.roughness == original.roughness*0.25);
    let edge = sample_material(s,result,uv,float3_0,float2 { 0.1875,0.1875 });
    assert(edge.albedo == mid.albedo && edge.alpha == mid.alpha && edge.roughness == mid.roughness);
    let outside = sample_material(s,result,uv,float3_0,float2 { 0.0625,0.0625 });
    assert(outside.albedo == float3_0);
    assert(save_scene(s,"build/chart-alpha.glb") == "");
}

fn unlit() {
    var scene = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    for uv in mesh.uvs { mesh.uvs1.push(uv); }
    let tex,problem = texture_rgba(scene,2,1,[128,192,64,204,64,32,255,41]);
    assert(problem == "");
    let material = Material { albedo:float3_0,emission:v(0.6,0.7,0.8),ior:1,
                              texture:tex,emission_texture:tex,alpha:0.9,alpha_mask:true,unlit_base:true };
    instance(scene,add_mesh(scene,mesh),Transform {},material);
    assert(save_scene(scene,"build/chart-unlit-source.glb") == "");
    var s = Scene {};
    assert(load_scene(s,"build/chart-unlit-source.glb") == "");
    let bad = baker::Settings { width:2,height:1,channels:baker::Channels { color:false } };
    assert(baker::bake(s,0,bad) == "unlit material baking needs base color");
    let cfg = baker::Settings { width:2,height:1,uv_set:1 };
    assert(baker::save(s,0,"build/chart-unlit.glb",cfg) == "");
    assert(s.textures.len == 2);
    var copy = Scene {};
    assert(load_scene(copy,"build/chart-unlit.glb") == "");
    let m = copy.materials[copy.instances[0].material];
    assert(m.unlit_base && m.alpha_mask && m.uv_sets.base_color == 1 && m.uv_sets.emission == 1);
    for x in 2 {
        let uv = float2 { (x+0.5)/2,0.5 };
        let expected = sample_material(scene,material,uv,float3_0);
        let sample = sample_material(copy,m,float2_0,float3_0,uv);
        assert(length(sample.emission-expected.emission) < 0.008);
        assert(abs(sample.alpha-expected.alpha) < 0.002);
    }
}

fn main() {
    unlit();
    check_maps();
    partial();
    var s = Scene {};
    var mesh = Mesh {};
    box(mesh,float3_1);
    raw(s,mesh);
    let settings = baker::Settings { width:8,height:4 };
    assert(baker::save(s,0,"build/chart.glb",settings) == "overlapping bake UVs at a texel center");
    assert(s.texels.len == 0 && s.materials.len == 1 && s.instances[0].material == 0);
    print("multi-map chart, factors, alpha, padding, overlap, transactional save and primitive isolation passed");
}
