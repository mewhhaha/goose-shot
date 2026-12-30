import shot from "../src";

// Two quads share the middle edge. UV0 folds back over itself on the right.
fn strip(m: Mesh&) {
    for y in 2 {
        for x in 3 {
            mesh_vertex(m,v(x-1,y,0),v(0,0,1),float2 { x%2,y });
        }
    }
    for p in m.positions { m.colors.push(float4 { 0.5+p.x*0.25,0.5,0.75,1 }); }
    mesh_strip(m,0,3,2);
    var before = Mesh {};
    asset::copy_part(before,m,asset::whole_mesh(m));
    var layout = unwrap::Layout {};
    let pack = unwrap::Settings { width:64,height:32,density:16,gutter:4 };
    assert(unwrap::pack(m,layout,pack,[unwrap::Seam { 1,4 }]) == "");
    assert(layout.charts.len == 2 && m.positions.len == 8 && layout.source.len == 8);
    for id,i in layout.source {
        assert(m.positions[i] == before.positions[id] && m.normals[i] == before.normals[id]);
        assert(m.uvs[i] == before.uvs[id] && m.colors[i] == before.colors[id]);
        if i >= 6 {
            assert((id == 1 || id == 4) && m.uvs1[i] != m.uvs1[id]);
        }
    }
    for f,i in m.faces {
        assert((int3 { layout.source[f.x],layout.source[f.y],layout.source[f.z] }) == before.faces[i]);
    }
}

// Encode world X in red so identical UV0 coordinates on opposite sides differ.
fn paint(s: const Scene&, pt: baker::Point, var maps: baker::Maps) -> baker::Maps {
    assert(pt.surface.g.z > 0.999 && pt.surface.n.z > 0.999);
    assert(length(pt.surface.p-(pt.local*v(-2,3,1)+v(1,0,0))) < 1e-5);
    maps.color.x = 0.375+pt.surface.p.x*0.125;
    maps
}

fn main() {
    var m = Mesh {};
    strip(m);
    var s = Scene {};
    let base,err = texture_rgba(s,2,1,[32,51,204,51,128,204,51,153],false);
    assert(err == "");
    let glow = pattern_texture(s,Pattern { kind:PatternKind.Checker,
                                           a:v(0.002,0.25,0.7),b:v(0.6,0.08,0.03),scale:v(4,2,1) });
    let orm = pattern_texture(s,Pattern { kind:PatternKind.Checker,
                                          a:v(0.2,0.375,0.875),b:v(0.9,0.625,0.125) });
    let original = Material { albedo:v(0.4,0.6,0.8),roughness:0.75,metallic:0.8,emission:v(2,1,0.5),
        texture:base,metallic_roughness_texture:orm,emission_texture:glow,alpha_mask:true,
        occlusion_texture:orm,occlusion_strength:0.6,uv_sets:UVSets { emission:1 } };
    let mat = add_material(s,original);
    let mesh = add_mesh(s,m);
    let mirror = Transform { translation:v(1,0,0),scale:v(-2,3,1) };
    instance(s,mesh,mirror,mat);
    instance(s,mesh,at(v(5,0,0)),mat);

    // The baker defaults to UV0. Reject that overlap before publishing anything.
    var cfg = baker::Settings { width:64,height:32,padding:2,channels:baker::Channels { occlusion:true } };
    let count = s.texels.len;
    assert(baker::bake(s,0,cfg) == "overlapping bake UVs at a texel center");
    assert(s.texels.len == count && s.textures.len == 3 && s.materials.len == 1 && s.instances[0].material == mat);
    cfg.uv_set = 1;
    assert(baker::bake_with(s,0,cfg,original,paint) == "");
    assert(s.instances[0].mesh == mesh && s.instances[1].mesh == mesh && s.meshes.len == 1);
    assert(s.instances[0].material != mat && s.instances[1].material == mat && s.materials[mat] == original);

    let path = "build/unwrap-bake.glb";
    assert(save_scene(s,path) == "");
    var copy = Scene {};
    assert(load_scene(copy,path) == "" && copy.instances.len == 2);
    assert(copy.meshes.len == 1 && copy.instances[0].mesh == copy.instances[1].mesh);
    assert(copy.positions == m.positions && copy.normals == m.normals && copy.faces == m.faces);
    assert(copy.uvs == m.uvs && copy.uvs1 == m.uvs1 && copy.colors == m.colors);
    assert(copy.instances[0].transform == mirror);
    let source = copy.materials[copy.instances[1].material];
    let baked = copy.materials[copy.instances[0].material];
    assert(source.texture >= 0 && source.uv_sets.base_color == 0 && source.texture != baked.texture);
    for x in 2 {
        let q = float2 { (x+0.5)/2,0.5 };
        let a = sample_material(s,original,q,float3_0);
        let b = sample_material(copy,source,q,float3_0);
        assert(length(a.albedo-b.albedo) < 0.008 && abs(a.alpha-b.alpha) < 0.002);
    }
    assert(baked.uv_sets.base_color == 1 && baked.uv_sets.emission == 1);
    assert(baked.uv_sets.occlusion == 1 && baked.uv_sets.metallic_roughness == 1);
    // Compare the entire reloaded atlas, including alpha and both padding rings.
    let live = s.materials[s.instances[0].material];
    for y in 32 {
        for x in 64 {
            let q = float2 { (x+0.5)/64,(y+0.5)/32 };
            let a = sample_material(s,live,float2_0,float3_0,q);
            let b = sample_material(copy,baked,float2_0,float3_0,q);
            assert(length(a.albedo-b.albedo) < 0.008 && length(a.emission-b.emission) < 0.011);
            assert(abs(a.alpha-b.alpha) < 0.002 && abs(a.occlusion-b.occlusion) < 0.002);
            assert(abs(a.metallic-b.metallic) < 0.002 && abs(a.roughness-b.roughness) < 0.002);
        }
    }
    print("unwrapped and reloaded mirrored PBR strip with shared geometry");
}
