// Silk. A brass-edged cloth settles over a sphere in slow motion.
import shot from "../src";

var drape = sim::ClothState {};

fn silk_ease(duration: f32, t: f32) -> f32 {
    ease(ramp(t, 0.0, duration), Ease.Smooth)
}

// Trace the four edges in order. The binding follows the simulated
// edge, including the folds that form when the corners reach the plinth.
fn binding(s: Scene&, sheet: const Mesh&, fabric: sim::Cloth) {
    let w = fabric.columns;
    let h = fabric.rows;
    var path: float3[>..] = [];
    for i in w - 1 { path.push(sheet.positions[i]); }
    for j in h - 1 { path.push(sheet.positions[j * w + w - 1]); }
    for i in w - 1 { path.push(sheet.positions[w * h - 1 - i]); }
    for j in h - 1 { path.push(sheet.positions[(h - 1 - j) * w]); }
    path.push(path[0]);
    var thread = Mesh {};
    sweep(thread, path, 0.009, 7, false);
    instance(s, add_mesh(s, thread), Transform {}, Material {
        albedo: v(0.82, 0.47, 0.14), metallic: 0.58, roughness: 0.35
    });
}

fn textile(s: Scene&, f: Frame, orb: sim::Sphere) {
    let fabric = sim::Cloth {
        origin: v(-1.49, 2.13, -1.24), across: v(3.08, -0.07, 0), down: v(0, 0.10, 2.58),
        columns: 43, rows: 35, pin_top: false, iterations: 5,
        structural: 0.97, shear: 0.47, bend: f.param("bend"), radius: 0.017
    };
    let air = sim::Physics {
        wind: v(f.param("wind"), 0, 0.08), drag: 1.75, ground: true, floor_y: 0.22,
        spheres: [orb], bounce: 0.0, friction: 0.24, hz: 96
    };
    var sheet = Mesh {};
    sim::cloth(sheet, drape, fabric, air, 0.465 + f.time * 0.31);
    instance(s, add_mesh(s, sheet), Transform {}, Material {
        albedo: v(0.015, 0.065, 0.25), roughness: 0.43, metallic: 0.12,
        clearcoat: 0.07, coat_roughness: 0.44
    });
    binding(s, sheet, fabric);
}

fn motes(s: Scene&, time: f32) {
    var bead = Mesh {};
    uv_sphere(bead, 1.0, 8, 4);
    let id = add_mesh(s, bead);
    let air = sim::Physics { gravity: v(0, -0.045, 0), wind: v(0.24, 0, 0), drag: 0.12 };
    for side in 2 {
        let x: f32 = if side == 0 { -1.7 } else { 1.7 };
        let source = sim::Emitter {
            count: 22, seed: (17 + side) as u64, start: -3.4, duration: 5.4, lifetime: 4.0,
            origin: v(x, 0.1, -0.55), jitter: v(0.68, 0.08, 1.1),
            velocity: v(0, 0.72, 0), spread: v(0.12, 0.2, 0.08), radius: 0.009
        };
        let dust = sim::particles(source, air, time);
        for p in dust {
            let fade = silk_ease(0.55, p.age) * silk_ease(0.6, p.lifetime - p.age);
            let scale: f32 = p.radius * (0.46 + 0.2 * (p.id % 5)) * fade;
            if scale < 0.001 { continue; }
            instance(s, id, Transform { translation: p.position, scale: float3_1 * scale },
                     Material { albedo: v(0.73, 0.4, 0.11), emission: v(0.64, 0.34, 0.09) });
        }
    }
}

fn studio(s: Scene&, orb: sim::Sphere) {
    var ball = Mesh {};
    sphere(ball, orb.radius, 2);
    instance(s, add_mesh(s, ball), at(orb.center), Material {
        albedo: v(0.66, 0.36, 0.11), metallic: 0.65, roughness: 0.34
    });

    var plinth = Mesh {};
    let profile = [float2 { 0, 0 }, float2 { 1.41, 0 }, float2 { 1.43, 0.025 },
                   float2 { 1.43, 0.064 }, float2 { 1.47, 0.078 }, float2 { 1.48, 0.096 },
                   float2 { 1.48, 0.20 }, float2 { 1.46, 0.22 }, float2 { 0, 0.22 }];
    lathe_profile(plinth, profile, 112, 50.0, true);
    instance(s, add_mesh(s, plinth), Transform {}, Material {
        albedo: v(0.034, 0.046, 0.073), roughness: 0.53, metallic: 0.18
    });
    var bezel = Mesh {};
    ring(bezel, 1.47, 1.483, 0.015, 0.002, 112);
    instance(s, add_mesh(s, bezel), at(v(0, 0.114, 0)), Material {
        albedo: v(0.84, 0.53, 0.19), roughness: 0.31, metallic: 0.8
    });

    var cove = Mesh {};
    cyclorama(cove, 30, 8, -5.0, 2.5, 10);
    instance(s, add_mesh(s, cove), Transform {}, Material {
        albedo: v(0.016, 0.024, 0.046), roughness: 0.82
    });
    let up = v(0, 1, 0);
    area_light(s, v(-2.6, 4, 2.7), orb.center, up, 1.65, 2.5, v(140, 141, 156));
    area_light(s, v(2.2, 2.9, -1.4), orb.center, up, 0.74, 2.1, v(162, 85, 42));
    area_light(s, v(2.4, 1.18, 3.1), orb.center, up, 1.25, 1.1, v(38, 42, 59));
    s.environment = v(0.038, 0.046, 0.075);
}

fn draw(s: Scene&, f: Frame) {
    let orb = sim::Sphere { v(0, 0.97, 0), 0.75 };
    studio(s, orb);
    textile(s, f, orb);
    motes(s, f.time);

    let u = silk_ease(2.0, f.time);
    let angle: f32 = -0.60 + 0.27 * u;
    let eye = v(5.7 * trig::sin(angle), 2.50 - 0.39 * u, 5.7 * trig::cos(angle));
    let aim = v(0, 0.59 + 0.02 * u, 0);
    s.camera = Camera { eye: eye, aim: aim, fov: 28.7, focus: distance(eye, aim), aperture: 0.025 };
}

fn main() {
    film(Film {
        title: "Silk", frames: 60, fps: 30,
        params: [Param { "wind", 0.20, -0.5, 0.5 }, Param { "bend", 0.026, 0.0, 0.4 }],
        grade: Grade { vignette: 0.16, bloom: 0.025, denoise: 0.85, denoise_range: 0.36 }
    }, draw);
}
