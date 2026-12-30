import shot from "../src";

fn rays() {
    var lut = Energy {};
    prepare_energy(lut);
    let n = v(0,0,1);
    let tint = v(0.9,0.44,0.78);
    let m = Material { albedo:tint,roughness:0.14,ior:1.5,transmission:1,rough_transmission:true };
    let f = finish(m);
    let view = view_terms(f,lut,n,1);
    let front = rough_interface(m,f,view,n,true,tint,float2_0);
    let back = rough_interface(m,f,view,n,false,tint,float2_0);
    assert(distance(front.wi,-n) < 0.000001 && distance(back.wi,-n) < 0.000001);
    assert(distance(front.weight*back.weight,tint) < 0.000001);
    let oblique = normalize(v(0.97,0,0.27));
    let inside = view_terms(f,lut,oblique,oblique.z);
    let tir = rough_interface(m,f,inside,n,false,tint,float2_0);
    assert(tir.wi.z > 0 && tir.weight.x > 0.5 && tir.weight.x == tir.weight.y);
    var seed: u32 = 92859;
    var passed = 0;
    var reflected = 0;
    for z in [0.00001 as f32,0.01,0.49,0.71,0.76,0.9,1] {
        let w = normalize(v(sqrt(1-z*z),0,z));
        let v0 = view_terms(f,lut,w,w.z);
        for entering in [true,false] {
            for i in 4096 {
                let t = rough_interface(m,f,v0,n,entering,tint,unit_disk(seed));
                assert(finite3(t.wi) && finite3(t.weight) && nonnegative(t.weight));
                if t.weight == float3_0 { continue; }
                assert(abs(length_sq(t.wi)-1) < 0.00001);
                if t.wi.z < 0 { passed++; } else { assert(!entering); reflected++; }
            }
        }
    }
    print("sampled ",passed," refracted and ",reflected," internally reflected paths");
    assert(passed > 25000 && reflected > 7500);
}

// Independent normal-incidence quadrature over the projected GGX
// distribution. Snell critical angle gives the unshadowed TIR fraction
// before clipping reflected directions below the surface.
fn internal_fraction() {
    var lut = Energy {};
    prepare_energy(lut);
    let n = v(0,0,1);
    let m = Material { roughness:0.73,ior:1.6,transmission:1,rough_transmission:true };
    let f = finish(m);
    let view = view_terms(f,lut,n,1);
    let critical = 1/(1+f.a2*(m.ior*m.ior-1));
    let horizon = 1/(1+f.a2);
    var reflected = 0;
    var passed = 0;
    let count = 16384;
    for i in count {
        let q = disk((i+0.5)/count,(i%127)/127.0);
        let path = rough_interface(m,f,view,n,false,float3_1,q);
        if path.wi.z > 0 { reflected++; }
        if path.wi.z < 0 { passed++; }
    }
    assert(abs((passed as f32)/count-critical) < 0.0002);
    assert(abs((reflected as f32)/count-(horizon-critical)) < 0.0002);
}

// White-furnace test. A closed lossless interface can return at most
// the incident energy. Masking removes a small fraction at this width.
// Remove the radiance scale on entry before combining both lobes.
fn grazing_energy() {
    var lut = Energy {};
    prepare_energy(lut);
    let n = v(0,0,1);
    var seed: u32 = 14307;
    for eta in [1.01 as f32,1.33,1.48,1.5] {
        let m = Material { roughness:0.09,ior:eta,transmission:1,rough_transmission:true };
        let f = finish(m);
        for nv in [0.05 as f32,0.1,0.25] {
            let w = normalize(v(sqrt(1-nv*nv),0,nv));
            let view = view_terms(f,lut,w,nv);
            let weights = sampled_lobes(f,nv,0,1);
            var white: f64 = 0;
            let count = 8192;
            for i in count {
                let path = scatter_view(m,f,view,weights,n,true,float3_1,seed);
                white += path.weight.x * (if path.wi.z > 0 { 1.0 } else { eta*eta });
            }
            assert(white/count > 0.95 && white/count < 1.015);
        }
    }
}

fn slab(s: Scene&) {
    var mask: float3[>..] = [];
    for i in 120 {
        let value: f32 = if i < 40 { 0 } else if i < 80 { 0.24 } else { 0.62 };
        mask.push(v(1,value,0));
    }
    let finish_map,e = texture_linear(s,120,1,mask);
    assert(e == "");
    var pane = Mesh {};
    box(pane,v(3,1,0.044));
    for p,i in pane.positions {
        pane.uvs[i] = float2 { p.x/3+0.5,0.5-p.y };
    }
    let glass = Material { albedo:float3_1,roughness:1,ior:1.5,transmission:1,
        metallic_roughness_texture:finish_map,rough_transmission:true };
    instance(s,add_mesh(s,pane),Transform {},glass);
    var chart = Mesh {};
    rectangle(chart,float3_0,v(6,0,0),v(0,4,0));
    let checks = pattern_texture(s,Pattern { kind:PatternKind.Checker,
        a:float3_0,b:float3_1,scale:v(30,20,1),offset:v(0.5,0.5,0) });
    let screen = Material { albedo:float3_0,emission:float3_1,ior:1,emission_texture:checks };
    instance(s,add_mesh(s,chart),at(v(0,0,-0.88)),screen);
    s.environment = float3_0;
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:1 };
    assert(validate(s) == "");
}

fn contrast(pixels: const float3[:], first: i64, last: i64) -> f32 {
    var light: f32 = 0;
    var dark: f32 = 0;
    for y in 4..36 {
        for x in first..last {
            let c = pixels[120*y+x];
            assert(nonnegative(c));
            if (x/4+y/4)%2 == 0 { dark += c.x; } else { light += c.x; }
        }
    }
    assert(light+dark > 10);
    abs(light-dark)/(light+dark)
}

fn grid() {
    var s = Scene {};
    slab(s);
    var values: float3[>..] = [];
    var cfg = Render { width:120,height:40,spp:48,bounces:3 };
    render(s,cfg,values);
    let clear = contrast(values,4,36);
    let soft = contrast(values,44,76);
    let heavy = contrast(values,84,116);
    let a = contrast(values,34,39);
    let b = contrast(values,41,46);
    let c = contrast(values,74,79);
    let d = contrast(values,81,86);
    print("contrast ",clear," ",soft," ",heavy," mask ",a," ",b," ",c," ",d);
    assert(clear > 0.97 && clear > soft+0.15 && soft > heavy+0.08 && heavy < 0.11);
    assert(a > b+0.15 && c > d+0.06);
    let pane = s.materials[0];
    s.materials[0].rough_transmission = false;
    var ideal: float3[>..] = [];
    cfg.jobs = 2;
    render(s,cfg,ideal);
    for value,i in values {
        if i%120 >= 1 && i%120 <= 38 { assert(value == ideal[i]); }
    }
    assert(contrast(ideal,84,116) > 0.97);
    // A material with no transmission or no roughness uses the same
    // sampling sequence whether or not the option is enabled.
    for opaque in [false,true] {
        s.materials[0] = pane;
        if opaque { s.materials[0].transmission = 0; }
        else { s.materials[0].roughness = 0; }
        cfg.spp = 3;
        cfg.jobs = 1;
        s.environment = rgb(0.22);
        render(s,cfg,values);
        s.materials[0].rough_transmission = false;
        render(s,cfg,ideal);
        for value,i in values { assert(value == ideal[i]); }
    }
    s.materials[0] = pane;
    s.materials[0].subsurface_radius = v(0.1,0.2,0.3);
    assert(save_scene(s,"build/frost.glb") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/frost.glb") == "");
    let out = copy.materials[0];
    assert(out.rough_transmission && out.transmission == 1 && out.roughness == 1);
    assert(out.subsurface_radius == s.materials[0].subsurface_radius);
    let sampled = sample_material(copy,out,float2 { 0.86,0.5 },float3_0);
    assert(abs(sampled.roughness-0.62) < 0.003);
}

fn main() {
    rays();
    internal_fraction();
    grazing_energy();
    grid();
}
