import shot from "../src";

fn same(a: Pigment, b: Pigment) {
    assert(a.albedo == b.albedo && a.roughness == b.roughness && a.metallic == b.metallic);
}

fn center(s: const Scene&, pass: Pass) -> float3 {
    var values: float3[>..] = [];
    render(s,Render { width:65,height:65,spp:1,bounces:1,pass:pass },values);
    values[32*65+32]
}

fn finish_test() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    let coat = Material { albedo:v(0.1,0.2,0.8),roughness:0.72,metallic:0.1 };
    let metal = Material { albedo:v(0.7,0.3,0.2),roughness:0.18,metallic:0.9 };
    let paint = add_material(s,coat);
    let exposed = add_material(s,metal);
    let id = add_mesh(s,m);
    instance(s,id,Transform {},paint);
    instance(s,id,at(v(2,0,0)),paint);
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,fov:36 };
    point_light(s,v(0.6,0.3,1),rgb(6));
    let before = center(s,Pass.Beauty);
    assert(wear::bind(s,0,exposed,wear::Mask { amount:-1 }) == "invalid wear amount or offset");
    assert(wear::bind(s,0,exposed,wear::Mask { texture:12 }) != "");
    assert(s.materials.len == 2 && s.wear_layers.len == 0);
    assert(wear::bind(s,0,exposed,wear::Mask { amount:0 }) == "");
    assert(wear::bind(s,0,exposed,wear::Mask {}) != "");
    assert(s.instances[1].material == paint && s.materials[paint] == coat && s.materials[exposed] == metal);
    let surface = s.materials[s.instances[0].material];
    same(sample_material(s,surface,float2_0,float3_0),texture::factors(coat));
    assert(length(center(s,Pass.Beauty)-before) < 0.0001);
    s.wear_layers[0].mask.amount = 1;
    same(sample_material(s,surface,float2_0,float3_0),texture::factors(metal));
    assert(length(center(s,Pass.Beauty)-before) > 0.05);
    s.wear_layers[0].mask.amount = 0.5;
    let half = (metal.albedo+coat.albedo)*0.5;
    assert(length(center(s,Pass.Albedo)-half) < 1e-6);
    assert(abs(center(s,Pass.Roughness).x-0.45) < 1e-6 && abs(center(s,Pass.Metallic).y-0.5) < 1e-6);
    assert(save_scene(s,"build/live-wear.glb") == "call wear::bake before exporting a mixed surface");
    assert(wear::bake(s,0,16,16) == "");
    assert(length(center(s,Pass.Albedo)-half) < 1e-6);
    assert(save_scene(s,"build/wear-half.glb") == "");
    var copy = Scene {};
    copy.camera = s.camera;
    assert(load_scene(copy,"build/wear-half.glb") == "");
    assert(length(center(copy,Pass.Albedo)-half) < 0.006);
    assert(abs(center(copy,Pass.Roughness).x-0.45) < 0.002 && abs(center(copy,Pass.Metallic).x-0.5) < 0.002);
    assert(copy.instances[1].material == paint);
}

fn masks() {
    var s = Scene {};
    var plate = Mesh {};
    panel(plate);
    let paint = add_material(s,Material { albedo:v(1,0,0),roughness:0.8 });
    let metal = add_material(s,Material { albedo:v(0,0,1),roughness:0.2,metallic:1 });
    for i in plate.positions.len {
        assert(paint_vertex(plate,i,float4 { 1,1,1,plate.uvs[i].x }));
    }
    let id = add_mesh(s,plate);
    for i in 3 { instance(s,id,at(v(2*i,0,0)),paint); }
    let noise = pattern_texture(s,Pattern { kind:PatternKind.Noise,scale:v(9,8,7),seed:57 });
    let map,issue = texture_rgba(s,2,1,[128,0,32,51,255,255,0,230],false);
    assert(issue == "");
    assert(wear::bind(s,0,metal,wear::Mask { texture:noise }) == "");
    assert(wear::bind(s,1,metal,wear::Mask { texture:map,channel:ScalarChannel.Alpha,invert:true }) == "");
    assert(wear::bind(s,2,metal,wear::Mask { vertex:true,channel:ScalarChannel.Alpha,amount:0.5 }) == "");
    let a = s.materials[s.instances[0].material];
    let b = s.materials[s.instances[1].material];
    let c = s.materials[s.instances[2].material];
    let p = v(0.15,-0.28,0);
    let uv = float2 { 0.25,0.75 };
    let old = sample_material(s,a,uv,p);
    let t = Transform { translation:v(2,-1,4),rotation:spin(unit(v(2,1,3)),1.1),scale:v(-1,2.1,0.7) };
    s.instances[0].transform = t;
    let world = rotate(t.rotation,p*t.scale)+t.translation;
    let moved = sample_material(s,a,uv,world);
    assert(abs(old.metallic-moved.metallic) < 0.000005);
    assert(abs(sample_material(s,b,uv,p).metallic-0.8) < 1e-6);
    let pt = SamplePoint { p,v(0,0,1),uv,v(0,0,1),true,uv,float4 { 1,1,1,0.25 } };
    assert(sample_material(s,c,pt).metallic == 0.125);
    var expected: Pigment[>..] = [];
    for y in 8 {
        for x in 16 {
            let coord = float2 { (x+0.5)/16,(y+0.5)/8 };
            let pos = v(coord.x-0.5,0.5-coord.y,0);
            let here = rotate(t.rotation,pos*t.scale)+t.translation;
            expected.push(sample_material(s,a,coord,here));
        }
    }
    for i in 3 { assert(wear::bake(s,i,16,8) == ""); }
    assert(save_scene(s,"build/wear-masks.gltf") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/wear-masks.gltf") == "");
    for item,i in expected {
        let q = float2 { (i%16+0.5)/16,(i/16+0.5)/8 };
        let baked = sample_material(copy,copy.materials[copy.instances[0].material],q,p);
        assert(abs(item.metallic-baked.metallic) < 0.0021 && abs(item.roughness-baked.roughness) < 0.0021);
        assert(length(item.albedo-baked.albedo) < 0.007);
        let z = sample_material(copy,copy.materials[copy.instances[2].material],q,p);
        assert(abs(z.metallic-q.x*0.5) < 0.0021);
    }
}

fn shared_inputs() {
    var s = Scene {};
    var panel0 = Mesh {};
    panel(panel0);
    let m = add_mesh(s,panel0);
    let paint = add_material(s,Material {});
    let map = pattern_texture(s,Pattern { kind:PatternKind.Wood });
    let metal = add_material(s,Material { albedo:float3_1,texture:map });
    assert(name_material(s,paint,"Enamel") == "");
    instance(s,m,Transform {},paint);
    instance(s,m,at(v(2,0,0)),metal);
    assert(wear::bind(s,0,metal,wear::Mask { vertex:true }) != "");
    s.materials[metal].uv_sets.base_color = 2;
    assert(wear::bind(s,0,metal,wear::Mask {}) == "missing wear source UV set");
    s.materials[metal].uv_sets.base_color = 0;
    assert(s.wear_layers.len == 0 && s.materials.len == 2);
    assert(wear::bind(s,0,metal,wear::Mask {}) == "");
    let live = s.instances[0].material;
    assert(material_name(s,live) == "Enamel");
    assert(add_variant(s,"Worn") == "");
    assert(bind_variant(s,1,"Worn",live) == "bake wear before assigning a variant");
    let _,bad = bake_texture(s,0,16,16);
    assert(bad == "use wear::bake for a mixed surface" && s.texels.len == 0);
    // The second instance is the only direct user of the exposed metal.
    // Baking it must still leave the first instance's live source intact.
    let id,err = bake_texture(s,1,16,16);
    assert(err == "" && id == 1 && s.instances[1].material != metal);
    assert(s.materials[metal].texture == map);
    assert(wear::bake(s,0,16,16) == "");
    let baked = s.instances[0].material;
    assert(material_name(s,baked) == "Enamel" && bind_variant(s,1,"Worn",baked) == "");
    assert(select_variant(s,"Worn") == "" && s.instances[1].material == baked);
    assert(save_scene(s,"build/wear-shared.glb") == "");
}

fn main() {
    shared_inputs();
    finish_test();
    masks();
    print("paint wear endpoints, channels, point and debug passes, local masks and chart export passed");
}
