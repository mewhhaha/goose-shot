// Focused parity and layout test for WebGPU anisotropy and cloth sheen.
// Covers textured anisotropy (UV1, neutral seam, HDR clamp), normal+anisotropy
// with mirrored transform and authored tangents, textured/procedural/sheen-only
// cloth, layered anisotropy+sheen+clearcoat, multibounce, frame updates, and
// combined sheen and subsurface scattering.
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    let pose = f.number;
    let active = pose != 2;
    let rot: f32 = if pose == 0 { 0.35 } else { 1.45 };
    let strength: f32 = if active { if pose == 0 { 0.88 } else { 0.62 } } else { 0.0 };
    let fuzz: f32 = if active { if pose == 0 { 1.0 } else { 0.65 } } else { 0.0 };

    // 8x8 linear anisotropy map: swirled RG direction, varying B strength,
    // a neutral (0.5, 0.5) seam column, a zero-strength strip, and HDR > 1 clamp.
    var brush_px: float3[>..] = [];
    for y in 8 {
        for x in 8 {
            if x == 3 {
                brush_px.push(v(0.5, 0.5, 0.75));
            } else if y == 0 {
                brush_px.push(v(2.5, 0.5, 0.85));
            } else {
                let a: f32 = (x + y) * 0.45;
                let gx = 0.5 + 0.5 * trig::cos(a);
                let gy = 0.5 + 0.5 * trig::sin(a);
                let b: f32 = if x == 7 { 0.0 } else { 0.45 + 0.55 * (y / 7.0) };
                brush_px.push(v(gx, gy, b));
            }
        }
    }
    let brush_tex, err0 = texture_linear(s, 8, 8, brush_px);
    assert(err0 == "");

    // 4x4 sRGB sheen color map.
    var sheen_rgb: u8[>..] = [];
    for y in 4 {
        for x in 4 {
            let alt = (x + y) % 2 == 0;
            sheen_rgb.push(if alt { 235 } else { 180 });
            sheen_rgb.push(if alt { 75 } else { 195 });
            sheen_rgb.push(if alt { 145 } else { 55 });
        }
    }
    let sheen_col_tex, err1 = texture_rgb(s, 4, 4, sheen_rgb, true);
    assert(err1 == "");

    // 4x4 linear RGBA sheen roughness map (alpha carries roughness factor).
    var rough_rgba: u8[>..] = [];
    for y in 4 {
        for x in 4 {
            rough_rgba.push(40);
            rough_rgba.push(160);
            rough_rgba.push(210);
            rough_rgba.push((48 + 44 * x + 20 * y) as u8);
        }
    }
    let sheen_rough_tex, err2 = texture_rgba(s, 4, 4, rough_rgba, false);
    assert(err2 == "");

    // 4x4 linear tangent-space normal map.
    var bump_px: float3[>..] = [];
    for y in 4 {
        for x in 4 {
            bump_px.push(v(if (x + y) % 2 == 0 { 0.64 } else { 0.36 },
                           if x < 2 { 0.62 } else { 0.38 }, 0.92));
        }
    }
    let bump_tex, err3 = texture_linear(s, 4, 4, bump_px);
    assert(err3 == "");

    let proc_sheen = pattern_texture(s, Pattern {
        kind: PatternKind.Checker, a: v(0.25, 0.72, 0.88), b: v(0.92, 0.35, 0.20),
        scale: v(4, 4, 1), use_uv: true,
    });

    // 1. Textured brushed metal plate on UV1 with UV transform.
    var plate = Mesh {};
    rounded_box(plate, v(0.85, 0.85, 0.14), 0.04, 3);
    for uv in plate.uvs { plate.uvs1.push(float2 { 1.0 - uv.y, uv.x }); }
    let plate_id = add_mesh(s, plate);
    instance(s, plate_id, Transform {
        translation: v(-1.25, 0.72, 0.05), rotation: spin(v(0, 1, 0), 0.22),
    }, Material {
        albedo: v(0.18, 0.56, 0.68), roughness: 0.26, metallic: 0.92,
        uv_scale: float2 { 1.15, 0.85 }, uv_offset: float2 { 0.05, -0.04 }, uv_rotation: 0.18,
        uv_sets: UVSets { anisotropy: 1 },
        anisotropy: strength, anisotropy_rotation: rot, anisotropy_texture: brush_tex,
    });

    // 2. Mirrored-scale brushed panel with normal map (UV1) + anisotropy map (UV0)
    //    and an explicit authored tangent stream (negative handedness).
    var tile = Mesh {};
    panel(tile);
    for uv in tile.uvs { tile.uvs1.push(float2 { 1.0 - uv.x, uv.y }); }
    let tile_id = add_mesh(s, tile);
    let t_stream = s.tangent_streams.len as i32;
    s.tangent_streams.push(TangentStream { mesh: tile_id, first: s.tangents.len });
    for _ in tile.positions.len { s.tangents.push(float4 { 0.6, 0.8, 0, -1 }); }
    let tile_inst = s.instances.len;
    instance(s, tile_id, Transform {
        translation: v(-0.35, 0.74, -0.10), rotation: spin(v(0, 1, 0), 0.08),
        scale: v(-0.78, 0.78, 1.0),
    }, Material {
        albedo: v(0.88, 0.62, 0.26), roughness: 0.24, metallic: 0.95,
        normal_texture: bump_tex, normal_scale: 0.7,
        uv_sets: UVSets { normal: 1, anisotropy: 0 },
        anisotropy: strength, anisotropy_rotation: -rot, anisotropy_texture: brush_tex,
    });
    s.instances[tile_inst].tangent = t_stream;

    // 3. Textured velvet sphere: sRGB sheen color (UV0) + RGBA alpha sheen roughness (UV1).
    var ball = Mesh {};
    sphere(ball, 0.44, 3);
    for uv in ball.uvs { ball.uvs1.push(float2 { uv.y, 1.0 - uv.x }); }
    let ball_id = add_mesh(s, ball);
    instance(s, ball_id, Transform { translation: v(0.55, 0.46, 0.12) }, Material {
        albedo: v(0.08, 0.015, 0.045), roughness: 0.88,
        uv_sets: UVSets { sheen_roughness: 1 },
        sheen_color: v(0.82, 0.24, 0.48) * fuzz, sheen_roughness: 0.78,
        sheen_color_texture: sheen_col_tex, sheen_roughness_texture: sheen_rough_tex,
    });

    // 4. Sheen-only cloth (ior=1, albedo=0 -> no diffuse or GGX specular lobe).
    var pillow = Mesh {};
    rounded_box(pillow, v(0.56, 0.48, 0.36), 0.14, 4);
    instance(s, add_mesh(s, pillow), Transform {
        translation: v(0.52, 1.18, -0.22), rotation: spin(v(0, 1, 0), -0.35),
    }, Material {
        albedo: float3_0, roughness: 0.85, ior: 1.0,
        sheen_color: v(0.90, 0.22, 0.12) * fuzz, sheen_roughness: 0.44,
    });

    // 5. Layered material: diffuse + anisotropic specular + procedural sheen + clearcoat.
    var layered = Material {
        albedo: v(0.16, 0.26, 0.52), roughness: 0.32, metallic: 0.25,
        clearcoat: 0.55, coat_roughness: 0.18,
        anisotropy: strength * 0.85, anisotropy_rotation: 0.6,
        sheen_color: v(0.70, 0.65, 0.75) * fuzz, sheen_roughness: 0.52,
        sheen_color_texture: proc_sheen,
    };
    if f.param("sss") > 0 {
        layered.subsurface = 0.5;
        layered.subsurface_radius = rgb(0.12);
    }
    instance(s, ball_id, Transform { translation: v(1.38, 0.46, 0.05) }, layered);

    // Bounce wall + compact floor leaving open sky along the top/right.
    var wall = Mesh {};
    panel(wall);
    instance(s, add_mesh(s, wall), Transform {
        translation: v(-1.95, 0.90, 0.0), rotation: spin(v(0, 1, 0), 1.5707963),
        scale: v(2.2, 1.8, 1.0),
    }, Material { albedo: v(0.92, 0.18, 0.10), roughness: 0.90 });

    var floor = Mesh {};
    plane(floor, 4.4, 2.8);
    instance(s, add_mesh(s, floor), Transform {}, Material {
        albedo: v(0.42, 0.44, 0.48), roughness: 0.72,
    });

    s.camera = orbit(v(0.05, 0.66, 0.0), 4.6, 0.12 + 0.10 * pose, 0.52, 34);
    s.environment = v(0.09, 0.13, 0.22);
    area_light(s, v(-1.4, 2.6, 1.8), v(0.0, 0.5, 0.0), v(0, 1, 0), 1.4, 0.9, v(46, 40, 35), false, true);
    point_light(s, v(1.8, 2.4, 2.0), v(26, 22, 30));
    s.lights.push(Light {
        center: v(0.2, 2.8, -1.6), intensity: v(18, 24, 34),
        beam: cutscene::Beam { direction: unit(v(0.0, -2.2, 1.6)), range: 10.0, inner: 0.3, outer: 0.7 },
    });
    directional(s, unit(v(0.5, 0.8, 0.35)), 1.5, v(1.2, 1.15, 1.05));
}

fn check() {
    let cfg = Render { width: 96, height: 64, spp: 2, bounces: 2 };
    let area = Window { 0, 0, cfg.width, cfg.height };

    let no_sss = [Param { "sss", 0, 0, 1 }];
    let with_sss = [Param { "sss", 1, 0, 1 }];

    // Frame 0: fibers active -> extra 4 float4s/material after maps, cfg.data[4].z = base,
    // last extra float4 per material reserved as zero, other reserved lanes untouched.
    var s0 = Scene {};
    draw(s0, Frame { 0, 0, 24, 3, no_sss[..] });
    assert(validate(s0) == "");
    assert(gpu_preview::wgpu_limits(s0, cfg, area) == "");
    var maps0: float4[>..] = [];
    var texels0: float3[>..] = [];
    gpu_preview::wgpu_maps(s0, maps0, texels0);
    let base0 = gpu_preview::wgpu_finish(s0, maps0) as i64;
    let expected_base = s0.materials.len * 9 + s0.textures.len * 4;
    assert(base0 == expected_base && base0 > 0);
    assert(maps0.len == expected_base + s0.materials.len * 4);
    for i in s0.materials.len {
        assert(maps0[base0 + i * 4 + 3] == float4_0);
    }

    // Frame 2: no fibers -> unchanged layout, no extra records, cfg.data[4].z == 0.
    var s2 = Scene {};
    draw(s2, Frame { 2, 2.0 / 24.0, 24, 3, no_sss[..] });
    assert(validate(s2) == "");
    assert(gpu_preview::wgpu_limits(s2, cfg, area) == "");
    var maps2: float4[>..] = [];
    var texels2: float3[>..] = [];
    gpu_preview::wgpu_maps(s2, maps2, texels2);
    let base2 = gpu_preview::wgpu_finish(s2, maps2) as i64;
    assert(base2 == 0 && maps2.len == s2.materials.len * 9 + s2.textures.len * 4);

    // The scattering parameters can coexist with both fiber lobes.
    var sss = Scene {};
    draw(sss, Frame { 0, 0, 24, 3, with_sss[..] });
    assert(validate(sss) == "");
    assert(gpu_preview::wgpu_limits(sss, cfg, area) == "");
    var finishes: float4[>..] = [float4_0];
    assert(gpu_preview::wgpu_finish(sss, finishes) == 1);
    var saw = false;
    for m,i in sss.materials {
        let scatter = finishes[1+i*4+3];
        assert(scatter.w == m.subsurface && v(scatter.x,scatter.y,scatter.z) == m.subsurface_radius);
        saw = saw || scatter.w > 0;
    }
    assert(saw);
    print("WebGPU fiber layout and limit checks passed");
}

fn main() {
    if args().len == 1 { check(); return; }
    film(Film { title: "WebGPU Fibers", frames: 3, fps: 24,
                params: [Param { "sss", 0, 0, 1 }] }, draw);
}
