// Endgame. A slow rack focus from a carved marble king to a walnut rook.
// All color variation is procedural. No images or models are loaded.
import shot from "../src";

fn walnut(s: Scene&, grain: f32) -> i32 {
    let map = pattern_texture(s, Pattern {
        kind: PatternKind.Wood, a: v(0.026, 0.006, 0.002), b: v(0.27, 0.073, 0.019),
        scale: v(grain, 0.75, grain), offset: v(0.58, 0, 0.19), seed: 39, warp: 0.75
    });
    add_material(s, Material { albedo: float3_1, roughness: 0.39, clearcoat: 0.21, coat_roughness: 0.29, texture: map })
}

fn marble(s: Scene&, base: float3, vein: float3, scale: float3, seed: u32) -> i32 {
    let map = pattern_texture(s, Pattern {
        kind: PatternKind.Marble, a: base, b: vein, scale: scale, seed: seed, warp: 0.9
    });
    add_material(s, Material { albedo: float3_1, roughness: 0.37, clearcoat: 0.16, coat_roughness: 0.29, texture: map })
}

fn board(s: Scene&, light: i32, dark: i32, wood: i32) {
    var tile = Mesh {};
    rounded_box(tile, v(0.997, 0.08, 0.997), 0.006, 1);
    let id = add_mesh(s, tile);
    for row in 8 {
        for col in 8 {
            let square = if (row + col) % 2 == 0 { light } else { dark };
            instance(s, id, at(v(col - 3.5, -0.04, row - 3.5)), square);
        }
    }

    var slab = Mesh {};
    rounded_box(slab, v(8.42, 0.18, 8.42), 0.035, 3);
    instance(s, add_mesh(s, slab), at(v(0, -0.17, 0)), wood);

    var backdrop = Mesh {};
    cyclorama(backdrop, 28, 8, -7.0, 2.2, 12);
    instance(s, add_mesh(s, backdrop), at(v(0, -0.26, 0)), Material {
        albedo: v(0.035, 0.044, 0.056), roughness: 0.8
    });
}

// A common turned foot and two narrow beads distinguish all four pieces.
fn foot() -> float2[>..] {
    var profile: float2[>..] = [
        float2 { 0, 0 }, float2 { 0.378, 0 }, float2 { 0.411, 0.019 },
        float2 { 0.426, 0.048 }, float2 { 0.426, 0.083 }, float2 { 0.409, 0.113 },
        float2 { 0.368, 0.124 }, float2 { 0.362, 0.146 }, float2 { 0.386, 0.16 },
        float2 { 0.38, 0.188 }, float2 { 0.343, 0.223 }, float2 { 0.319, 0.258 }
    ];
    return profile;
}

// Both kings have the same silhouette and gold trim. Build their
// geometry once and change just the body material on the second king.
struct King { body: i32, collar: i32, upright: i32, arm: i32 }

fn king_meshes(s: Scene&) -> King {
    var profile = foot();
    profile.append([
        float2 { 0.308, 0.30 }, float2 { 0.326, 0.326 }, float2 { 0.314, 0.354 },
        float2 { 0.268, 0.38 }, float2 { 0.235, 0.45 }, float2 { 0.189, 0.64 },
        float2 { 0.17, 0.83 }, float2 { 0.168, 1.01 }, float2 { 0.19, 1.117 },
        float2 { 0.237, 1.168 }, float2 { 0.31, 1.186 }, float2 { 0.333, 1.22 },
        float2 { 0.315, 1.246 }, float2 { 0.228, 1.26 }, float2 { 0.23, 1.30 },
        float2 { 0.261, 1.31 }, float2 { 0.249, 1.34 }, float2 { 0.204, 1.36 },
        float2 { 0.187, 1.40 }, float2 { 0.196, 1.48 }, float2 { 0.244, 1.56 },
        float2 { 0.265, 1.615 }, float2 { 0.259, 1.65 }, float2 { 0.228, 1.68 },
        float2 { 0.12, 1.694 }, float2 { 0.095, 1.735 }, float2 { 0.0, 1.735 }
    ]);
    var body = Mesh {};
    lathe_profile(body, profile, 80, 55.0, true);
    var collar = Mesh {};
    ring(collar, 0.216, 0.241, 0.036, 0.003, 64);
    var upright = Mesh {};
    rounded_box(upright, v(0.096, 0.365, 0.098), 0.013, 2);
    var arm = Mesh {};
    rounded_box(arm, v(0.119, 0.093, 0.093), 0.012, 2);
    King { add_mesh(s, body), add_mesh(s, collar), add_mesh(s, upright), add_mesh(s, arm) }
}

fn king(s: Scene&, piece: King, position: float3, stone: i32, trim: i32) {
    instance(s, piece.body, at(position), stone);
    instance(s, piece.collar, at(position + v(0, 1.281, 0)), trim);
    instance(s, piece.upright, at(position + v(0, 1.905, 0)), trim);
    for side in 2 {
        let x: f32 = if side == 0 { -0.098 } else { 0.098 };
        instance(s, piece.arm, at(position + v(x, 1.945, 0)), trim);
    }
}

fn rook(s: Scene&, position: float3, wood: i32) {
    var profile = foot();
    profile.append([
        float2 { 0.28, 0.314 }, float2 { 0.253, 0.43 }, float2 { 0.227, 0.79 },
        float2 { 0.239, 0.96 }, float2 { 0.26, 1.0 }, float2 { 0.328, 1.025 },
        float2 { 0.366, 1.074 }, float2 { 0.368, 1.195 }, float2 { 0.355, 1.21 },
        float2 { 0.196, 1.21 }, float2 { 0.179, 1.193 }, float2 { 0.179, 1.114 },
        float2 { 0, 1.114 }
    ]);
    var body = Mesh {};
    lathe_profile(body, profile, 72, 48.0, true);
    instance(s, add_mesh(s, body), at(position), wood);
    var tooth = Mesh {};
    rounded_box(tooth, v(0.192, 0.197, 0.15), 0.014, 2);
    let id = add_mesh(s, tooth);
    for i in 6 {
        let angle: f32 = 0.29 + i * 1.04719755;
        let delta = v(0.273 * trig::sin(angle), 1.30, 0.273 * trig::cos(angle));
        instance(s, id, Transform {
            translation: position + delta, rotation: spin(v(0, 1, 0), angle)
        }, wood);
    }
}

fn pawn(s: Scene&, position: float3, wood: i32) {
    var profile = foot();
    profile.append([
        float2 { 0.235, 0.36 }, float2 { 0.173, 0.52 }, float2 { 0.158, 0.70 },
        float2 { 0.18, 0.818 }, float2 { 0.235, 0.84 }, float2 { 0.271, 0.865 },
        float2 { 0.236, 0.911 }, float2 { 0.151, 0.937 }
    ]);
    for i in 15 {
        let a: f32 = -0.90 + 2.47079633 * i / 14;
        let r: f32 = if i == 14 { 0.0 } else { 0.264 * trig::cos(a) };
        profile.push(float2 { r, 1.156 + 0.264 * trig::sin(a) });
    }
    var piece = Mesh {};
    lathe_profile(piece, profile, 48, 55.0, true);
    let id = add_mesh(s, piece);
    let scale = float3_1 * 0.745;
    instance(s, id, Transform { translation: position, scale: scale }, wood);
}

fn draw(s: Scene&, f: Frame) {
    let light = marble(s, v(0.32, 0.27, 0.21), v(0.076, 0.059, 0.036), v(0.72, 1, 0.72), 731);
    let dark = marble(s, v(0.012, 0.028, 0.035), v(0.13, 0.16, 0.15), v(1.0, 1, 1.1), 36);
    let wood = walnut(s, f.param("grain"));
    let stone = marble(s, v(0.71, 0.65, 0.54), v(0.052, 0.062, 0.075), v(1.54, 2.1, 1.7), 27);
    let gold = add_material(s, Material { albedo: v(0.89, 0.53, 0.14), metallic: 0.83, roughness: 0.28 });
    let white = v(-0.5, 0, 0.5);
    let black = v(1.5, 0, 0.5);
    board(s, light, dark, wood);
    let piece = king_meshes(s);
    king(s, piece, white, stone, gold);
    king(s, piece, v(-2.5, 0, -3.5), wood, gold);
    rook(s, black, wood);
    pawn(s, v(0.5, 0, -1.5), wood);

    let aim = v(0.24, 0.95, 0.28);
    let u = ease(progress(f), Ease.Smooth);
    let eye = aim + v(-0.74 + 1.27 * u, 1.45 - 0.71 * u, 5.26);
    let rack = ease(ramp(f.time, 0.64, 1.76), Ease.Smooth);
    let subject = lerp(white + v(0, 1.16, 0), black + v(0, 0.83, 0), rack);
    let focus = dot(subject - eye, unit(aim - eye));
    s.camera = Camera { eye: eye, aim: aim, fov: 28.5, focus: focus, aperture: 0.19 };
    let up = v(0, 1, 0);
    let beam = f.param("sunlight");
    if beam > 0.0 {
        directional(s, v(1.0,-0.71,-0.45), f.param("sun_radius"), v(1,0.74,0.46)*beam);
    } else {
        area_light(s, v(-2.2, 4.1, 2.7), aim, up, 1.75, 2.1, v(117, 101, 85));
    }
    area_light(s, v(2.4, 3.4, -1.7), aim, up, 0.88, 1.6, v(74, 91, 128));
    point_light(s, v(2.8, 1.8, 3.3), v(11.4, 10.4, 10.9));
}

fn main() {
    film(Film {
        title: "Endgame", frames: 72, fps: 30,
        params: [Param { "grain", 1.8, 0.25, 4.0 },
                 Param { "sunlight", 0.0, 0.0, 20.0 },
                 Param { "sun_radius", 0.266, 0.0, 90.0 }],
        grade: Grade { vignette: 0.22, bloom: 0.032, denoise: 0.84, denoise_range: 0.29 }
    }, draw);
}
