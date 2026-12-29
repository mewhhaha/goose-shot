// Puff. A little wind and a very bad hair day.
import shot from "../src";

var down = groom::State {};
var crown = groom::State {};
let size: f32 = 0.705;
let center = float3 { 0,0.895,0 };
let amber = Material { albedo: float3 { 0.91,0.27,0.029 }, roughness: 0.52, emission: float3 { 0.039,0.009,0.001 } };
let apricot = Material { albedo: float3 { 0.97,0.43,0.059 }, roughness: 0.69, emission: float3 { 0.064,0.026,0.004 } };
let cream = Material { albedo: float3 { 0.99,0.82,0.48 }, roughness: 0.65 };
let cocoa = Material { albedo: float3 { 0.023,0.007,0.009 }, roughness: 0.21, clearcoat: 0.42 };
let shine = Material { albedo: float3_1, emission: float3 { 1.65,1.56,1.46 } };

fn initialize(body: const Mesh&) {
    // Smoothly fade out the down over the eyes and beak.
    var density: f32[>..] = [];
    for p in body.positions {
        let q = p.y-0.045;
        let r = 3.5*p.x*p.x + 9.5*q*q;
        density.push(if p.z < 0.0 { 1.0 } else { ease(ramp(r,0.97,1.43),Ease.Smooth) });
    }
    let coat = groom::Brush {
        count: 1152, seed: 853, segments: 3, length: 0.083, variation: 0.27,
        comb: v(0,-1.8,-0.6), splay: 0.29, curl: 0.125, turns: 0.45
    };
    if !groom::scatter(down,body,coat,density) { fail("invalid coat"); }
    for i in 3 {
        let lean: f32 = i-1;
        var points: float3[>..] = [];
        for j in 10 {
            let t: f32 = j/9.0;
            let x = lean*(0.092+0.118*t*t) + 0.107*t*t;
            let y = 0.683 + (0.445-0.085*abs(lean))*t - 0.091*t*t*t;
            let z = -0.035 - 0.155*t*t;
            points.push(v(x,y,z));
        }
        if !groom::guide(crown,points,(i+81) as u64,v(0,1,0)) { fail("invalid crest"); }
    }
}

fn plumage(s: Scene&, f: Frame, wind: f32) {
    var body = Mesh {};
    uv_sphere(body,size,40,24);
    if down.guides.len == 0 { initialize(body); }
    let bird = at(center);
    instance(s,add_mesh(s,body),bird,Material {
        albedo: v(0.95,0.53,0.104), roughness: 0.84, emission: v(0.067,0.031,0.005)
    });

    let air = sim::Physics {
        gravity: v(0,-2.1,0), wind: v(0.28,0,-0.12)*wind, drag: 8.5,
        spheres: [sim::Sphere { float3_0, size-0.005 }], hz: 60
    };
    var bend = groom::Dynamics {
        physics: air, bend_hz: 7.5, root_hz: 13.0,
        gust: v(1.48,0.09,0)*wind, gust_hz: 0.84, wave: v(1.36,0,-0.42)
    };
    var coat = Mesh {};
    if !groom::solve(down,bend,f.time+0.27) || !groom::fibres(coat,down,groom::Style {
        children: 4, radius: 0.0075, tip: 0.04, spread: 0.048, clump: 0.07,
        frizz: 0.12, trim: 0.18, dye: true
    }) { fail("invalid down"); }
    // Three rows run from shaded roots to sunlit tips. Across a row,
    // a persistent U coordinate chooses an individual shade for each fibre.
    let dye, error = texture_linear(s,3,3,[
        v(0.83,0.31,0.026),v(0.95,0.37,0.035),v(0.74,0.26,0.022),
        v(1.0,0.62,0.09),v(0.98,0.53,0.08),v(1.0,0.67,0.16),
        v(1.0,0.77,0.27),v(1.0,0.7,0.18),v(1.0,0.82,0.41)
    ]);
    if error.len != 0 { fail(error); }
    instance(s,add_mesh(s,coat),bird,Material {
        albedo: float3_1, roughness: 0.83, emission: v(0.097,0.041,0.009), texture: dye,
        uv_scale: float2 { 1,0.666667 }, uv_offset: float2 { 0,0.166667 }
    });

    bend.root_hz = 8.5;
    bend.bend_hz = 5.2;
    var crest = Mesh {};
    if !groom::solve(crown,bend,f.time+0.27) || !groom::fibres(crest,crown,groom::Style {
        children: 23, sides: 4, radius: 0.015, tip: 0.1, spread: 0.061,
        clump: 0.68, frizz: 0.18, trim: 0.21, dye: true
    }) { fail("invalid crest"); }
    instance(s,add_mesh(s,crest),bird,apricot);
}

fn oval(s: Scene&, id: i32, p: float3, scale: float3, material: Material,
        angle: f32 = 0.0) {
    instance(s,id,Transform { center+p,spin(v(0,0,1),angle),scale },material);
}

fn features(s: Scene&, f: Frame) {
    var egg = Mesh {};
    uv_sphere(egg,1,24,16);
    let id = add_mesh(s,egg);
    let blink = 1.0 - 0.91*ease(1.0-ramp(abs(f.time-1.08),0.015,0.107),Ease.Smooth);
    let flutter = 0.17 * trig::sin(f.time*8.4);
    for side in [-1.0 as f32,1.0] {
        let x = 0.238*side;
        let lid = 0.055+0.018*blink;
        oval(s,id,v(x,lid,0.64),v(0.181,0.197*blink,0.091),cream);
        let pupil = v(x*0.945,lid+0.004*blink,0.706);
        oval(s,id,pupil,v(0.108,0.125*blink,0.059),cocoa);
        oval(s,id,pupil+v(-0.027,0.042*blink,0.054*blink),v(0.021,0.021*blink,0.012),shine);
        oval(s,id,pupil+v(0.025,-0.031*blink,0.056*blink),v(0.009,0.009*blink,0.008),shine);
        oval(s,id,v(0.365*side,-0.077,0.584),v(0.089,0.042,0.029),Material {
            albedo: v(0.95,0.23,0.067), roughness: 0.82
        },side*0.18);
        let angle = side*(0.61+flutter);
        oval(s,id,v(0.691*side,-0.052,0.021),v(0.137,0.321,0.228),amber,angle);
        oval(s,id,v(0.764*side,-0.102,0.078),v(0.095,0.246,0.16),apricot,angle);
        oval(s,id,v(0.24*side,-0.705,0.0),v(0.054,0.16,0.054),amber);
        oval(s,id,v(0.24*side,-0.818,0.067),v(0.155,0.083,0.181),amber);
        for j in 3 {
            let dx: f32 = (j-1)*0.092;
            oval(s,id,v(0.24*side+dx,-0.842,0.206),v(0.055,0.052,0.146-0.36*abs(dx)),amber);
        }
    }
    oval(s,id,v(0,-0.117,0.732),v(0.105,0.052,0.111),Material { albedo: v(0.73,0.108,0.016) });
    oval(s,id,v(0,-0.082,0.766),v(0.123,0.015,0.102),cocoa);
    oval(s,id,v(0,-0.041,0.744),v(0.143,0.058,0.14),amber);
}

fn draw(s: Scene&, f: Frame) {
    plumage(s,f,f.param("breeze"));
    features(s,f);
    var studio = Mesh {};
    cyclorama(studio,18,6,-3.0,1.6,6.0);
    instance(s,add_mesh(s,studio),Transform {},Material {
        albedo: v(0.119,0.309,0.34), roughness: 0.9
    });
    let eye = v(1.06-0.83*progress(f),1.69,4.24);
    let aim = v(0,0.966,0);
    s.camera = Camera { eye: eye, aim: aim, fov: 31, focus: distance(eye,aim) };
    area_light(s,v(-2.28,3.8,2.77),aim,v(0,1,0),2.1,2.1,v(152,128,98));
    area_light(s,v(1.1,2.9,-1.45),v(1.0,2.24,1.3),v(0,1,0),1.52,1.32,v(68,81,92));
    area_light(s,v(2.34,1.2,3.2),aim,v(0,1,0),2.6,2.4,v(34,37,43));
}

fn main() {
    film(Film {
        title: "Puff", frames: 72, fps: 30,
        params: [Param { "breeze",1.0,0.0,1.8 }],
        grade: Grade { vignette: 0.18, denoise: 0.9, denoise_range: 0.38 }
    },draw);
}
