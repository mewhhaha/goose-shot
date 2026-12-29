// Tide. Three paper lanterns drift in a dark reflecting pool.
import shot from "../src";

var ripples = water::State {};

struct Lantern {
    paper: i32[..16],
    wood: i32,
    brass: i32,
    ribs: i32,
}

fn lantern(s: Scene&) -> Lantern {
    var paper: i32[..16] = [];
    var section: float2[>..] = [];
    for i in 33 {
        let angle: f32 = -1.04 + 2.08 * i / 32;
        section.push(float2 { 0.433 * trig::cos(angle), 0.605 + 0.52 * trig::sin(angle) });
    }
    for i in 16 {
        var band = Mesh {};
        lathe_profile(band, section[2*i..2*i+3], 48, 60.0, true);
        paper.push(add_mesh(s, band));
    }

    var wood = Mesh {};
    let foot = [float2 { 0, -0.055 }, float2 { 0.42, -0.055 }, float2 { 0.476, 0.018 },
                float2 { 0.476, 0.068 }, float2 { 0.46, 0.085 }, float2 { 0.265, 0.085 },
                float2 { 0.248, 0.112 }, float2 { 0.248, 0.16 }, float2 { 0, 0.16 }];
    let lid = [float2 { 0, 1.05 }, float2 { 0.244, 1.05 }, float2 { 0.244, 1.098 },
               float2 { 0.23, 1.11 }, float2 { 0.135, 1.118 }, float2 { 0.125, 1.141 },
               float2 { 0, 1.141 }];
    lathe_profile(wood, foot, 48, 46.0, true);
    lathe_profile(wood, lid, 48, 46.0, true);

    var brass = Mesh {};
    lathe_profile(brass, [float2 { 0.478, 0.043 }, float2 { 0.478, 0.057 }], 48, 45.0, true);
    lathe_profile(brass, [float2 { 0.249, 1.05 }, float2 { 0.249, 1.069 }], 48, 45.0, true);
    var bow: float3[>..] = [];
    for i in 25 {
        let a: f32 = 3.14159265 * i / 24;
        bow.push(v(0.157 * trig::cos(a), 1.103 + 0.208 * trig::sin(a), 0));
    }
    sweep(brass, bow, 0.009, 7, false);

    // Follow the curved paper exactly at the seam of each horizontal band.
    var ribs = Mesh {};
    for i in 9 {
        let p = section[4 + 3*i];
        let r = p.x + 0.006;
        lathe_profile(ribs, [float2 { r, p.y - 0.004 }, float2 { r, p.y + 0.004 }], 48, 45.0, true);
    }
    return Lantern { paper, add_mesh(s, wood), add_mesh(s, brass), add_mesh(s, ribs) };
}

fn float_light(s: Scene&, model: Lantern, pos: float2, scale: f32, phase: f32, time: f32) {
    let xz = pos + float2 { 0.051 * trig::sin(time + phase), 0.068 * trig::cos(1.3 * time + phase) };
    let y, wet = water::height(ripples, xz);
    if !wet { return; }
    let yaw: f32 = phase + 0.098 * time;
    let center = v(xz.x, y * 0.47, xz.y);
    let xf = Transform { translation: center, rotation: spin(v(0, 1, 0), yaw), scale: float3_1 * scale };
    let flame = 1.0 + 0.047 * trig::sin(7.5 * time + phase) + 0.032 * trig::cos(12.7 * time + phase);
    let amber = v(1.85, 0.39, 0.045) * flame;
    for band, i in model.paper {
        let t: f32 = (i - 7.0) / 8.0;
        let lit = 1.05 - 0.74 * t * t;
        instance(s, band, xf, Material {
            albedo: v(0.36, 0.098, 0.023), roughness: 0.8,
            emission: amber * v(lit, lit * lit, lit * lit)
        });
    }
    instance(s, model.ribs, xf, Material { albedo: v(0.23, 0.046, 0.018), emission: amber * 0.13 });
    instance(s, model.wood, xf, Material { albedo: v(0.061, 0.017, 0.011), roughness: 0.31, clearcoat: 0.24 });
    instance(s, model.brass, xf, Material { albedo: v(0.83, 0.47, 0.14), metallic: 0.66, roughness: 0.31 });
    // Let the near side of the lantern cast warm light across the crests.
    point_light(s, center + v(-0.15, 0.19, 0.53) * scale, amber * (0.29 * scale * scale));
}

fn draw(s: Scene&, f: Frame) {
    let impulse = f.param("ripples");
    let p = water::Pool {
        center: v(0, 0, -2.0), width: 11.25, depth: 9.0, columns: 201, rows: 161,
        mean_depth: 0.12, gravity: 9.81, damping: 0.53, hz: 60,
        drops: [
            water::Drop { 0.0, float2 { 0.64, 0.22 }, 0.53, 2.42 * impulse },
            water::Drop { 0.17, float2 { -1.04, 0.92 }, 0.34, -0.75 * impulse },
            water::Drop { 0.28, float2 { -1.42, -1.02 }, 0.43, 1.84 * impulse },
            water::Drop { 0.55, float2 { -0.45, -2.43 }, 0.42, 1.1 * impulse },
            water::Drop { 0.93, float2 { -0.84, 0.83 }, 0.31, -0.77 * impulse },
            water::Drop { 1.32, float2 { 0.72, 0.20 }, 0.51, 1.69 * impulse },
            water::Drop { 1.61, float2 { 1.82, -0.36 }, 0.34, -0.96 * impulse },
            water::Drop { 1.97, float2 { -1.44, -1.08 }, 0.45, 1.4 * impulse },
            water::Drop { 2.23, float2 { 0.49, 0.95 }, 0.32, -0.71 * impulse },
            water::Drop { 2.82, float2 { 0.68, 0.22 }, 0.51, 1.67 * impulse }
        ]
    };
    var surface = Mesh {};
    if !water::surface(surface, ripples, p, f.time + 0.86) { fail("invalid pool"); }
    let sea = Material {
        albedo: v(0.008, 0.062, 0.087), roughness: 0.31, metallic: 0.32, ior: 1.333,
        transmission: 0.06, clearcoat: 0.46, coat_roughness: 0.21
    };
    instance(s, add_mesh(s, surface), Transform {}, sea);
    var floor = Mesh {};
    plane(floor, 64.0, 64.0);
    instance(s, add_mesh(s, floor), at(v(0, -0.21, 0)), Material {
        albedo: v(0.008, 0.056, 0.095), roughness: 0.52
    });
    let model = lantern(s);
    float_light(s, model, float2 { 0.65, 0.19 }, 1.0, 0.28, f.time);
    float_light(s, model, float2 { -1.42, -1.01 }, 0.75, -0.87, f.time);
    float_light(s, model, float2 { -0.44, -2.37 }, 0.55, 0.12, f.time);
    area_light(s, v(-2.45, 3.42, -2.14), float3_0, v(0, 1, 0), 2.4, 1.10, v(9, 25, 37));
    area_light(s, v(0.7, 3.3, -3.2), float3_0, v(0, 1, 0), 1.4, 0.93, v(9, 29, 47));
    s.environment = v(0.024, 0.065, 0.135);
    let u = ease(progress(f), Ease.Smooth);
    let eye = v(0.85 - 0.88 * u, 2.94 - 0.27 * u, 4.91);
    let aim = v(0, 0.135, -0.05);
    let focus = dot(v(0.65, 0.58, 0.19) - eye, unit(aim - eye));
    s.camera = Camera { eye: eye, aim: aim, fov: 28.5, focus: focus, aperture: 0.066 };
}

fn main() {
    film(Film {
        title: "Tide", frames: 72, fps: 30,
        render: Render { bounces: 2, jobs: 4, spp: 8 }, params: [Param { "ripples", 1, 0, 1.5 }],
        grade: Grade { vignette: 0.34, bloom: 0.21, denoise: 0.92, denoise_range: 0.6 }
    }, draw);
}
