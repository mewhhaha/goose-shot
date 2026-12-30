import shot from "../src";
import crest from "../studies";

fn small_map(s: Scene&, color: float3) -> i32 {
    let n,e = texture_linear(s,1,1,[color]);
    assert(e == "");
    n
}

fn scene(s: Scene&) {
    var mesh = Mesh {};
    panel(mesh);
    for uv,i in mesh.uvs {
        // The second chart changes the tangent basis and leaves a gutter.
        mesh.uvs1.push(float2 { uv.y,uv.x }*0.5+float2 { 0.25,0.25 });
        assert(paint_vertex(mesh,i,float4 { 0.25,0.6,0.45,0.8 }));
    }
    let id = add_mesh(s,mesh);
    let skin = small_map(s,v(0.65,0.18,0.6));
    let normal = small_map(s,v(0.64,0.42,1));
    let packed = small_map(s,v(0.71,0.6,0.52));
    let m = add_material(s,Material { albedo:v(0.5,0.6,0.7),roughness:0.65,metallic:0.86,emission:v(0.3,1,0.5),
        texture:skin,normal_texture:normal,normal_scale:1.28,metallic_roughness_texture:packed,alpha:0.8,
        occlusion_texture:packed,occlusion_strength:0.45 });
    instance(s,id,Transform { scale:v(-1.6,0.8,1.1) },m);
    instance(s,id,at(v(2,0,0)),m);
    let layer = decal::Paint { color:v(0.94,0.1,0.2),color_mix:0.52,metallic:0.21,metallic_mix:1,
        normal:v(0.3,0.6,0.75),normal_mix:0.65,emission:v(2.4,0,0.9),emission_mix:0.6 };
    let patch = decal::Projector { receiver:0,id:1,size:float2 { 1.2,1.2 },paint:layer };
    let gloss = decal::Projector { receiver:0,id:2,paint:decal::Paint { roughness:0.08,roughness_mix:0.74 } };
    assert(decal::place(s,patch) == "");
    assert(decal::place(s,gloss) == "");
    var sibling = patch;
    sibling.receiver = 1;
    assert(decal::place(s,sibling) == "");
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:0.64 };
}

fn compare(s: const Scene&, other: const Scene&, tolerance: f32) {
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    for pass in [Pass.Albedo,Pass.Metallic,Pass.Normal,Pass.Roughness,Pass.Emission] {
        let cfg = Render { pass:pass,width:23,height:23,spp:1 };
        render(s,cfg,a);
        render(other,cfg,b);
        for value,i in a { assert(distance(value,b[i]) < tolerance); }
    }
}

fn selected() {
    var s = Scene {};
    var control = Scene {};
    scene(s);
    scene(control);
    let original = s.materials[0];
    let other = s.instances[1];
    let count = s.texels.len;
    // Roughness can move below the earlier independent color,
    // normal, emission and metallic layers without changing the result.
    assert(decal::bake(s,0,[2],32,32,2,1) == "");
    assert(s.decals.len == 2 && s.decals[0].id == 1 && s.decals[1].receiver == 1);
    let m = s.materials[s.instances[0].material];
    assert(m.roughness == 1 && m.metallic == original.metallic && m.normal_texture == original.normal_texture);
    assert(m.texture == original.texture && m.occlusion_texture == original.occlusion_texture);
    assert(m.uv_sets.metallic_roughness == 1 && m.uv_sets.normal == 0 && m.uv_sets.base_color == 0);
    // U,V 0.25..0.75 occupy columns 8..23. Padding reaches exactly
    // two columns beyond the footprint, with original packed metal.
    let x = count+16*32;
    assert(s.texels[x+5] == float3_1 && s.texels[x+6] == s.texels[x+8]);
    assert(s.texels[x+6].z == 0.52 as f32);
    compare(s,control,0.00001);
    assert(decal::bake(s,0,[2],32,32,2,1) != "");
    assert(decal::bake(s,0,[],32,32,2,1) == "");
    assert(s.decals.len == 1 && s.decals[0].receiver == 1);
    assert(s.instances[1] == other && s.materials[0] == original && s.materials.len == 3);
    for value,i in control.texels { assert(s.texels[i] == value); }
    let final = s.materials[s.instances[0].material];
    assert(final.uv_sets.normal == 1 && final.normal_scale == 1 && final.alpha == original.alpha);
    assert(final.texture != original.texture && final.occlusion_texture == original.occlusion_texture);
    assert(final.emission.x == 2.4 as f32);
    compare(s,control,0.00001);
    assert(decal::remove(s,1,1));
    assert(save_scene(s,"build/decal-charts.glb") == "");
    var loaded = Scene {};
    assert(load_scene(loaded,"build/decal-charts.glb") == "");
    loaded.camera = s.camera;
    compare(loaded,control,0.012);
}

fn translated() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    let pose = Transform { rotation:spin(unit(v(0.5,1,0.2)),0.85),scale:v(-1.5,0.85,1.3) };
    instance(s,add_mesh(s,m),pose,Material { albedo:float3_0 });
    let paint = decal::Paint { color_mix:1,normal:v(0.35,0.2,0.9),normal_mix:1 };
    let mark = decal::Projector { receiver:0,id:1,size:float2 { 0.5,0.5 },paint:paint };
    for offset in [0.0 as f32,524288] {
        s.instances[0].transform.translation = rgb(offset);
        s.instances[0].material = 0;
        assert(decal::place(s,mark) == "");
        assert(decal::bake(s,0,[1],64,64,0) == "");
    }
    // Both the painted footprint and tangent-space slopes are local.
    assert(s.texels.len == 16384 && s.texels[..8192] == s.texels[8192..]);
    for i in 4096 {
        let x = i%64;
        let y = i/64;
        let painted = x >= 16 && x < 48 && y >= 16 && y < 48;
        assert(s.texels[i] == (if painted { float3_1 } else { float3_0 }));
    }
}

fn failed() {
    var s = Scene {};
    scene(s);
    let a = s.decals[0];
    let b = s.decals[1];
    let before = s.instances[0];
    assert(decal::bake(s,0,[1,1]) != "");
    assert(decal::bake(s,0,[99]) != "");
    s.decals[1].paint.color_mix = 0.5;
    assert(decal::bake(s,0,[2]) != "");
    s.decals[1] = b;
    let original = s.faces[1];
    s.faces[1] = s.faces[0];
    assert(decal::bake(s,0) == "overlapping decal bake UVs");
    s.faces[1] = original;
    // Even an overlap too small to contain any texel center is reported.
    for &uv in s.uvs { uv *= 0.00001; }
    s.faces[1] = s.faces[0];
    assert(decal::bake(s,0) == "overlapping decal bake UVs");
    s.faces[1] = original;
    for &uv in s.uvs { uv = float2_0; }
    assert(decal::bake(s,0) == "missing or degenerate decal bake UVs");
    s.meshes[0].has_uv1 = false;
    assert(decal::bake(s,0,[],32,32,1,1) == "missing decal bake UV set");
    s.meshes[0].has_uv1 = true;
    s.decals[0].paint.color.x = 8;
    assert(decal::bake(s,0,[],32,32,1,1) != "");
    s.decals[0] = a;
    assert(s.instances[0] == before && s.decals.len == 3 && s.decals[0] == a && s.decals[1] == b);
    assert(s.materials.len == 1 && s.textures.len == 3 && s.texels.len == 3);
}

fn main() {
    selected();
    translated();
    failed();
    var s = Scene {};
    crest::shield(s,Transform {},128);
    assert(decal::bake(s,0,[11],512,256) == "");
    assert(s.decals.len == 1 && s.decals[0].id == 23);
    assert(decal::bake(s,0,[],512,256) == "");
    assert(save_scene(s,"build/test-shield.glb") == "");
    print("verified isolated decal layers, packed channels, mirrored tangent transfer, gutters, GLB and rollback");
}
