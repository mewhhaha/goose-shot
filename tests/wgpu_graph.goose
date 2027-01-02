// Focused WebGPU parity and control scene for shader graphs and wear layers.
// mode=0: exercises all 21 shader::Op operations, all 4 surface outputs, vertex tint,
//         authored normal with normal map, backfaces, procedural+image shader Image ops,
//         and all wear::Mask sources (procedural local transform, RGBA alpha+invert+uv1+offset,
//         constant, vertex channel) across 2 animated frames (kind-4 + kind-7 update).
// mode=1: valid 49-node shader graph requiring >16 live registers (CPU fallback / --gpu reject).
// mode=2: a graph on a blended material requires CPU.
// mode=3: one surface draws from all four optional material sections.
import shot from "../src";

fn make_image(s: Scene&) -> i32 {
    var px: float3[>..] = [];
    for y in 4 {
        for x in 4 {
            px.push(v((x + 0.5) / 4.0, (y + 0.5) / 4.0, if (x + y) % 2 == 0 { 0.85 } else { 0.25 }));
        }
    }
    let id, err = texture_linear(s, 4, 4, px);
    assert(err == "");
    match s.textures[id] {
        Image img => {
            s.textures[id] = Texture.Image {
                img.first, img.width, img.height, img.alpha,
                TextureSampler { wrap_s: 33071, wrap_t: 33648, mag: 9728, minify: 9728 },
            };
        },
        Procedural _ => {},
    }
    id
}

fn make_alpha_mask(s: Scene&) -> i32 {
    var rgba: u8[>..] = [];
    for y in 4 {
        for x in 4 {
            let a: u8 = ((x * 55 + y * 30 + 20) % 256) as u8;
            rgba.push(200);
            rgba.push(140);
            rgba.push(90);
            rgba.push(a);
        }
    }
    let id, err = texture_rgba(s, 4, 4, rgba, false);
    assert(err == "");
    id
}

fn make_normal_map(s: Scene&) -> i32 {
    var px: float3[>..] = [];
    for y in 4 {
        for x in 4 {
            px.push(v(if x < 2 { 0.7 } else { 0.3 }, if y < 2 { 0.65 } else { 0.35 }, 0.92));
        }
    }
    let id, err = texture_linear(s, 4, 4, px);
    assert(err == "");
    id
}

fn all_ops_shader(s: Scene&, img: i32, proc: i32) -> i32 {
    var g = shader::Graph {};
    let uv0 = shader::op(g, shader::Op.UV);
    let uv1 = shader::op(g, shader::Op.UV1);
    let pos = shader::op(g, shader::Op.Position);
    let nrm = shader::op(g, shader::Op.Normal);
    let eye = shader::op(g, shader::Op.View);
    let clk = shader::op(g, shader::Op.Time);

    let img_c = shader::image(g, img, uv0);
    let proc_c = shader::image(g, proc, uv1);
    let tint = shader::input(g, shader::Parameter { "tint", shader::Kind.Color, v(0.9, 0.85, 1.0) });
    let mix_c = shader::op(g, shader::Op.Mix, img_c, proc_c, shader::op(g, shader::Op.X, uv1));
    g.outputs.color = shader::op(g, shader::Op.Multiply, mix_c, tint);

    // Exercise Unit at extreme scale (1e-26) and zero, plus Sin(Time + Position.x) and Y/Z.
    let tiny = shader::input(g, shader::Parameter { "tiny", shader::Kind.Vector, v(3, 4, 0) * 1e-26 });
    let huge = shader::vector(g, v(0, 3, 4) * 1e26);
    let zero_v = shader::vector(g, float3_0);
    let u_tiny = shader::op(g, shader::Op.Unit, tiny);
    let u_huge = shader::op(g, shader::Op.Unit, huge);
    let u_zero = shader::op(g, shader::Op.Unit, zero_v);
    let s0 = shader::op(g, shader::Op.X, u_tiny); // 0.6
    let s1 = shader::op(g, shader::Op.Y, u_huge); // 0.6
    let s2 = shader::op(g, shader::Op.Z, u_zero); // 0.0
    let wave = shader::op(g, shader::Op.Sin, shader::op(g, shader::Op.Add, clk, shader::op(g, shader::Op.X, pos)));
    let wave_n = shader::op(g, shader::Op.Multiply, shader::op(g, shader::Op.Add, wave, shader::scalar(g, 1.0)), shader::scalar(g, 0.15));
    g.outputs.roughness = shader::op(g, shader::Op.Add, shader::op(g, shader::Op.Multiply, s0, s1), shader::op(g, shader::Op.Add, s2, wave_n));

    // Exercise Power with both positive and clamped-to-zero/negative base, Dot, Invert, Saturate.
    let facing = shader::op(g, shader::Op.Dot, nrm, eye);
    let neg_base = shader::op(g, shader::Op.Add, shader::op(g, shader::Op.Y, pos), shader::scalar(g, -0.5));
    let p_neg = shader::op(g, shader::Op.Power, neg_base, shader::scalar(g, 2.0));
    let rim = shader::op(g, shader::Op.Power, shader::op(g, shader::Op.Invert, shader::op(g, shader::Op.Saturate, facing)), shader::scalar(g, 2.5));
    g.outputs.metallic = shader::op(g, shader::Op.Saturate, shader::op(g, shader::Op.Add, p_neg, shader::op(g, shader::Op.Z, pos)));
    g.outputs.emission = shader::op(g, shader::Op.Multiply, shader::color(g, v(0.8, 0.35, 1.2)), rim);

    let program, err = shader::compile(s, g);
    assert(err == "");
    program
}

fn backface_shader(s: Scene&) -> i32 {
    var g = shader::Graph {};
    let n = shader::op(g, shader::Op.Normal);
    let half = shader::scalar(g, 0.5);
    let one = shader::vector(g, float3_1);
    let encoded = shader::op(g, shader::Op.Multiply, shader::op(g, shader::Op.Add, n, one), half);
    g.outputs.color = shader::op(g, shader::Op.Mix, shader::color(g, float3_0), shader::color(g, float3_1),
                                 shader::op(g, shader::Op.X, encoded));
    let eye = shader::op(g, shader::Op.View);
    let d = shader::op(g, shader::Op.Saturate, shader::op(g, shader::Op.Dot, n, eye));
    g.outputs.emission = shader::op(g, shader::Op.Multiply, shader::color(g, v(0.2, 0.6, 0.9)),
                                    shader::op(g, shader::Op.Invert, d));
    let program, err = shader::compile(s, g);
    assert(err == "");
    program
}

fn wide_unsupported_shader(s: Scene&) -> i32 {
    var g = shader::Graph {};
    var inputs: i32[17] = [0; 17];
    for i in 17 {
        let label = str("u", i);
        var name: u8[..32] = [];
        name.append(label);
        inputs[i] = shader::input(g, shader::Parameter { name, shader::Kind.Scalar, rgb(0.03 + 0.01 * i) });
    }
    // Two chains consuming the same 17 inputs in opposite orders force >16 live registers.
    var left = inputs[0];
    for i in 1..17 { left = shader::op(g, shader::Op.Add, left, inputs[i]); }
    var right = inputs[16];
    for i in 1..17 { right = shader::op(g, shader::Op.Add, right, inputs[16 - i]); }
    g.outputs.roughness = left;
    g.outputs.metallic = right;
    let program, err = shader::compile(s, g);
    assert(err == "");
    program
}

fn colored_panel(s: Scene&, flip_back: bool = false) -> i32 {
    var m = Mesh {};
    panel(m);
    for uv, i in m.uvs {
        m.uvs1.push(float2 { 1.0 - uv.y, uv.x });
        assert(paint_vertex(m, i, float4 { 0.75 + 0.25 * uv.x, 0.2 + 0.8 * uv.y, 0.85, 0.15 + 0.85 * uv.x }));
    }
    if flip_back {
        for &n in m.normals { n = v(0.6, 0.0, 0.8); }
    }
    add_mesh(s, m)
}

fn draw(s: Scene&, f: Frame) {
    let mode = floor(f.param("mode") + 0.5) as i64;
    let quad = colored_panel(s, false);

    if mode == 1 {
        let prog = wide_unsupported_shader(s);
        let id = s.instances.len;
        instance(s, quad, Transform {}, Material { albedo: v(0.4, 0.6, 0.8), roughness: 0.5 });
        assert(shader::bind(s, id, prog) == "");
        s.camera = Camera { eye: v(0, 0, 2.4), aim: float3_0, fov: 35 };
        point_light(s, v(1, 1.5, 2.5), rgb(14));
        return;
    }

    if mode == 2 || mode == 3 {
        let prog = backface_shader(s);
        let id = s.instances.len;
        var fabric = Material {
            albedo:v(0.6,0.8,0.9),roughness:0.4,transmission:0.5,
            anisotropy:0.63,sheen_color:v(0.2,0.3,0.4),sheen_roughness:0.48,
            subsurface:0.37,subsurface_radius:v(0.05,0.02,0.04),rough_transmission:true,
        };
        if mode == 2 { fabric.alpha = 0.5; fabric.alpha_blend = true; }
        instance(s,quad,Transform {},fabric);
        assert(shader::bind(s, id, prog) == "");
        if mode == 3 {
            s.environment = v(0.33,0.8,0.34);
            assert(decal::place(s,decal::Projector {
                receiver:0,id:1,size:float2 { 0.4,0.4 },edge:0.13,
                paint:decal::Paint { color:v(0.97,0.8,0.15),color_mix:0.9,normal:v(0.35,0,1),normal_mix:0.5 },
            }) == "");
        }
        s.camera = Camera { eye: v(0, 0, 2.4), aim: float3_0, fov: 35 };
        point_light(s, v(1, 1.5, 2.5), rgb(14));
        return;
    }

    let img = make_image(s);
    let alpha_tex = make_alpha_mask(s);
    let bump = make_normal_map(s);
    let proc = pattern_texture(s, Pattern {
        kind: PatternKind.Noise, a: v(0.08, 0.18, 0.35), b: v(0.92, 0.72, 0.24),
        scale: v(5.0, 5.0, 5.0), seed: 41, use_uv: true,
    });
    let local_noise = pattern_texture(s, Pattern {
        kind: PatternKind.Noise, a: float3_0, b: float3_1,
        scale: v(4.5, 4.5, 4.5), seed: 73,
    });
    let back_quad = colored_panel(s, true);

    // 1. All-ops shader + normal map + clearcoat + animated Time & Uniform.
    let prog_all = all_ops_shader(s, img, proc);
    let i0 = s.instances.len;
    instance(s, quad, Transform {
        translation: v(-0.75, 0.58, 0.0),
        rotation: spin(v(0, 1, 0), 0.25),
    }, Material {
        albedo: v(0.2, 0.2, 0.2), roughness: 0.5, clearcoat: 0.3,
        normal_texture: bump, normal_scale: 0.8,
    });
    let tint_val = if f.number == 0 { v(0.95, 0.82, 0.65) } else { v(0.55, 0.92, 0.88) };
    assert(shader::bind(s, i0, prog_all,
                        [shader::Parameter { "tint", shader::Kind.Color, tint_val }],
                        0.4 + 0.9 * f.number) == "");

    // 2. Back-facing panel with authored normal (0.6,0,0.8) rotated 180 deg around Y.
    let prog_back = backface_shader(s);
    let i1 = s.instances.len;
    instance(s, back_quad, Transform {
        translation: v(0.75, 0.58, 0.0),
        rotation: spin(v(0, 1, 0), PI - 0.18),
    }, Material { albedo: v(0.5, 0.5, 0.5), roughness: 0.45 });
    assert(shader::bind(s, i1, prog_back) == "");

    // Shared textured exposed material for wear layers.
    let exposed_tex = add_material(s, Material {
        albedo: v(0.95, 0.62, 0.18), roughness: 0.35, metallic: 0.85,
        texture: img, uv_scale: float2 { 1.4, 0.8 }, uv_offset: float2 { 0.1, -0.05 }, uv_rotation: 0.3,
        metallic_roughness_texture: img,
    });
    let base_paint = add_material(s, Material {
        albedo: v(0.06, 0.24, 0.52), roughness: 0.72, metallic: 0.05, clearcoat: 0.2,
    });

    // 3. Procedural local-space wear mask with translation, rotation, and non-uniform negative scale.
    let i2 = s.instances.len;
    instance(s, quad, Transform {
        translation: v(-1.12, -0.58, 0.05),
        rotation: spin(unit(v(0.2, 1.0, 0.3)), 0.35 + 0.25 * f.number),
        scale: v(-0.92, 0.85, 0.7),
    }, base_paint);
    assert(wear::bind(s, i2, exposed_tex, wear::Mask {
        texture: local_noise, channel: ScalarChannel.Red, amount: 0.9, offset: v(0.2, -0.1, 0.15),
    }) == "");

    // 4. RGBA image Alpha-channel wear mask with invert, uv_set=1, offset, and partial amount.
    let i3 = s.instances.len;
    instance(s, quad, Transform { translation: v(0.0, -0.58, 0.0), scale: v(0.88, 0.88, 1.0) }, base_paint);
    assert(wear::bind(s, i3, exposed_tex, wear::Mask {
        texture: alpha_tex, channel: ScalarChannel.Alpha, amount: 0.75,
        invert: true, uv_set: 1, offset: v(0.15, -0.1, 0.0),
    }) == "");

    // 5. Vertex Green-channel inverted wear mask + 6. Constant wear mask (stacked above).
    let i4 = s.instances.len;
    instance(s, quad, Transform { translation: v(1.12, -0.58, 0.0), scale: v(0.88, 0.88, 1.0) }, base_paint);
    assert(wear::bind(s, i4, exposed_tex, wear::Mask {
        vertex: true, channel: ScalarChannel.Green, amount: 0.85, invert: true,
    }) == "");

    let i5 = s.instances.len;
    instance(s, quad, Transform { translation: v(0.0, 0.58, -0.1), scale: v(0.42, 0.42, 1.0) }, base_paint);
    assert(wear::bind(s, i5, exposed_tex, wear::Mask { amount: 0.4 }) == "");

    s.camera = Camera { eye: v(0.0, 0.0, 3.85), aim: float3_0, fov: 36 };
    s.environment = v(0.06, 0.09, 0.14);
    point_light(s, v(-1.6, 2.2, 2.6), v(18, 16, 14));
    area_light(s, v(1.8, 1.6, 2.4), float3_0, v(0, 1, 0), 1.0, 1.0, v(24, 22, 20));
    directional(s, unit(v(0.25, -0.6, -0.75)), 1.5, v(1.4, 1.35, 1.25));
}

fn main() {
    film(Film {
        title: "WebGPU Graph Parity", frames: 2, fps: 24,
        params: [Param { "mode", 0, 0, 3 }],
        render: Render { width: 160, height: 90, spp: 1, bounces: 1 },
    }, draw);
}
