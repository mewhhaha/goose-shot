import shot from "../src";
import os;
import json;

fn daylight_curve() {
    let c = daylight::Cycle { sunrise: 5, sunset: 19, elevation: 70, arc: 130 };
    let midnight,ok = daylight::evaluate(c,0);
    assert(ok && midnight.sun.direction.y > 0 && midnight.sun.irradiance == float3_0);
    let next,valid = daylight::evaluate(c,24);
    assert(valid && next == midnight);
    let prev,wrapped = daylight::evaluate(c,-24);
    assert(wrapped && prev == midnight);
    var last = midnight;
    for i in 1441 {
        let hour: f32 = i/60.0;
        let sky,ready = daylight::evaluate(c,hour);
        assert(ready && abs(length(sky.sun.direction)-1) < 0.00001);
        assert(length(sky.sun.direction-last.sun.direction) < 0.012);
        assert(length(sky.horizon-last.horizon) < 0.08 && length(sky.sun.irradiance-last.sun.irradiance) < 0.5);
        let low = daylight::radiance(sky,v(0,-0.00001,-1));
        let high = daylight::radiance(sky,v(0,0.00001,-1));
        assert(texture::valid_rgb(low) && texture::valid_rgb(high) && length(low-high) < 0.001);
        let sun = sky.sun;
        if i == 300 || i == 1140 { assert(abs(sun.direction.y) < 0.0001); }
        if i == 360 { assert(sun.direction.x > 0 && sun.direction.y < 0); }
        if i == 720 { assert(abs(sun.direction.x) < 0.0001 && abs(sun.direction.y+0.939693) < 0.0001); }
        if i == 1080 { assert(sun.direction.x < 0 && sun.direction.y < 0); }
        last = sky;
    }
    let bad,accepted = daylight::evaluate(daylight::Cycle { sunrise: 18, sunset: 17 },11);
    assert(!accepted && bad.sun.irradiance == float3_0);
}

fn aerial() {
    let h = daylight::Haze { half_distance: 10, clear_distance: 2, half_height: 3 };
    let eye = float3_0;
    assert(daylight::transmission(h,eye,v(2,0,0)) == 1);
    assert(abs(daylight::transmission(h,eye,v(12,0,0))-0.5) < 0.00001);
    assert(abs(daylight::transmission(h,v(0,3,0),v(12,3,0))-0.707107) < 0.00001);
    assert(daylight::transmission(h,eye,v(40,0,0)) < 0.1);
    assert(daylight::transmission(daylight::Haze { half_distance: 0 },eye,v(1100,0,0)) == 1);
    for a in [v(0,-4,0),v(0,12,0)] {
        let b = v(0,7,0);
        let dist = length(b-a)-2;
        var sum: f32 = 0;
        for i in 512 {
            let p = a+unit(b-a)*(2+(i+0.5)*dist/512.0);
            sum += trig::exp2(-max(p.y,0.0)/h.half_height);
        }
        let approx = trig::exp2(-sum*dist/(512*h.half_distance));
        assert(abs(daylight::transmission(h,a,b)-approx) < 0.00001);
    }
}

fn composite_disk(r: daylight::Rig) {
    var c = Camera { eye: float3_0, aim: -r.sky.sun.direction, fov: 1 };
    let cfg = Render { width: 3,height: 3 };
    let fog = daylight::Haze { clear_distance: 4 };
    var color: float3[9] = [float3_0;9];
    var depth: float3[9] = [float3_0;9];
    depth[3] = float3_1;
    assert(daylight::composite(r,c,cfg,fog,depth,color));
    assert(peak(color[4]) > 50 && color[3] == float3_0);
    c.ortho_height = 3;
    let disk = solar_disk(r.sky.sun);
    let sin = trig::sin(r.sky.sun.radius_deg*0.017453293);
    let projected_area = 3.14159265*sin*sin;
    var ortho: float3[9] = [float3_0;9];
    assert(daylight::composite(r,c,cfg,fog,depth,ortho));
    assert(ortho[3] == float3_0 && ortho[4] == disk.power*disk.pdf);
    assert(length(ortho[4]*projected_area-r.sky.sun.irradiance) < 0.00001);
    assert(!daylight::composite(r,c,cfg,fog,depth[..8],color));
}

fn main() {
    daylight_curve();
    aerial();
    var s = Scene {};
    var r = daylight::Rig {};
    let cycle = daylight::Cycle { radius: 1.25, arc: 64 };
    assert(daylight::setup(s,r,cycle,7,127) != "");
    assert(daylight::setup(s,r,daylight::Cycle { radius: 0 },7,128) != "");
    assert(s.suns.len == 0 && s.textures.len == 0);
    for hour in [6.55 as f32,12.0,17.45] {
        assert(daylight::setup(s,r,cycle,hour,128) == "");
        assert(r.sky.sun == s.suns[0] && s.suns.len == 1 && s.textures.len == 1 && s.texels.len == 8192);
        let d = -s.suns[0].direction;
        let map = environment_color(s,d);
        assert(length(daylight::radiance(r.sky,d)-map) < 0.028 && peak(map) < 5);
        for texel in s.texels { assert(texture::valid_rgb(texel)); }
        composite_disk(r);
    }
    assert(daylight::setup(s,r,cycle,8,64) != "");
    var m = Mesh {};
    sphere(m,1,1);
    instance(s,add_mesh(s,m),Transform {},Material {});
    var colors: float3[>..] = [];
    var original: float3[>..] = [];
    let invalid = daylight::Haze { half_height: 0 };
    for pass in [Pass.Beauty, Pass.Albedo, Pass.Depth, Pass.Normal, Pass.Object, Pass.UV,
                 Pass.Roughness, Pass.Metallic, Pass.Emission, Pass.Geometric, Pass.Position] {
        var cfg = Render { width: 64,height: 36,pass: pass,transparent: pass == Pass.Beauty };
        render(s,cfg,original);
        assert(daylight::render(s,r,cfg,colors,invalid) == "");
        assert(colors == original);
        if pass == Pass.Beauty {
            assert(colors[0] == float3_0);
            var alpha: f32[>..] = [];
            render_covered(s,cfg,original,alpha);
            assert(colors == original && alpha[0] == 0 && alpha[18*64+32] == 1);
            cfg.transparent = false;
            render(s,cfg,original);
            assert(daylight::render(s,r,cfg,colors,invalid) != "");
            assert(daylight::render(s,r,cfg,colors) == "");
            assert(colors != original);
            for p in colors { assert(finite3(p)); }
        }
    }
    assert(daylight::save(s,r,"build/tests/daylight") == "");
    var bytes: u8[>..] = [];
    assert(read_file("build/tests/daylight.exr",bytes) && bytes.len > 128*64*12);
    bytes.clear();
    assert(read_file("build/tests/daylight.sky.json",bytes));
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root,err = json::parse(bytes,nodes,decoded);
    assert(err.len == 0);
    var dir: f32[3] = [0;3];
    assert(asset::numbers(json::member(root,"direction"),dir));
    assert(length(v(dir[0],dir[1],dir[2])-s.suns[0].direction) < 0.00001);
    s.suns[0].direction = v(0,-1,0);
    assert(daylight::setup(s,r,cycle,8,128) != "");
    assert(daylight::save(s,r,"build/tests/daylight") != "");
    print("daylight curve, horizon, radiance, haze, visibility and export passed");
}
