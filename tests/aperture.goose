import shot from "../src";
import binary;

fn check_limits() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material {});
    assert(validate(s) == "");
    for n in [-1,1,2,65] {
        s.camera.blades = n as i32;
        assert(validate(s) != "");
    }
    let nan = binary::f32_of_bits(0x7fc00000);
    s.camera.blades = 64;
    s.camera.blade_angle_deg = nan;
    assert(validate(s) != "");
    s.camera.blade_angle_deg = -405.0;
    for k in [nan,0.99,4.01] {
        s.camera.anamorphic_squeeze = k;
        assert(validate(s) != "");
    }
    s.camera.anamorphic_squeeze = 4;
    assert(validate(s) == "");
}

fn check_pupil() {
    var c = Camera {};
    for i in 64 {
        let p = lens_sample(i,64,191);
        assert(pupil_sample(c,p) == p);
    }
    c.anamorphic_squeeze = 2;
    assert(pupil_sample(c,float2 { 0.6,0.8 }) == float2 { 0.3,0.8 });
    c.blades = 4;
    c.blade_angle_deg = 450;
    let x = pupil_sample(c,float2 { 1,0 });
    let y = pupil_sample(c,float2 { 0,1 });
    assert(distance(x,float2 { 0,1 }) < 1e-6);
    assert(distance(y,float2 { -0.5,0 }) < 1e-6);
    assert(pupil_sample(c,float2_0) == float2_0);
}

// A regular n-gon of circumradius 1 has mean squared radius
// (2 + cos(2*pi/n))/6. Check a stratified disk over both dimensions.
fn check_area() {
    for n in [3,4,7,64] {
        let c = Camera { blades: n as i32, blade_angle_deg: -17, anamorphic_squeeze: 2 };
        var mean = float2_0;
        var second = 0.0;
        let count = n*48;
        for i in count {
            let b: f32 = i;
            for j in 8 {
                let a: f32 = j;
                var p = pupil_sample(c,disk((a+0.5)/8.0,(b+0.5)/count));
                p.x *= 2.0;
                mean += p;
                second += length_sq(p);
            }
        }
        let expected = (2.0 + trig::cos(6.283185307179586/n))/6.0;
        assert(length(mean) / (count*8) < 1e-5);
        assert(abs(second/(count*8)-expected) < 0.00006);
    }
}

fn check_focus() {
    var c = photograph(v(-2,3,6),float3_0,4,0.24,0.5,1.4);
    c.blades = 7;
    c.blade_angle_deg = 15;
    c.anamorphic_squeeze = 2;
    let pin = view(c,201,101);
    let focus = pin.eye + camera_ray(pin,73,29)*c.focus;
    for i in 17 {
        let lens = lens_sample(i,17,93);
        let moved = view(c,201,101,float2 { 0.5,0.5 },lens);
        let offset = pupil_sample(c,lens)*c.aperture;
        assert(distance(moved.eye,pin.eye+pin.right*offset.x+pin.up*offset.y) < 1e-6);
        assert(distance(moved.eye+camera_ray(moved,73,29)*c.focus,focus) < 1e-5);
        assert(distance(project(moved,focus),v(73,29,4)) < 0.0001);
    }
}

fn check_lens_order() {
    var s = Scene {};
    var model = Mesh {};
    torus(model,0.78,0.15,64,16);
    instance(s,add_mesh(s,model),Transform {}, Material {
        albedo: v(0.52,0.24,0.10), emission: v(0.013,0.024,0.038)
    });
    s.environment = v(0.02,0.04,0.08);
    s.camera = Camera { eye: v(0.5,2.1,3.8), aim: float3_0, focus: 4, aperture: 0.1, blades: 5 };
    area_light(s,v(0,3,2),float3_0,v(0,1,0),1.2,0.9,v(21,17,13));
    var reference: float3[>..] = [];
    var actual: float3[>..] = [];
    let area = Window { 9,13,71,55 };
    for samples in [2,3,4] {
        var cfg = Render { width: 97, height: 83, spp: samples, bounces: 2, seed: 479 };
        for pass in [Pass.Beauty, Pass.Position] {
            cfg.pass = pass;
            cfg.jobs = 1;
            render(s,cfg,reference);
            cfg.jobs = samples;
            render(s,cfg,actual);
            assert(bytes_of(reference[..]) == bytes_of(actual[..]));
            render(s,cfg,actual,area);
            for y in area.height {
                let i = (area.y+y)*cfg.width+area.x;
                assert(bytes_of(reference[i..i+area.width]) == bytes_of(actual[area.width*y..area.width*(y+1)]));
            }
        }
    }
    // The point shader adds emitted and reflected light separately.
    // Preserve the accumulation order across samples on the same pixel.
    s.lights.clear();
    point_light(s,v(0,3,2),v(10,9,7));
    var cfg = Render { width: 97, height: 83, spp: 4 };
    render(s,cfg,reference);
    cfg.jobs = 4;
    render(s,cfg,actual);
    assert(bytes_of(reference[..]) == bytes_of(actual[..]));
}

fn main() {
    check_lens_order();
    check_limits();
    check_pupil();
    check_area();
    check_focus();
    print("aperture tests passed");
}
