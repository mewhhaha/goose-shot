// Compact optics unit tests and multi-frame parity film for WebGPU physical
// transmission (smooth/rough glass, TIR, thin sheets, transmission maps,
// custom specular, multibounce, kind-7 updates, and strict CPU fallback).
import shot from "../src";

fn check_layout() {
    var opaque = Scene {};
    var box0 = Mesh {};
    box(box0, v(1, 1, 1));
    instance(opaque, add_mesh(opaque, box0), Transform {}, Material { albedo: v(0.5, 0.5, 0.5) });
    assert(!gpu_preview::optics_active(opaque));
    assert(gpu_preview::wgpu_limits(opaque, Render { width: 32, height: 32, spp: 1, bounces: 2 },
                                    Window { 0, 0, 32, 32 }) == "");
    var maps: float4[>..] = [];
    var texels: float3[>..] = [];
    gpu_preview::wgpu_maps(opaque, maps, texels);
    let before = maps.len;
    var settings: float4[>..] = [];
    gpu_preview::wgpu_settings(opaque, Render { width: 32, height: 32, spp: 2, bounces: 2 }, maps, settings);
    assert(maps.len == before);
    assert(settings[1].z == 0 && settings[1].w == 0);
    assert(settings[6].z == 0 && settings[6].w == 0);
    assert(settings[11].w == 0);

    // Five materials (non-multiple of 4) with mixed flags and transmission texture UV0/UV1.
    var s = Scene {};
    let t0 = pattern_texture(s, Pattern { kind: PatternKind.Checker });
    let t1 = pattern_texture(s, Pattern { kind: PatternKind.Noise });
    let mesh = add_mesh(s, box0);
    instance(s, mesh, Transform {}, Material { albedo: float3_1, transmission: 0 });
    instance(s, mesh, Transform {}, Material { albedo: float3_1, ior: 1.48, transmission: 1, rough_transmission: true });
    instance(s, mesh, Transform {}, Material { albedo: float3_1, ior: 1.55, transmission: 0.7,
        transmission_texture: t0, uv_sets: UVSets { transmission: 0 }, thickness: 0 });
    instance(s, mesh, Transform {}, Material { albedo: float3_1, ior: 1.33, transmission: 0.5,
        transmission_texture: t1, uv_sets: UVSets { transmission: 1 }, rough_transmission: true, thickness: 0 });
    instance(s, mesh, Transform {}, Material { albedo: float3_1, ior: 1.6, transmission: 0.25 });
    assert(gpu_preview::optics_active(s));
    assert(gpu_preview::wgpu_limits(s, Render { width: 32, height: 32, spp: 2, bounces: 4 },
                                    Window { 0, 0, 32, 32 }) == "");
    maps.clear();
    texels.clear();
    gpu_preview::wgpu_maps(s, maps, texels);
    let expected_base = s.materials.len * 9 + s.textures.len * 4;
    assert(maps.len == expected_base);
    settings.clear();
    gpu_preview::wgpu_settings(s, Render { width: 32, height: 32, spp: 2, bounces: 4 }, maps, settings);
    assert(settings[6].w == expected_base);
    assert(maps.len == expected_base + 8);
    assert((maps.len - s.materials.len * 9) % 4 == 0);
    // Check encoded records: (transmission, slot, ior, flags) and zero padding.
    assert(maps[expected_base + 0] == float4 { 0, 0, 1.5, 0 });
    assert(maps[expected_base + 1] == float4 { 1, 0, 1.48, 1 });
    assert(maps[expected_base + 2] == float4 { 0.7, 1, 1.55, 2 });
    assert(maps[expected_base + 3] == float4 { 0.5, -2, 1.33, 3 });
    assert(maps[expected_base + 4] == float4 { 0.25, 0, 1.6, 0 });
    for k in 5..8 { assert(maps[expected_base + k] == float4_0); }

    assert(settings[1].z == 0 && settings[1].w == 0);
    assert(settings[6].z == 0);
    assert(settings[11].w == 0);

    // Strict fallback for unsupported features.
    let m_blend = Material { alpha_blend: true };
    let m_vol = Material { thickness: 0.5 };
    let m_abs = Material { transmission: 1, thickness: 0.5,
        attenuation_color: v(0.9, 0.3, 0.1), attenuation_distance: 0.4 };
    let m_thin = Material { transmission: 1, thickness: 0 };
    assert(gpu_preview::optics_limits(m_blend) == "alpha blending uses CPU");
    assert(gpu_preview::optics_limits(m_vol) == "material volumes use CPU");
    assert(gpu_preview::optics_limits(m_abs) == "material volumes use CPU");
    assert(gpu_preview::optics_limits(m_thin) == "");
    s.materials[0].alpha_blend = true;
    assert(gpu_preview::wgpu_limits(s, Render { width: 32, height: 32, spp: 1, bounces: 2 },
                                    Window { 0, 0, 32, 32 }) == "alpha blending uses CPU");
    s.materials[0].alpha_blend = false;
    s.materials[0].thickness = 0.25;
    assert(gpu_preview::wgpu_limits(s, Render { width: 32, height: 32, spp: 1, bounces: 2 },
                                    Window { 0, 0, 32, 32 }) == "material volumes use CPU");
    s.materials[0].thickness = -1;
    // The texture count is independent of the optional sections.
    s.textures.resize(65537, Texture.Procedural { Pattern { kind: PatternKind.Checker } });
    assert(gpu_preview::wgpu_limits(s, Render { width: 32, height: 32, spp: 1, bounces: 2 },
                                    Window { 0, 0, 32, 32 }) == "too many WebGPU materials or textures");
}

fn draw(s: Scene&, f: Frame) {
    let pose = f.number;
    let moved = pose == 1;

    // 16x16 high-contrast color-bar backdrop texture.
    var mural_px: float3[>..] = [];
    for y in 16 {
        for x in 16 {
            let band = (x / 2 + y / 4) % 4;
            let c = if band == 0 { v(1.35, 0.22, 0.08) }
                    else if band == 1 { v(0.10, 0.95, 0.45) }
                    else if band == 2 { v(0.12, 0.36, 1.25) }
                    else { v(1.20, 0.92, 0.14) };
            mural_px.push(c);
        }
    }
    let mural, e0 = texture_linear(s, 16, 16, mural_px);
    assert(e0 == "");

    // Etch roughness mask: left half clear (G=0), right half frosted (G=1).
    var etch_px: float3[>..] = [];
    for y in 8 {
        for x in 8 {
            let frosted: f32 = if x < 4 { 0.0 } else { 1.0 };
            etch_px.push(v(1.0, frosted, 0.0));
        }
    }
    let etch, e1 = texture_linear(s, 8, 8, etch_px);
    assert(e1 == "");

    // Transmission + AO image map (R=transmission/AO, G=rough).
    var tmap_px: float3[>..] = [];
    for y in 4 {
        for x in 4 {
            let open: f32 = if (x + y) % 2 == 0 { 1.0 } else { 0.25 };
            tmap_px.push(v(open, 0.5, 0.0));
        }
    }
    let tmap, e2 = texture_linear(s, 4, 4, tmap_px);
    assert(e2 == "");

    // Normal map for bumpy partial-transmission sphere.
    var bump_px: float3[>..] = [];
    for y in 4 {
        for x in 4 {
            bump_px.push(v(if (x + y) % 2 == 0 { 0.68 } else { 0.32 }, if x < 2 { 0.64 } else { 0.36 }, 0.90));
        }
    }
    let bump, e3 = texture_linear(s, 4, 4, bump_px);
    assert(e3 == "");

    // Procedural transmission checker map (UV0).
    let proc_trans = pattern_texture(s, Pattern {
        kind: PatternKind.Checker, a: rgb(0.15), b: rgb(1.0), scale: v(3, 3, 1), use_uv: true,
    });

    // Emissive backdrop covering lower/mid region, leaving open sky at top for alpha coverage.
    var back = Mesh {};
    rectangle(back, float3_0, v(4.4, 0, 0), v(0, 1.9, 0));
    instance(s, add_mesh(s, back), at(v(0, -0.35, -1.2)), Material {
        albedo: float3_0, emission: float3_1, ior: 1.0, emission_texture: mural,
    });

    // 1. Etched rough/clear solid glass slab (top-left, partially overlapping open sky).
    var slab = Mesh {};
    box(slab, v(1.15, 0.85, 0.09));
    for p, i in slab.positions {
        slab.uvs[i] = float2 { p.x / 1.15 + 0.5, 0.5 - p.y / 0.85 };
        slab.uvs1.push(float2 { 0.5 - p.y / 0.85, p.x / 1.15 + 0.5 });
    }
    let slab_id = add_mesh(s, slab);
    instance(s, slab_id, Transform {
        translation: v(-1.15, 0.55, 0.10),
        rotation: spin(v(0, 1, 0), if moved { 0.22 } else { 0.08 }),
    }, Material {
        albedo: v(0.95, 0.98, 1.0), roughness: if moved { 0.28 } else { 0.48 },
        ior: if moved { 1.54 } else { 1.48 }, transmission: 1.0,
        metallic_roughness_texture: etch, rough_transmission: true,
    });

    // 2. Rotated tinted smooth prism (top-right): strong refraction bend & internal reflection (TIR).
    var prism = Mesh {};
    box(prism, v(0.85, 0.85, 0.65));
    instance(s, add_mesh(s, prism), Transform {
        translation: v(1.10, 0.55, 0.05),
        rotation: mul(spin(v(0, 1, 0), if moved { 0.52 } else { 0.68 }), spin(v(1, 0, 0), 0.24)),
    }, Material {
        albedo: v(0.76, 0.97, 0.86), roughness: 0.06,
        ior: if moved { 1.45 } else { 1.62 }, transmission: 1.0,
    });

    // 3. Partial transmission + metallic + clearcoat + bumped normal sphere (center-bottom).
    var orb = Mesh {};
    sphere(orb, 0.46, 3);
    instance(s, add_mesh(s, orb), at(v(0.0, -0.42, 0.25)), Material {
        albedo: v(0.18, 0.62, 0.72), roughness: 0.24, metallic: 0.25,
        ior: 1.333, transmission: if moved { 0.65 } else { 0.35 },
        clearcoat: 0.48, coat_roughness: 0.18, normal_texture: bump, normal_scale: 0.7,
    });

    // 4. Thin sheets (thickness: 0): smooth + rough with custom specular/specular_color & low IOR.
    var card = Mesh {};
    panel(card);
    for uv in card.uvs { card.uvs1.push(float2 { 1.0 - uv.y, uv.x }); }
    let card_id = add_mesh(s, card);
    instance(s, card_id, Transform {
        translation: v(-1.38, -0.46, 0.22), scale: v(0.55, 0.72, 1.0),
    }, Material {
        albedo: v(0.96, 0.80, 0.70), roughness: 0.15, ior: 1.55,
        transmission: 1.0, thickness: 0.0,
    });
    instance(s, card_id, Transform {
        translation: v(-0.78, -0.46, 0.22), scale: v(0.55, 0.72, 1.0),
    }, Material {
        albedo: v(0.92, 0.96, 0.78), roughness: 0.32, ior: 1.38,
        transmission: 1.0, rough_transmission: !moved,
        specular: 0.45, specular_color: v(0.65, 0.90, 1.0), thickness: 0.0,
    });

    // 5. Mapped transmission panes: UV1 image + AO on left, UV0 procedural + ior==1 edge case on right.
    instance(s, card_id, Transform {
        translation: v(0.84, -0.46, 0.20), scale: v(0.55, 0.72, 1.0),
    }, Material {
        albedo: v(0.88, 0.92, 1.0), roughness: 0.22, ior: 1.46,
        transmission: 0.95, uv_scale: float2 { 1.5, 1.5 }, uv_rotation: 0.15,
        transmission_texture: tmap, occlusion_texture: tmap, occlusion_strength: 0.5,
        uv_sets: UVSets { transmission: 1, occlusion: 0 },
    });
    instance(s, card_id, Transform {
        translation: v(1.44, -0.46, 0.20), scale: v(0.55, 0.72, 1.0),
    }, Material {
        albedo: v(0.95, 0.75, 0.90), roughness: 0.35, ior: 1.0,
        transmission: 1.0, transmission_texture: proc_trans, rough_transmission: true,
    });

    // Frames 2..4 exercise strict CPU fallback modes.
    if pose == 2 {
        instance(s, card_id, Transform {
            translation: v(0.0, 0.48, 0.55), scale: v(0.6, 0.6, 1.0),
        }, Material { albedo: v(0.9, 0.3, 0.2), alpha: 0.5, alpha_blend: true, double_sided: true });
    } else if pose == 3 {
        instance(s, slab_id, at(v(0.0, 0.48, 0.35)), Material {
            albedo: float3_1, roughness: 0.12, ior: 1.46, transmission: 1.0,
            thickness: 0.5, attenuation_color: v(0.95, 0.35, 0.08), attenuation_distance: 0.35,
        });
    } else if pose == 4 {
        instance(s, slab_id, at(v(0.0, 0.48, 0.35)), Material {
            albedo: float3_1, roughness: 0.12, ior: 1.46, transmission: 1.0, thickness: 0.5,
        });
    }

    // Lighting: area panel visible behind glass (tests pdf==0 MIS), front fill, directional sun, sky.
    area_light(s, v(-0.25, 0.62, -0.75), v(0.0, 0.45, 1.0), v(0, 1, 0), 0.55, 0.28, v(14, 12, 9));
    area_light(s, v(-1.9, 1.8, 2.2), float3_0, v(0, 1, 0), 0.6, 0.9, v(22, 20, 18));
    point_light(s, v(2.1, 1.4, 2.0), v(18, 20, 24));
    directional(s, unit(v(0.15, -0.18, 0.97)), 2.5, v(2.2, 1.9, 1.4));
    s.environment = v(0.07, 0.14, 0.28);
    s.camera = Camera { eye: v(0.0, 0.08, 4.1), aim: v(0.0, 0.04, 0.0), fov: 30.0 };
}

fn main() {
    if args().len == 1 {
        check_layout();
        print("WebGPU optics layout and fallback unit checks passed");
        return;
    }
    film(Film { title: "WebGPU Optics", frames: 5, fps: 24,
                render: Render { width: 128, height: 80, spp: 16, bounces: 4 } }, draw);
}
