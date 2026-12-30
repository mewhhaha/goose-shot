import shot from "../src";
import flare from "../studies";
import binary;
import os;

fn slab() {
    var field = volume::Field {};
    let g = volume::Grid { v(-1,-1,0),v(1,1,1),2,2,65 };
    let p = v(0,0,2);
    let d = v(0,0,-9);
    var c = volume::Settings { medium:volume::Medium { 2,v(0.65,0.27,0.14),v(0.1,2.4,0.3) },step:0.03 };
    c.light.ambient = v(0.85,0.83,0.76);
    assert(volume::uniform(field,g,c,0.5).status == volume::Status.Ok);
    for trans,i in [0.60653066,0.36787944] {
        let q = volume::trace(field,p,d,0,1.5+0.5*i);
        assert(q.status == volume::Status.Ok && abs(q.transmittance-trans) < 0.000002);
        let source = c.medium.emission*0.5+c.medium.albedo*c.light.ambient;
        assert(distance(q.color,source*((1-trans) as f32)) < 0.000002);
        print("slab L ",0.5+0.5*i,"  T ",q.transmittance,"  expected ",trans);
    }
    let inside = volume::trace(field,v(0,0,0.5),d);
    assert(abs(inside.transmittance-0.60653066) < 0.000002);
    assert(volume::trace(field,v(1,0,2),d).steps == 34);
    assert(volume::trace(field,v(1.001,0,2),d).steps == 0);
    assert(volume::trace(field,p,d,0,1).steps == 0);
    assert(volume::trace(field,p,float3_0).status == volume::Status.BadRay);
    assert(volume::trace(field,p,d,2,1).status == volume::Status.BadRay);

    // At this distance f32 rounds both faces to the same ray parameter.
    // A triangular emission profile also checks sub-step sample positions.
    let far = v(0,0,67108864);
    let slab0 = volume::trace(field,far,d);
    assert(slab0.steps == 34 && abs(slab0.transmittance-0.36787944) < 0.000002);
    let raised = volume::Grid { v(-1,-1,524288),v(1,1,524289),2,2,3 };
    var profile = [volume::Voxel { 1 };12];
    for i in 4 { profile[i+4].emission = float3_1; }
    let glowing = volume::Settings { medium:volume::Medium { extinction:0 },step:1.0/128 };
    assert(volume::load(field,raised,glowing,profile).status == volume::Status.Ok);
    for sign in [1.0 as f32,-1.0] {
        let out0 = volume::trace(field,far*sign,d*sign);
        assert(out0.status == volume::Status.Ok && out0.steps == 128 && out0.color == rgb(0.5));
    }

    // In a uniform isotropic slab lit from behind, the shadow and view
    // distances always sum to one. The exact result is exp(-1).
    c.medium = volume::Medium {};
    c.light = volume::Lighting { float3_0,v(0,0,5),rgb(12.5663706144) };
    c.step = 0.008;
    let r = volume::uniform(field,g,c);
    assert(r.status == volume::Status.Ok && r.shadows > 0 && r.bytes == r.nodes*20);
    assert(field.direct[0] == 1 && abs(field.direct[256]-0.36787944) < 0.000002);
    let lit = volume::trace(field,p,d);
    assert(distance(lit.color,rgb(0.36787944)) < 0.00004);
    assert(abs(volume::phase(0,1)*12.5663706144-1) < 0.000001);
    c.medium.phase = 0.5;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    let forward = volume::trace(field,p,d);
    let backward = volume::trace(field,v(0,0,-1),-d);
    assert(abs(forward.color.x/lit.color.x-6) < 0.0001 && backward.color.x < lit.color.x);

    // Pure emission survives unit transmittance. Long runs of optically
    // thin segments must accumulate even below one f32 ulp per segment.
    c.medium = volume::Medium { extinction:0,emission:v(4,1,0) };
    c.step = 0.00025;
    c.limits.steps = 4096;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    let glow = volume::trace(field,p,d);
    assert(glow.transmittance == 1 && distance(glow.color,v(4,1,0)) < 0.0003);
    c.medium.extinction = 0.0001;
    c.light = volume::Lighting {};
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    assert(abs(volume::trace(field,p,d).transmittance-0.999900005) < 0.0000001);
    c.step = 1;
    c.medium.extinction = 100;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    let dense = volume::trace(field,p,d);
    assert(dense.transmittance < 1e-30 && distance(dense.color,v(0.04,0.01,0)) < 1e-7);
}

fn wall() {
    var scene = Scene {};
    scene.camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:2 };
    scene.environment = v(0.1,0.35,0.25);
    var panel0 = Mesh {};
    rectangle(panel0,v(-0.5,0,1.5),v(1,0,0),v(0,2,0));
    instance(scene,add_mesh(scene,panel0),Transform {},Material { emission:v(0.5,0.05,0.19) });
    var cfg = Render { width:20,height:20,spp:1 };
    var beauty: float3[>..] = [];
    var original: float3[>..] = [];
    var depth: float3[>..] = [];
    render(scene,cfg,beauty);
    original.append(beauty);
    cfg.pass = Pass.Depth;
    render(scene,cfg,depth);
    let g = volume::Grid { v(-1,-1,0),v(1,1,1),2,2,2 };
    let c = volume::Settings { medium:volume::Medium { emission:v(2,0,0) } };
    var f = volume::Field {};
    var image0 = volume::Layer {};
    assert(volume::uniform(f,g,c,0).status == volume::Status.Ok);
    let empty = volume::render(image0,f,scene.camera,20,20,depth);
    assert(empty.status == volume::Status.Ok && empty.samples == 0);
    assert(volume::composite(beauty,image0) == volume::Status.Ok && beauty == original);

    assert(volume::uniform(f,g,c).status == volume::Status.Ok);
    let r = volume::render(image0,f,scene.camera,20,20,depth);
    assert(r.status == volume::Status.Ok && r.samples == 20*10*50);
    assert(volume::composite(beauty,image0) == volume::Status.Ok);
    for p,i in beauty {
        if i%20 < 10 {
            assert(abs(depth[i].x-1.5) < 1e-6 && image0.pixels[i].w == 1 && p == original[i]);
        } else {
            assert(depth[i].x == 0 && abs(image0.pixels[i].w-0.36787944) < 0.000001);
            assert(distance(p,v(2,0,0)*0.63212056+original[i]*0.36787944) < 0.000003);
        }
    }

    // Off-axis perspective pixels use axial depth. With a wide box
    // around the camera the ray distance to 1 m depth is sqrt(13)/3.
    let box0 = volume::Grid { rgb(-3),rgb(3),2,2,2 };
    assert(volume::uniform(f,box0,c).status == volume::Status.Ok);
    let cam = view(Camera { eye:float3_0,aim:v(0,0,-1),fov:90,near:0.1,far:1.1 },3,3);
    let oblique = volume::pixel(f,cam,2,1);
    assert(abs(oblique.transmittance-0.30063739) < 0.00001);
    let clipped = volume::pixel(f,cam,2,1,0.6);
    assert(abs(clipped.transmittance*clipped.transmittance-oblique.transmittance) < 0.000002);
    assert(volume::pixel(f,cam,2,1,0.01).steps == 0);
    assert(volume::pixel(f,cam,3,1).status == volume::Status.BadFrame);
}

fn sources() {
    let c = volume::Settings {};
    let g = volume::Grid { float3_0,float3_1,2,2,2 };
    var field = volume::Field {};
    var nodes = [volume::Voxel { 0 };8];
    nodes[5] = volume::Voxel { 2,v(4,1,0.25) };
    let loaded = volume::load(field,g,c,nodes);
    assert(loaded.status == volume::Status.Ok && loaded.active == 1);
    assert(volume::density(field,v(1,0,1)) == 2 && volume::density(field,rgb(0.5)) == 0.25);
    assert(volume::density(field,v(1.1,0,1)) == 0);
    assert(field.values[5] == (float4 { 8,2,0.5,2 }));
    let z = volume::Grid { rgb(-1),rgb(1),5,5,5 };
    let kernel = volume::Source { float3_0,float3_1,2,v(0.25,4,0.5) };
    let splat = volume::splat(field,z,c,[kernel,kernel]);
    assert(splat.status == volume::Status.Ok && splat.deposits == 250);
    assert(volume::density(field,float3_0) == 4 && volume::density(field,v(0,0,0.5)) == 2.25);
    assert(field.values[62] == (float4 { 1,16,2,4 }));
    let particle = sim::Particle { 1,float3_0,float3_0,0.5,1,0.5 };
    let style = volume::ParticleStyle { density:2,expansion:3,hot:v(4,1,0),cool:v(2,0,0) };
    assert(volume::particles(field,z,c,[particle],style).status == volume::Status.Ok);
    assert(field.values[62] == (float4 { 3,0.5,0,1 }));
    assert(volume::density(field,v(0.5,0,0)) == 0.5625);
    let far = volume::Source { v(-3,0,0),float3_1,2 };
    let miss = volume::splat(field,z,c,[far]);
    assert(miss.status == volume::Status.Ok && miss.active == 0 && miss.deposits == 0);
    let bad = volume::Source { float3_0,float3_0,2 };
    assert(volume::splat(field,z,c,[bad]).status == volume::Status.BadSource && !field.ready);
    assert(volume::load(field,g,c,nodes[..7]).status == volume::Status.BadSource);
    nodes[3].density = binary::f32_of_bits(0x7FC00000);
    assert(volume::load(field,g,c,nodes).status == volume::Status.BadSource);
    assert(volume::uniform(field,g,c,-0.5).status == volume::Status.BadSource);
}

fn limits() {
    var field = volume::Field {};
    var image0 = volume::Layer {};
    var c = volume::Settings { step:0.25,shadow_step:0.25 };
    let g = volume::Grid { float3_0,float3_1,2,2,2 };
    let camera = Camera { eye:v(0.5,0.5,2),aim:v(0.5,0.5,0),ortho_height:1 };
    let kernel = volume::Source { rgb(0.5),float3_1,1 };
    assert(volume::estimate(g,c).bytes == 128);
    c.limits.bytes = 127;
    assert(volume::uniform(field,g,c).status == volume::Status.MemoryLimit && !field.ready);
    assert(field.values.len == 0 && volume::render(image0,field,camera,2,2).status == volume::Status.BadFrame);
    c.limits.bytes = 191;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    assert(volume::render(image0,field,camera,2,2).status == volume::Status.MemoryLimit);
    assert(image0.width == 0 && image0.pixels.len == 0);
    c.limits.bytes = 192;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    assert(volume::render(image0,field,camera,2,2).status == volume::Status.Ok);
    assert(volume::render(image0,field,camera,2,2,[float3_0]).status == volume::Status.BadFrame);
    assert(volume::render(image0,field,camera,1,1,[rgb(-1)]).status == volume::Status.BadRay);
    var bad = camera;
    bad.ortho_height = -1;
    assert(volume::render(image0,field,bad,2,2).status == volume::Status.BadFrame);
    c.limits.sources = 1;
    assert(volume::splat(field,g,c,[kernel,kernel]).status == volume::Status.SourceLimit);
    c.limits.samples = 7;
    assert(volume::splat(field,g,c,[kernel]).status == volume::Status.SampleLimit);
    c.limits.samples = 15;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    let partial = volume::render(image0,field,camera,2,2);
    assert(partial.status == volume::Status.SampleLimit && partial.samples == 12);
    assert(image0.width == 0 && image0.pixels.len == 0);
    assert(volume::screen_budget(field,2,2) == volume::Status.SampleLimit);
    c.limits.samples = 16;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    assert(volume::render(image0,field,camera,2,2).samples == 16);
    c.limits.steps = 3;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok);
    assert(volume::render(image0,field,camera,2,2).status == volume::Status.StepLimit);
    assert(volume::screen_budget(field,1,1) == volume::Status.StepLimit);
    c.light.irradiance = float3_1;
    c.limits.shadow_steps = 3;
    assert(volume::uniform(field,g,c).status == volume::Status.StepLimit && !field.ready);
    c.limits.shadow_steps = 4;
    c.limits.samples = 15;
    assert(volume::uniform(field,g,c).status == volume::Status.SampleLimit);
    c.limits.samples = 16;
    assert(volume::uniform(field,g,c).status == volume::Status.Ok && field.report.shadows == 16);
    var large = g;
    large.nx = 1000000000;
    large.nz = large.nx;
    large.ny = large.nx;
    assert(volume::estimate(large,c).status == volume::Status.GridLimit);
    large = g;
    large.hi = float3_0;
    assert(volume::estimate(large,c).status == volume::Status.BadGrid);
    c.step = 0;
    assert(volume::estimate(g,c).status == volume::Status.BadSettings);
    assert(volume::reason(volume::Status.StepLimit) == "volume ray step limit exceeded");
    assert(volume::reason(volume::Status.SampleLimit) == "volume sample budget exceeded");

    // A corner-to-corner ray must fit the screen estimate even when
    // direction normalization rounds its length down slightly.
    let corner = v(0.32999998,0.9,0.252);
    let diagonal = volume::Grid { float3_0,corner,2,2,2 };
    let exact = volume::Settings { step:length(corner)/5,limits:volume::Limits { steps:5,samples:5 } };
    assert(volume::uniform(field,diagonal,exact).status == volume::Status.Ok);
    assert(volume::screen_budget(field,1,1) == volume::Status.Ok);
    assert(volume::trace(field,float3_0,corner).steps == 5);
}

fn export_frame() {
    var layer = volume::Layer { width:2,height:1 };
    layer.pixels.push(float4 { 6,4,0.5,1 });
    layer.pixels.push(float4 { 1,0.4,0.25,0.75 });
    var clip = volume::Clip {};
    assert(volume::begin(clip,2,1,2,20,87) == volume::Status.MemoryLimit);
    assert(volume::begin(clip,2,1,2,0) == volume::Status.BadFrame);
    assert(volume::begin(clip,2,1,2,20,88) == volume::Status.Ok);
    assert(volume::record(clip,layer) == volume::Status.Ok);
    assert(volume::save("build/test-volume.gsvol",clip) == "incomplete volume clip");
    assert(volume::save("build/test-volume.exr",layer,64) == "volume EXR exceeds byte limit");
    assert(volume::save("build/test-volume.exr",layer) == "");
    var bytes: u8[>..] = [];
    assert(read_file("build/test-volume.exr",bytes));
    assert(binary::u32le(bytes,0) == 20000630);
    let scan = bytes.len-32;
    // Planar A, B, G, R. The first pixel has no opacity but still emits.
    for expected,i in [0.0,0.25,0.5,0.25,4.0,0.4,6.0,1.0] {
        assert(binary::f32_of_bits(binary::u32le(bytes,scan+4*i)) == expected as f32);
    }
    layer.pixels[1].w = 1.01;
    assert(volume::record(clip,layer) == volume::Status.BadFrame && clip.frames == 1);
    var colors = [float3_1,float3_1];
    assert(volume::composite(colors,layer) == volume::Status.BadFrame && colors[0] == float3_1);
    layer.pixels[1].w = 0.125;
    assert(volume::record(clip,layer) == volume::Status.Ok);
    assert(volume::record(clip,layer) == volume::Status.BadFrame);
    assert(volume::save("build/test-volume.gsvol",clip) == "");
    bytes.clear();
    assert(read_file("build/test-volume.gsvol",bytes));
    assert(bytes.len == 88 && bytes[..4] == "GSVL");
    for n,i in [1,2,1,2,20] { assert(binary::u32le(bytes,4+4*i) == n); }
    assert(binary::f32_of_bits(binary::u32le(bytes,24)) == 6);
    assert(binary::f32_of_bits(binary::u32le(bytes,52)) == 0.75);
    assert(binary::f32_of_bits(binary::u32le(bytes,84)) == 0.125);
}

fn replay(effect: flare::Kind) {
    var field = volume::Field {};
    var image0 = volume::Layer {};
    var seek = volume::Field {};
    var reference = volume::Layer {};
    let camera = flare::game_camera();
    let direct = flare::sample(seek,effect,0.65);
    assert(direct.status == volume::Status.Ok && direct.peak_density > 0);
    let r = volume::render(reference,seek,camera,48,48);
    assert(r.status == volume::Status.Ok && r.samples > 0);
    for frame in 14 {
        let prep = flare::sample(field,effect,frame*1.0/20);
        assert(prep.status == volume::Status.Ok);
        let report = volume::render(image0,field,camera,48,48);
        assert(report.status == volume::Status.Ok);
        if frame == 0 { assert(report.active == 0 && report.samples == 0); }
    }
    assert(seek.values == field.values && seek.direct == field.direct);
    assert(seek.report.samples == field.report.samples && reference.pixels == image0.pixels);
    var peak0: f32 = 0;
    var minimum: f32 = 1;
    for p in image0.pixels {
        assert(texture::valid_rgb(v(p.x,p.y,p.z)) && p.w >= 0 && p.w <= 1);
        peak0 = max(peak0,p.x);
        minimum = min(minimum,p.w);
    }
    assert(peak0 > 0.05 && minimum < 0.8);
    if effect == flare::Kind.Flame { assert(peak0 > 1); }
    assert(flare::sample(field,effect,0.65,815).status == volume::Status.Ok);
    assert(volume::render(image0,field,camera,48,48).status == volume::Status.Ok);
    assert(reference.pixels != image0.pixels);
    assert(flare::sample(field,effect,2).active == 0);
    assert(flare::sample(field,effect,0.65).status == volume::Status.Ok);
    assert(volume::render(image0,field,camera,48,48).status == volume::Status.Ok);
    assert(reference.pixels == image0.pixels);
    print("seek exact  rays + field samples ",r.samples,"  peak red ",peak0,"  T ",minimum);
}

fn main() {
    slab();
    wall();
    sources();
    limits();
    export_frame();
    replay(flare::Kind.Smoke);
    replay(flare::Kind.Flame);
    replay(flare::Kind.Dust);
}
