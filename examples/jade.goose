import shot from "../src";

var stone = fracture::Block {};
var motion = rigid::State {};

fn draw(s: Scene&, f: Frame) {
    if stone.pieces.len == 0 {
        let size = v(2.05, 2.2, 1.45);
        var sites: float3[>..] = [];
        var r = rng { 9162 };
        for i in 26 {
            let p = v(rand_f32(r), rand_f32(r), rand_f32(r));
            sites.push((p - rgb(0.5)) * size);
        }
        let err = fracture::voronoi(stone, size, sites);
        if err.len > 0 { fail(err); }
    }

    var bodies: rigid::Body[>..] = [];
    let center = v(0, 1.72, 0);
    for p, i in stone.pieces {
        let dir = unit(p.center);
        bodies.push(rigid::Body {
            shape: rigid::Shape.Sphere { radius: p.radius },
            position: center + p.center, velocity: dir * (1.05 + 0.13 * (i % 5)) + v(0,1.5,0),
            angular_velocity: cross(dir, v(1.4,1.8,-1.1)), mass: p.volume
        });
    }
    let t = 0.56 * ease(ramp(f.time, 0.25, 1.9), Ease.Smooth);
    let cfg = rigid::Config { gravity: v(0,-4,0), planes: [] };
    if !rigid::solve(motion, bodies, cfg, t) { fail("invalid shard motion"); }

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
        grade: Grade { vignette: 0.3, bloom: 0.05, denoise: 0.88, denoise_range: 0.36 }
    }, draw);
}
