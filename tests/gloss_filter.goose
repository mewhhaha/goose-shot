import shot from "../src";

fn close(got: f32, expected: f32) { assert(abs(got-expected) < 0.00001); }

fn inspect(s: const Scene&, cache: Shading&, w: const World&, height: f32) -> gloss::Surface {
    var c = s.camera;
    c.ortho_height = height;
    let cam = view(c,100,100);
    cache.mip_screen = gloss::camera(cam);
    let z = v(0,0,1);
    let pt = SamplePoint { float3_0,z,float2 { 0.25,0.25 },z,true,float2 { 0.125,0.125 } };
    gloss::surface(s,s.materials[0],w,cache,0,pt,z)
}

fn channels() {
    var s = Scene {};
    var quad = Mesh {};
    panel(quad);
    for uv in quad.uvs { quad.uvs1.push(uv*0.5); }
    let base,e = texture_linear(s,2,2,[v(0,0,0.2),v(0,1,0.4),v(0,0,0.6),v(0,1,0.8)]);
    let coat,t = texture_linear(s,2,2,[v(0,0.25,1),v(1,0.25,1),v(1,0.25,1),v(0,0.25,1)]);
    let normal,a = texture_linear(s,2,2,[v(0.5,0.5,1);4]);
    assert(e == "" && t == "" && a == "");
    let m = Material { roughness:0.6,metallic:0.75,clearcoat:0.7,coat_roughness:0.5,
        normal_texture:normal,metallic_roughness_texture:base,clearcoat_texture:coat,coat_roughness_texture:coat,
        uv_sets:UVSets { clearcoat:1,coat_roughness:1 } };
    let id = add_mesh(s,quad);
    instance(s,id,Transform {},m);
    instance(s,id,at(v(2,0,0)),m);
    s.camera = Camera { eye:v(0,0,2),aim:float3_0 };
    var w = World {};
    bake(w,s);
    var cache = Shading {};
    let stats = gloss::prepare(cache,s);
    assert(stats.images == 3 && stats.levels == 3 && !stats.reused && stats.skipped == 0);
    let far = inspect(s,cache,w,200);
    let sample = far.pigment;
    close(sample.roughness,0.6*sqrt(0.5 as f32));
    close(sample.metallic,0.375);
    close(sample.clearcoat,0.35);
    close(sample.coat_roughness,0.125);
    assert(far.normal == v(0,0,1));
    let near = inspect(s,cache,w,30);
    assert(near.lod == float3_0 && near.pigment.roughness == 0);
    let mid = inspect(s,cache,w,70.710678);
    close(mid.lod.x,0.5);
    close(mid.lod.y,0);
    close(mid.pigment.roughness,0.3);
    close(mid.pigment.coat_roughness,0.125);
    // Mode switches reuse the same reduced pixels. Sampling at
    // either side of the midpoint chooses the closest mip level.
    for mode in [9984,9985] {
        s.textures[base] = Texture.Image { 0,2,2,false,TextureSampler { minify:mode as i32 } };
        assert(gloss::prepare(cache,s).reused);
        close(inspect(s,cache,w,60).pigment.roughness,0);
        close(inspect(s,cache,w,80).pigment.roughness,0.6*sqrt(0.5 as f32));
    }
    s.textures[base] = Texture.Image { 0,2,2,false,TextureSampler { minify:9986 } };
    close(inspect(s,cache,w,70.710678).pigment.roughness,0.3);
    s.textures[base] = Texture.Image { 0,2,2 };
    assert(gloss::prepare(cache,s).reused);
    s.texels[0].y = 1;
    assert(!gloss::prepare(cache,s).reused);
    close(inspect(s,cache,w,200).pigment.roughness,0.6*sqrt(0.75 as f32));
    s.texels[8] = v(0.8,0.5,0.9);
    s.texels[9] = v(0.2,0.5,0.9);
    assert(!gloss::prepare(cache,s).reused);
    let spread = inspect(s,cache,w,200);
    assert(spread.pigment.roughness > 0.55 && spread.pigment.coat_roughness > 0.125);
    // UVs still span the quad, but an authored normal parallel to U
    // leaves no tangent axis on which to apply unresolved slope.
    let parallel = SamplePoint { float3_0,v(1,0,0),float2 { 0.25,0.25 },v(0,0,1),true };
    let fallback = gloss::surface(s,s.materials[0],w,cache,0,parallel,unit(v(1,0,1)));
    assert(fallback.normal == parallel.n);
    close(fallback.pigment.roughness,0.6*sqrt(0.75 as f32));
    close(fallback.pigment.coat_roughness,0.125);
    s.materials[0].normal_scale = 0;
    close(inspect(s,cache,w,200).pigment.coat_roughness,0.125);
}

fn odd() {
    var s = Scene {};
    var texels: float3[>..] = [];
    for i in 35 { texels.push(if i == 34 { float3_1 } else { float3_0 }); }
    let id,e = texture_linear(s,7,5,texels);
    assert(e == "");
    add_material(s,Material { metallic_roughness_texture:id });
    var cache = Shading {};
    let stats = gloss::prepare(cache,s);
    assert(stats.images == 1 && stats.levels == 2);
    close(cache.mip_pixels[6].y,1.0/35);
}

fn render_checks() {
    var s = Scene {};
    var quad = Mesh {};
    panel(quad);
    var mask: float3[>..] = [];
    var ridges: float3[>..] = [];
    for i in 256 {
        let w: f32 = if i%2 == 0 { 0.43 } else { 0.57 };
        mask.push(v(1,0.62,0.81));
        ridges.push(v(w,0.5,0.99));
    }
    let n,e = texture_linear(s,256,1,ridges);
    let orm,r = texture_linear(s,256,1,mask);
    assert(e == "" && r == "");
    instance(s,add_mesh(s,quad),Transform {},Material { roughness:0.4,metallic:1,normal_texture:n,metallic_roughness_texture:orm });
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:0.92 };
    point_light(s,v(0,0,1.13),rgb(1));
    var pixels: float3[>..] = [];
    var copy: float3[>..] = [];
    var cfg = Render { width:64,height:64,spp:1,pass:Pass.Roughness,filter_gloss:true };
    render(s,cfg,pixels);
    for color in pixels { assert(color.x > 0.29); }
    cfg.pass = Pass.Normal;
    render(s,cfg,pixels);
    for color in pixels { close(color.x,0.5); close(color.z,1); }
    cfg.pass = Pass.Beauty;
    render(s,cfg,pixels);
    var layers0 = layers::Frame {};
    assert(layers::render(layers0,s,cfg) == "");
    for value,i in layers0.beauty {
        assert(value == pixels[i]);
        close(layers0.normal[i].x,0);
        close(layers0.normal[i].z,1);
    }
    cfg.jobs = 2;
    render(s,cfg,copy,Window { 6,3,44,52 });
    for value,i in copy { assert(pixels[(i/44+3)*64+i%44+6] == value); }
    // Magnification preserves the exact normal and roughness inputs.
    s.camera.ortho_height = 0.11;
    cfg.jobs = 1;
    for pass in [Pass.Normal,Pass.Roughness,Pass.Beauty] {
        cfg.pass = pass;
        cfg.filter_gloss = true;
        render(s,cfg,pixels);
        cfg.filter_gloss = false;
        render(s,cfg,copy);
        for value,i in copy { assert(distance(value,pixels[i]) < 0.00001); }
    }
    s.camera.ortho_height = 0;
    s.camera.fov = 24;
    cfg.pass = Pass.Roughness;
    cfg.filter_gloss = true;
    render(s,cfg,pixels);
    assert(pixels[2080].x > 0.29);
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var cache = frame_cache::State { world,tree,grid,shaders };
    render_sample(cache,s,cfg,copy,Window {},true,false);
    assert(copy[2080] == pixels[2080] && !shaders.mip_report.reused);
    s.camera.eye.x += 0.001;
    assert(render_sample(cache,s,cfg,copy,Window {},true,false) == frame_cache::Change.CameraOnly);
    assert(shaders.mip_report.reused);
    for i in 256 { s.texels[i] = v(0.5,0.5,1); }
    assert(render_sample(cache,s,cfg,copy,Window {},true,false) == frame_cache::Change.Unchanged);
    assert(!shaders.mip_report.reused);
    close(copy[2080].x,0.4*0.62);
    // Keep an X gradient but collapse V. A degenerate tangent basis
    // must not broaden roughness when the surface rejects the map.
    for i in 256 { s.texels[i] = ridges[i]; }
    for &uv in s.uvs { uv.y = 0; }
    render(s,cfg,pixels);
    close(pixels[2080].x,0.4*0.62);
    s.materials[0].normal_scale = 0;
    render(s,cfg,pixels);
    for p in pixels { close(p.x,0.4*0.62); }
}

fn frost() {
    // Use two interfaces so only the primary one sees a camera
    // footprint. A uniform GGX width should reproduce the same rays.
    var s = Scene {};
    var quad = Mesh {};
    panel(quad);
    var mask: float3[>..] = [];
    for i in 128 { mask.push(v(1,i%2,0)); }
    let id,e = texture_linear(s,128,1,mask);
    assert(e == "");
    let face = add_mesh(s,quad);
    let glass = Material { albedo:float3_1,roughness:0.8,ior:1.33,transmission:1,
        metallic_roughness_texture:id,rough_transmission:true };
    instance(s,face,Transform {},glass);
    instance(s,face,Transform { translation:v(0,0,-0.05),rotation:spin(v(0,1,0),PI) },
        Material { albedo:float3_1,roughness:0,ior:1.33,transmission:1 });
    let checker = pattern_texture(s,Pattern { kind:PatternKind.Checker,
        a:float3_0,b:float3_1,scale:v(36,36,1) });
    instance(s,face,Transform { translation:v(0,0,-0.8),scale:rgb(3) },
        Material { albedo:float3_0,emission:float3_1,ior:1,emission_texture:checker });
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:0.875 };
    assert(validate(s) == "");
    var cfg = Render { width:32,height:32,spp:8,bounces:3,filter_gloss:true };
    var filtered: float3[>..] = [];
    var reference: float3[>..] = [];
    render(s,cfg,filtered);
    s.materials[0].metallic_roughness_texture = -1;
    s.materials[0].roughness = 0.8*sqrt(0.5 as f32);
    cfg.filter_gloss = false;
    render(s,cfg,reference);
    for value,i in reference { assert(value == filtered[i]); }
    s.materials[0].rough_transmission = false;
    render(s,cfg,reference);
    var changed = 0;
    for value,i in reference { if value != filtered[i] { changed++; } }
    assert(changed > 800);
}

fn main() {
    channels();
    odd();
    frost();
    render_checks();
    print("verified independent mips, normals, odd edges, transitions, cache refresh, crops and magnification");
}
