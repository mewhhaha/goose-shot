import shot from "../src";

fn close(a: f32, b: f32) { assert(abs(a-b) < 0.00001); }

// Use scene-linear moments so tone mapping and display exposure cannot
// conceal the orientation or the eccentricity of the reflected point.
fn moments(s: const Scene&, depth: i64 = 1) -> float3 {
    var pixels: float3[>..] = [];
    render(s,Render { width:129,height:129,spp:1,bounces:depth },pixels);
    var moment = float3_0;
    for c,k in pixels {
        assert(finite3(c) && c.x >= 0);
        let x: f32 = k%129-64;
        let y: f32 = k/129-64;
        moment += v(x*x,y*y,x*y)*c.x;
    }
    moment
}

fn verify_factors(s: const Scene&) {
    let m .= s.materials[0];
    close(m.anisotropy,0.8);
    close(m.anisotropy_rotation,-PI/5);
    assert(m.uv_sets.anisotropy == 1 && m.uv_sets.sheen_roughness == 1);
    let p = sample_material(s,m,float2 { 0.75,0.5 },float3_0,float2 { 0.25,0.5 });
    close(p.anisotropy,0.8*204/255);
    close(p.direction.x,sqrt(0.5 as f32));
    close(p.direction.y,sqrt(0.5 as f32));
    close(p.sheen_color.x,0.4);
    close(p.sheen_color.y,0.5);
    close(p.sheen_color.z,0);
    close(p.sheen_roughness,0.7*72/255);
    close(p.alpha,1);
}

fn brushed() {
    var s = Scene {};
    s.environment = float3_0;
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:1.04 };
    var wall = Mesh {};
    panel(wall);
    wall.uvs1.append(wall.uvs);
    let metal = Material { albedo:rgb(0.93),roughness:0.23,metallic:1 };
    instance(s,add_mesh(s,wall),Transform {},metal);
    point_light(s,v(0,0,0.7),rgb(1));
    let zero = moments(s);
    s.materials[0].anisotropy_rotation = 0.83;
    s.materials[0].sheen_roughness = 0.62;
    assert(moments(s) == zero);
    s.materials[0].anisotropy_rotation = 0;
    s.materials[0].anisotropy = 0.8;
    let a = moments(s);
    s.materials[0].anisotropy_rotation = 0.5*PI;
    let b = moments(s);
    print("brush moment x/y ",a.x/a.y,"  turned ",b.x/b.y);
    assert(a.x > 4*a.y && b.y > 4*b.x && abs(b.y/a.x-1) < 0.01);
    let brush,e = texture_rgb(s,2,1,[255,255,204,255,255,204],false);
    assert(e == "");
    s.materials[0].anisotropy_texture = brush;
    s.materials[0].uv_sets.anisotropy = 1;
    s.materials[0].anisotropy_rotation = 0;
    let tilted = moments(s);
    for &uv in s.uvs1 { uv.x = 1-uv.x; }
    let mirrored = moments(s,2);
    print("RG tilted xy/xx ",tilted.z/tilted.x,"  mirrored ",mirrored.z/mirrored.x);
    assert(tilted.z > tilted.x/2 && mirrored.z < -mirrored.x/2);
    let sheen,t = texture_rgb(s,2,1,[0,0,255,255,255,0],true);
    let rough,r = texture_rgba(s,2,1,[1,200,30,72,99,51,5,170],false);
    assert(t == "" && r == "");
    s.materials[0].anisotropy_rotation = -PI/5;
    s.materials[0].sheen_color = v(0.4,0.5,0.9);
    s.materials[0].sheen_roughness = 0.7;
    s.materials[0].sheen_color_texture = sheen;
    s.materials[0].sheen_roughness_texture = rough;
    s.materials[0].uv_sets.sheen_roughness = 1;
    verify_factors(s);
    for path in ["build/fibers.glb","build/fibers.gltf"] {
        assert(save_scene(s,path) == "");
        var other = Scene {};
        assert(load_scene(other,path) == "");
        verify_factors(other);
    }
    let valid = s.materials[0];
    s.materials[0].anisotropy = 1.01;
    assert(validate(s) != "" && save_scene(s,"build/bad-brush.glb") != "");
    s.materials[0] = valid;
    s.materials[0].sheen_roughness = -0.01;
    assert(validate(s) != "");
}

fn boundaries() {
    var s = Scene {};
    let shared,issue = texture_rgba(s,2,1,[255,0,255,0,0,255,0,255],false);
    assert(issue == "");
    let m = Material { uv_sets:UVSets { anisotropy:1,sheen_roughness:1 },anisotropy:1,
                      anisotropy_texture:shared,sheen_color:float3_1,sheen_roughness:1,
                      sheen_color_texture:shared,sheen_roughness_texture:shared };
    let uv = float2 { 0.75,0.5 };
    let left = sample_material(s,m,uv,float3_0,float2 { 0.25,0.5 });
    assert(left.sheen_color == v(0,1,0) && left.sheen_roughness == 0 && left.alpha == 1);
    assert(left.anisotropy == 1 && left.direction.x > 0.7 && left.direction.y < -0.7);
    // At the wrap boundary and at the midpoint the two directions
    // cancel. The neutral direction falls back to the local tangent.
    for i in -2..3 {
        let edge = sample_material(s,m,uv,float3_0,float2 { i*0.5,0.5 });
        assert(edge.anisotropy == 0.5 && edge.sheen_roughness == 0.5);
        assert(edge.direction == (float2 { 1,0 }) && edge.alpha == 1);
    }
    let hdr,problem = texture_linear(s,1,1,[v(3e38,0.5,0.1)]);
    assert(problem == "");
    let fabric = Material { anisotropy:0.8,anisotropy_texture:hdr,sheen_color:float3_1,
                            sheen_roughness:0.42,sheen_color_texture:hdr,sheen_roughness_texture:hdr };
    let p = sample_material(s,fabric,float2_0,float3_0);
    assert(p.direction == (float2 { 1,0 }) && p.sheen_color == v(1,0.5,0.1));
    close(p.sheen_roughness,0.42);
    var wall = Mesh {};
    panel(wall);
    instance(s,add_mesh(s,wall),Transform {},fabric);
    point_light(s,v(3,0,0.31),rgb(15));
    s.camera = Camera { eye:v(4,0,0.03),aim:float3_0 };
    var pixels: float3[>..] = [];
    render(s,Render { width:33,height:33,spp:1 },pixels);
    for c in pixels { assert(texture::valid_rgb(c)); }
}

fn mirrored_frame() {
    for x in [-1,1] {
        for y in [-1,1] {
            var s = Scene {};
            var wall = Mesh {};
            panel(wall);
            for uv in wall.uvs { wall.uvs1.push(float2 { 1-uv.x,uv.y }); }
            let rot = spin(unit(v(1,2,3)),0.85);
            let tex,problem = texture_linear(s,1,1,[v(0.8,0.9,1)]);
            assert(problem == "");
            let mat = Material { uv_sets:UVSets { anisotropy:1 },anisotropy:1,anisotropy_texture:tex };
            instance(s,add_mesh(s,wall),Transform { rotation:rot,scale:v(2*x,0.41*y,0.9) },mat);
            var w = World {};
            bake(w,s);
            let d = sample_material(s,mat,float2_0,float3_0).direction;
            let expected = rotate(rot,v(-0.6*x,-0.8*y,0));
            for side in [-1,1] {
                var f = finish(mat);
                brush_frame(f,mat,w,0,w.facets[0].normal*side,d);
                assert(distance(f.tangent,expected) < 0.000002);
            }
        }
    }
}

fn cloth() {
    var s = Scene {};
    s.environment = float3_0;
    var wall = Mesh {};
    panel(wall);
    instance(s,add_mesh(s,wall),Transform {},Material { albedo:rgb(0.13),roughness:0.8 });
    point_light(s,v(3,0,0.31),rgb(15));
    var pixels: float3[>..] = [];
    for z in [0.41,0.03,0.0004] {
        s.camera = Camera { eye:v(4,0,z as f32),aim:float3_0 };
        s.materials[0].sheen_color = float3_0;
        let cfg = Render { width:33,height:33,spp:1 };
        render(s,cfg,pixels);
        let control = pixels[pixels.len/2];
        s.materials[0].sheen_color = v(0.85,0.17,0.01);
        s.materials[0].sheen_roughness = 0.42;
        render(s,cfg,pixels);
        for c in pixels { assert(finite3(c)); }
        let fuzz = pixels[pixels.len/2];
        print("cloth z ",z," red ",fuzz.x,"  control ",control.x);
        assert(fuzz.x > 2*control.x && fuzz.x > fuzz.y && fuzz.y > fuzz.z);
    }
    // With no diffuse or Fresnel reflection, the cloth lobe can be the
    // only source of light. It must still be shaded.
    s.materials[0].ior = 1;
    s.materials[0].albedo = float3_0;
    render(s,Render { width:33,height:33,spp:1 },pixels);
    assert(pixels[pixels.len/2].x > 0.1);
}

// Independently integrate the reflected energy and the probability that
// GGX samples land above the horizon. Both should match the sampler.
fn integrate() {
    var lut = Energy {};
    prepare_energy(lut);
    let m = Material { albedo:rgb(0.74),roughness:0.47,metallic:1,anisotropy:0.86 };
    var f = finish(m);
    let n = v(0,0,1);
    f.tangent = v(1,0,0);
    f.bitangent = v(0,1,0);
    let wo = normalize(v(0.63,0.51,0.46));
    let view = view_terms(f,lut,wo,wo.z);
    let w = lobes(m,f,wo.z);
    var total: f64 = 0;
    var mass: f64 = 0;
    for j in 128 {
        let z: f32 = (j+0.5)/128;
        let r = sqrt(1-z*z);
        for i in 256 {
            let a: f32 = TAU*(i+0.5)/256;
            let wi = v(r*trig::cos(a),r*trig::sin(a),z);
            let h = normalize(wi+wo);
            total += evaluate_view(f,view,z,dot(wo,h),h.z,h).x;
            mass += masked_density(w,f,view.base_gv,view.coat_gv,z,h.z,h);
        }
    }
    total *= TAU/(128*256);
    mass *= TAU/(128*256);
    var estimate: f64 = 0;
    var hits: f64 = 0;
    var seed: u32 = 28873;
    for i in 65536 {
        let p = scatter_view(m,f,view,w,n,true,m.albedo,seed);
        if p.pdf > 0 { hits++; }
        estimate += p.weight.x;
    }
    print("sampled ",estimate/65536,"  integrated ",total,"  hit rate ",hits/65536,"  mass ",mass);
    assert(abs(estimate/65536-total) < 0.008 && abs(hits/65536-mass) < 0.008);
}

fn main() {
    integrate();
    brushed();
    boundaries();
    mirrored_frame();
    cloth();
}
