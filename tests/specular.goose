import shot from "../src";

fn near(a: f32, b: f32) { assert(abs(a-b) < 0.000002); }
fn triplet(a: float3, b: float3) { assert(distance(a,b) < 0.000003); }

fn check_lobes() {
    var lut = Energy {};
    prepare_energy(lut);
    // IOR 1.5 gives 4% dielectric F0. Clamp each channel before
    // applying the strength, including when a tint is greater than 1.
    var m = Material { albedo:float3_0,roughness:0.5,specular:0.4,specular_color:v(50,2,0.5) };
    let f = finish(m);
    triplet(f.f0,v(0.4,0.032,0.008));
    near(f.dielectric,0.4);
    near(f.f90,0.4);
    // Directly evaluate the single-scattering lobe without the optional
    // energy compensation. Normal incidence and grazing are independent.
    let nv: f32 = 0.6;
    let view = ViewTerms { v(0.8,0,0.6),nv,0,1,smith_denominator(nv,f.a2),0 };
    let ggx = specular(nv,nv,0.6,f.a2);
    for j in 17 {
        let vh: f32 = j/16.0;
        let p = trig::pow(1.0-vh,5);
        let expected = lerp(v(0.4,0.032,0.008),rgb(0.4),p);
        triplet(evaluate_view(f,view,nv,vh,0.6)/ggx,expected);
    }
    m.ior = 2;
    m.specular_color = v(1,0.5,0);
    m.specular = 0.45;
    triplet(finish(m).f0,v(0.05,0.025,0));
    m.metallic = 0.25;
    m.albedo = v(0.8,0.4,0.16);
    triplet(finish(m).f0,v(0.2375,0.11875,0.04));
    near(finish(m).f90,0.5875);
    m.metallic = 1;
    let conductor = finish(m);
    m.specular = 0;
    assert(finish(m) == conductor);
    m.metallic = 0;
    let matte = finish(m);
    assert(!matte.glossy);
    triplet(evaluate(matte,lut,1,0.4,0.8,0.3),m.albedo*(0.4*INV_PI));
    m.transmission = 1;
    let clear = finish(m);
    near(sampled_lobes(clear,0.2,0,1).glass,1);
    m.specular = 0.45;
    let glass = finish(m);
    near(sampled_lobes(glass,0.2,0,1).glass,1.0-(0.05+0.4*trig::pow(0.8,5)));
    m.rough_transmission = true;
    let rough = finish(m);
    near(sampled_lobes(rough,0.2,0,1).glass,1.0-(0.05+0.4*trig::pow(0.8,5)*0.5));
    // Do not suppress a clearcoat when the substrate is matte.
    m.specular = 0;
    m.clearcoat = 1;
    let coat = finish(m);
    assert(peak(evaluate(coat,lut,1,1,1,1)) > 0);
}

fn check_maps(s: const Scene&) {
    let m .= s.materials[0];
    assert(m.specular_texture >= 0 && m.specular_color_texture >= 0);
    assert(m.uv_sets.specular == 1 && m.uv_sets.specular_color == 0);
    // The shared offset moves UV0 to texel 1 and UV1 to texel 0.
    let p = sample_material(s,m,float2 { 0.5,0.5 },float3_0,float2 { 0,0.5 });
    near(p.specular,0.75*64/255);
    // 128 sRGB is 0.21586 in scene linear. The green channel is white.
    triplet(p.specular_color,v(2*0.2158605,0.5,0));
    near(p.alpha,1);
    var look = finish(m);
    map_finish(look,p);
    triplet(look.f0,p.specular_color*(p.specular*0.04));
    near(look.f90,p.specular);
    let first = look;
    map_finish(look,p);
    assert(look == first);
}

fn grazing() {
    var lut = Energy {};
    prepare_energy(lut);
    let nv: f32 = 0.1;
    let wo = v(sqrt(1-nv*nv),0,nv);
    for eta in [1.01 as f32,1.15,1.333,1.5] {
        let m = Material { albedo:float3_1,roughness:0.5,ior:eta };
        let original = finish(m);
        let edge = fifth(1-nv);
        let initial = sampled_lobes(original,nv,0,1).glass;
        for weight in [1.0 as f32,0.999999,254.0/255.0] {
            for tint in [1.0 as f32,0.999999] {
                var test = m;
                test.specular = weight;
                test.specular_color = rgb(tint);
                let f = finish(test);
                let view = view_terms(f,lut,wo,nv);
                let d = normal_f0(eta)*weight*tint;
                let transmitted = sampled_lobes(f,nv,0,1).glass;
                near(transmitted,1-d-(weight-d)*edge*min(1.0,normal_f0(eta)*25.0));
                assert(transmitted >= initial-0.000002 && transmitted-initial < 0.004);
                let diffuse = evaluate_view(f,view,nv,nv,1,float3_0,true);
                near(diffuse.x/(nv*INV_PI),transmitted);
                test.rough_transmission = true;
                let rough = finish(test);
                near(sampled_lobes(rough,nv,0,1).glass,1-d-(weight-d)*edge*0.5);
            }
        }
    }
}

fn maps() {
    var s = Scene {};
    var wall = Mesh {};
    panel(wall);
    wall.uvs1.append(wall.uvs);
    let shared,issue = texture_rgba(s,2,1,[8,114,11,64,128,255,0,192]);
    assert(issue == "");
    let mat = Material { uv_offset:float2 { 0.25,0 },uv_sets:UVSets { specular:1 },
                         specular:0.75,specular_color:v(2,0.5,1),specular_texture:shared,specular_color_texture:shared };
    instance(s,add_mesh(s,wall),Transform {},mat);
    check_maps(s);
    for path in ["build/specular.glb","build/specular.gltf"] {
        assert(save_scene(s,path) == "");
        var copy = Scene {};
        let sky,err = texture_rgb(copy,1,1,[10,20,30]);
        assert(err == "");
        copy.environment_texture = sky;
        assert(load_scene(copy,path) == "");
        assert(copy.textures.len == 3 && copy.environment_texture == 0);
        check_maps(copy);
    }
    let opaque,problem = texture_rgb(s,1,1,[0,0,0]);
    assert(problem == "");
    s.materials[0].specular_texture = opaque;
    near(sample_material(s,s.materials[0],float2_0,float3_0).specular,0.75);
    for bad in [-0.01,1.01] {
        s.materials[0].specular = bad as f32;
        assert(validate(s) != "" && save_scene(s,"build/bad-specular.glb") != "");
    }
    s.materials[0] = mat;
    s.materials[0].specular_color.y = -0.5;
    assert(validate(s) != "" && save_scene(s,"build/bad-specular.glb") != "");
    s.materials[0] = mat;
    s.materials[0].specular_color_texture = 44;
    assert(validate(s) != "" && save_scene(s,"build/bad-specular.glb") != "");
    let checker = pattern_texture(s,Pattern { kind:PatternKind.Checker,a:float3_0,b:float3_1 });
    s.materials[0] = mat;
    s.materials[0].specular_texture = checker;
    assert(validate(s) != "" && save_scene(s,"build/bad-specular.glb") != "");
}

fn center(s: const Scene&, bounces: i64) -> float3 {
    var pixels: float3[>..] = [];
    render(s,Render { width:65,height:65,spp:1,bounces:bounces },pixels);
    pixels[pixels.len/2]
}

fn paths() {
    var s = Scene {};
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:1 };
    s.environment = float3_0;
    var wall = Mesh {};
    panel(wall);
    let m = Material { albedo:float3_0,roughness:0.4,specular:0.4,specular_color:v(3,1,0) };
    instance(s,add_mesh(s,wall),Transform {},m);
    point_light(s,v(0,0,2),rgb(2));
    let direct = center(s,1);
    assert(direct.x > 2.9*direct.y && direct.y > 0.01 && direct.z < 0.00001);
    triplet(direct,center(s,2));
    let data,err = texture_rgba(s,1,1,[0,0,0,102],false);
    assert(err == "");
    s.materials[0].specular = 1;
    s.materials[0].specular_texture = data;
    triplet(direct,center(s,1));
    triplet(direct,center(s,2));
    s.materials[0].specular = 0;
    assert(center(s,1) == float3_0 && center(s,2) == float3_0);
    // The perspective, untextured, one-bounce case takes the fast
    // point-light path. An oblique half-angle exercises F90 in blue.
    s.camera = Camera { eye:v(3,0,1),aim:float3_0 };
    s.materials[0] = m;
    s.lights[0].center = v(-3,0,1);
    let glint = center(s,1);
    assert(glint.x > glint.y && glint.y > glint.z && glint.z > 0.00001);
    triplet(glint,center(s,2));
    s.materials[0].specular = 1;
    s.materials[0].specular_texture = data;
    triplet(glint,center(s,1));
    triplet(glint,center(s,2));
}

fn fixture() {
    var s = Scene {};
    var sphere_mesh = Mesh {};
    sphere(sphere_mesh,0.58,4);
    let mesh = add_mesh(s,sphere_mesh);
    // Four identical shapes for the public rendering comparison.
    for weight,slot in [0.0,0.38,1.0,1.0] {
        let mat = Material { albedo:v(0.055,0.12,0.17),roughness:0.33,specular:weight as f32,
                             specular_color:if slot == 3 { v(8,1,0.15) } else { float3_1 } };
        instance(s,mesh,at(v((slot-1.5)*1.32,0,0)),mat);
    }
    assert(save_scene(s,"build/reflection.glb") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/reflection.glb") == "");
    for &m,i in s.materials { assert(finish(m) == finish(copy.materials[i])); }
}

fn main() {
    check_lobes();
    grazing();
    maps();
    paths();
    fixture();
    print("dielectric reflection factors, color, alpha, dual UVs, lobes and GLB reload passed");
}
