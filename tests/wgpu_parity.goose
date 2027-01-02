// Compact multi-frame parity scene for WebGPU vs CPU rendering checks.
// Exercises multi-light (point, spot, area panel, sun), panorama sky, UV0/UV1,
// image maps (base, normal, MR, AO, emission, clearcoat, specular, alpha_mask), custom
// samplers (clamp/mirror/nearest), procedural patterns, unlit/hidden caster,
// vertex color/alpha, indirect bounce, moving geometry, material edits & ortho.
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    let pose = f.number;
    let moved = pose >= 1;

    // 16x16 colorful stripe/check base & emission image.
    var paint_px: float3[>..] = [];
    for y in 16 {
        for x in 16 {
            let stripe = (x + y / 4) % 8 < 3;
            let a = if moved { v(0.14, 0.86, 0.44) } else { v(0.95, 0.34, 0.08) };
            let b = if moved { v(0.45, 0.12, 0.62) } else { v(0.06, 0.22, 0.46) };
            paint_px.push(if ((x / 4 + y / 4) % 2 == 0) != stripe { a } else { b });
        }
    }
    let paint, err0 = texture_linear(s, 16, 16, paint_px);
    assert(err0 == "");

    // Packed metallic-roughness (G=rough, B=metal), occlusion (R) & coat (R/G).
    let finish, err1 = texture_linear(s, 2, 2, [
        v(0.70, 0.40, 0.90), v(0.90, 0.85, 0.20),
        v(0.80, 0.70, 0.60), v(0.50, 0.30, 0.80),
    ]);
    assert(err1 == "");

    // 4x4 tangent-space normal map.
    var bump_px: float3[>..] = [];
    for y in 4 {
        for x in 4 {
            let nx: f32 = if (x + y) % 2 == 0 { 0.65 } else { 0.35 };
            let ny: f32 = if x < 2 { 0.62 } else { 0.38 };
            bump_px.push(v(nx, ny, 0.92));
        }
    }
    let bump, err2 = texture_linear(s, 4, 4, bump_px);
    assert(err2 == "");

    // 8x8 RGBA texture with opaque border and transparent cutout hole + clamp/mirror/nearest sampler.
    var mask_rgba: u8[>..] = [];
    for y in 8 {
        for x in 8 {
            let hole = x >= 2 && x <= 5 && y >= 2 && y <= 5;
            mask_rgba.push(if (x + y) % 2 == 0 { 220 } else { 90 });
            mask_rgba.push(if y < 4 { 200 } else { 110 });
            mask_rgba.push(180);
            mask_rgba.push(if hole { 20 } else { 245 });
        }
    }
    let cutout_tex, err3 = texture_rgba(s, 8, 8, mask_rgba);
    assert(err3 == "");
    match s.textures[cutout_tex] {
        Image img => {
            s.textures[cutout_tex] = Texture.Image {
                img.first, img.width, img.height, img.alpha,
                TextureSampler { wrap_s: 33071, wrap_t: 33648, mag: 9728, minify: 9728 },
            };
        },
        Procedural _ => {},
    }

    // 8x4 linear sky panorama used on frame 1 with rotation & strength.
    var sky_px: float3[>..] = [];
    for y in 4 {
        for x in 8 {
            let u = (x + 0.5) / 8.0;
            let t = (y + 0.5) / 4.0;
            sky_px.push(v(0.10 + 0.35 * u, 0.14 + 0.25 * (1.0 - t), 0.22 + 0.40 * t));
        }
    }
    let pano, err4 = texture_linear(s, 8, 4, sky_px);
    assert(err4 == "");

    // Procedural floor texture: Checker (f0), Marble (f1), Wood (f2).
    let floor_kind = if pose == 0 { PatternKind.Checker }
                     else if pose == 1 { PatternKind.Marble } else { PatternKind.Wood };
    let floor_tex = pattern_texture(s, Pattern {
        kind: floor_kind, a: v(0.18, 0.20, 0.24), b: v(0.68, 0.66, 0.60),
        scale: v(1.5, 1.5, 1.5), seed: 17, warp: 0.8,
    });

    // Hero textured rounded box with UV0/UV1, vertex colors+alpha, normal/MR/AO/coat.
    var hero = Mesh {};
    rounded_box(hero, v(1.15, 1.05, 0.65), 0.12, 4);
    for uv, i in hero.uvs {
        hero.uvs1.push(float2 { 1.0 - uv.y, uv.x });
        assert(paint_vertex(hero, i, float4 { 0.65 + 0.30 * uv.x, 0.90, 0.70 + 0.25 * uv.y, 0.35 + 0.65 * uv.x }));
    }
    let hero_mat = Material {
        albedo: if moved { v(0.62, 0.92, 0.96) } else { float3_1 },
        roughness: if moved { 0.68 } else { 0.42 },
        metallic: if moved { 0.55 } else { 0.12 },
        emission: v(0.05, 0.02, 0.03),
        clearcoat: 0.45, coat_roughness: 0.25,
        texture: paint,
        uv_scale: float2 { 1.15, 0.90 }, uv_offset: float2 { 0.04, -0.03 }, uv_rotation: 0.20,
        normal_texture: bump, normal_scale: 0.75,
        metallic_roughness_texture: finish, emission_texture: paint,
        clearcoat_texture: finish, coat_roughness_texture: finish,
        occlusion_texture: finish, occlusion_strength: 0.6,
        uv_sets: UVSets { base_color: 1, specular: 1 },
        specular_texture: cutout_tex, specular_color_texture: paint,
    };
    let shift: f32 = if pose == 0 { 0.0 } else if pose == 1 { 0.32 } else { -0.22 };
    instance(s, add_mesh(s, hero), Transform {
        translation: v(-0.45 + shift, 0.60, 0.15),
        rotation: spin(v(0, 1, 0), -0.28 + 0.42 * pose),
    }, hero_mat);

    // Alpha-masked cutout card partially overhanging open sky (UV scale > 1 exercises clamp/mirror).
    var card = Mesh {};
    panel(card);
    let card_id = add_mesh(s, card);
    instance(s, card_id, Transform {
        translation: v(1.05, 1.05 - 0.15 * pose, -0.20),
        rotation: spin(v(0, 1, 0), -0.25),
        scale: v(0.95, 0.95, 1.0),
    }, Material {
        albedo: float3_1, roughness: 0.45,
        texture: cutout_tex, uv_scale: float2 { 1.25, 1.35 }, uv_offset: float2 { -0.1, -0.15 },
        alpha_mask: true, alpha_cutoff: 0.5,
    });

    // Small unlit badge + camera-invisible overhead shadow blocker.
    instance(s, card_id, Transform {
        translation: v(0.15, 0.22, 1.05), scale: v(0.32, 0.26, 1.0),
    }, Material { albedo: float3_0, emission: v(0.85, 0.55, 0.15), unlit_base: true });
    instance(s, card_id, Transform {
        translation: v(-0.4, 2.0, 0.6), rotation: spin(v(1, 0, 0), 1.5707963), scale: v(0.7, 0.7, 1.0),
    }, Material { albedo: v(0.2, 0.2, 0.2), camera_visible: false });

    // Matte white sphere (with dielectric specular tint) + red bounce wall for indirect bleed.
    var ball = Mesh {};
    sphere(ball, 0.48, 3);
    instance(s, add_mesh(s, ball), Transform { translation: v(0.82, 0.48, 0.58) }, Material {
        albedo: v(0.88, 0.88, 0.88), roughness: 0.88, specular: 0.65, specular_color: v(0.55, 0.85, 1.0),
    });

    instance(s, card_id, Transform {
        translation: v(-1.75, 0.85, 0.15),
        rotation: spin(v(0, 1, 0), 1.5707963),
        scale: v(2.2, 1.7, 1.0),
    }, Material { albedo: v(0.92, 0.14, 0.08), roughness: 0.90 });

    // Compact floor leaving clear open sky along top/right for transparency checks.
    var floor = Mesh {};
    plane(floor, 4.4, 3.6);
    instance(s, add_mesh(s, floor), Transform {}, Material {
        albedo: float3_1, roughness: 0.60, texture: floor_tex,
    });

    // Camera: perspective on f0/f1, orthographic on f2.
    s.camera = orbit(v(0.10, 0.78, 0.10), 4.6, 0.15 + 0.18 * pose, 0.78, 34);
    if pose == 2 { s.camera.ortho_height = 2.7; }

    // Multi-light: point + spot + shadow-casting area panel + directional sun + sky/panorama.
    point_light(s, v(-1.2, 3.2, 2.8), v(38, 34, 30));
    s.lights.push(Light {
        center: v(2.2, 2.8, 2.2),
        intensity: v(22, 30, 56),
        beam: cutscene::Beam { direction: unit(v(-2.2, -2.2, -2.1)), range: 12.0, inner: 0.25, outer: 0.60 },
    });
    area_light(s, v(0.0, 2.8, 1.8), v(0.0, 0.5, 0.0), v(0, 0, -1), 1.2, 0.7, v(28, 25, 22), false, true);
    directional(s, unit(v(0.55, 0.85, 0.45)), 1.2, v(1.4, 1.35, 1.2));
    s.environment = v(0.08, 0.15, 0.26);
    if pose == 1 {
        s.environment_texture = pano;
        s.environment_rotation = 0.7;
        s.environment_strength = 1.3;
    }
}

fn main() {
    if args().len == 1 { return; }
    film(Film { title: "WebGPU Parity", frames: 3, fps: 24 }, draw);
}
