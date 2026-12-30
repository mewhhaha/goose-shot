import shot from "../src";
import jade_impact from "../studies";

var stone = fracture::Block {};
var motion = rigid::State {};

fn burst(center: float3, t: f32) {
    var bodies: rigid::Body[>..] = [];
    for p, i in stone.pieces {
        let dir = unit(p.center);
        bodies.push(rigid::Body {
            shape: rigid::Shape.Sphere { radius: p.radius },
            position: center + p.center, velocity: dir * (1.05 + 0.13 * (i % 5)) + v(0,1.5,0),
            angular_velocity: cross(dir, v(1.4,1.8,-1.1)), mass: p.volume
        });
    }
    let cfg = rigid::Config { gravity: v(0,-4,0), planes: [] };
    if !rigid::solve(motion, bodies, cfg, t) { fail("invalid shard motion"); }
}

// Build debris from the visible history so a still or a shutter sample
// can be rendered independently. Each face has its own random stream.
fn chips(s: Scene&, t: f32) {
    if motion.visible == 0 { return; }
    var chip = Mesh {};
    sphere(chip,1,0);
    let model = add_mesh(s,chip);
    let glow = Material { albedo:v(0.83,0.27,0.006),emission:v(4.4,1.35,0.08),metallic:0.66 };
    for &e in motion.history[..motion.visible] {
        let age = t-e.time;
        var r = rng { (97+e.bond) as u64 };
        let bias = mesh_unit(e.impulse,v(1,0,0));
        let scale = 1.05+min(2.0,e.load*8.0);
        for i in 9 {
            let jitter = v(rand_f32(r),rand_f32(r),rand_f32(r))-rgb(0.5);
            let dir = mesh_unit(jitter+v(0.35,0.17,0.29)+bias*0.15,v(1,0,0));
            let speed = scale*(1.0+1.2*rand_f32(r));
            let p = e.position+dir*(speed*age)+v(0,-5*age*age,0);
            let size = (0.008+rand_f32(r)*0.018)*(1-ramp(age,0.22,0.41));
            if size > 0 {
                instance(s,model,Transform { p,spin(dir,age*19),v(size,size*1.72,size*0.7) },glow);
            }
        }
    }
}

fn draw(s: Scene&, f: Frame) {
    if stone.pieces.len == 0 { jade_impact::cut(stone); }
    let center = v(0, 1.72, 0);
    let t = 0.56 * ease(ramp(f.time, 0.25, 1.9), Ease.Smooth);
    if f.param("impact") > 0.5 {
        assert(jade_impact::strike(motion,stone,center,t,f.param("strength"),f.param("power")));
        chips(s,t);
    } else { burst(center,t); }

    let veins = pattern_texture(s, Pattern {
        kind: PatternKind.Marble, a: v(0.005,0.105,0.107), b: v(0.43,0.76,0.61),
        scale: v(6,5,1), seed: 56, warp: 0.67, use_uv: true
    });
    let jade = Material { albedo: float3_1, roughness: 0.34, clearcoat: 0.26, texture: veins };
    let gold = Material { albedo: v(0.89,0.37,0.081), metallic: 0.69, roughness: 0.43,
                          emission: v(0.081,0.017,0.001) };
    for i in stone.pieces.len {
        let xf = rigid::transform(motion, i);
        for part in [fracture::Surface.Outer, fracture::Surface.Cut] {
            var m = Mesh {};
            if fracture::mesh(m, stone, i, part) {
                instance(s, add_mesh(s,m), xf, if part == fracture::Surface.Cut { gold } else { jade });
            }
        }
    }

    var stage = Mesh {};
    cyclorama(stage, 52, 8, -4.5, 2.4, 12);
    instance(s, add_mesh(s,stage), Transform {}, Material { albedo: v(0.014,0.024,0.05), roughness: 0.8 });
    var band = Mesh {};
    ring(band, 1.42, 1.51, 0.045, 0.012, 96);
    instance(s, add_mesh(s,band), at(v(0,0.024,0)), gold);
    area_light(s, v(-3.3,5.1,2.5), center, v(0,1,0), 3.3, 3.3, v(210,186,148));
    area_light(s, v(2.2,3.8,-3.3), center, v(0,1,0), 2.3, 4.1, v(27,107,151));
    point_light(s, v(3,3,4), v(16,19,23));
    s.camera = orbit(center + v(0,0.1,0), 9.85, 0.37 + progress(f)*0.33, 2.45, 30);
}

fn main() {
    film(Film {
        title: "Jade", frames: 60, fps: 30,
        params:[Param { "impact",0,0,1 },Param { "strength",jade_impact::STRENGTH,0.01,2 },Param { "power",1,0,1.4 }],
        grade: Grade { vignette: 0.3, bloom: 0.05, denoise: 0.88, denoise_range: 0.36 }
    }, draw);
}
