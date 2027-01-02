// Focused WebGPU vs CPU parity and limit tests for projected decals and triplanar maps.
// Exercises decal sorting, RGBA/channel masks, clamp+bilinear sampling, edge fade,
// mapped/constant/extreme normals, negative scale, vertex tint, emission reflections,
// back-face rejection, triplanar Object/World/back-face/UV-transform/procedural/ORM/AO,
// combined triplanar+decals, multi-frame partial updates, and explicit CPU fallback limits.
import shot from "../src";

fn make_textures(s: Scene&, moved: bool) -> i32,i32,i32,i32,i32,i32 {
    // 8x8 color map with NEAREST + REPEAT sampler to verify decals still clamp & bilinear filter.
    var paint_px: float3[>..] = [];
    for y in 8 {
        for x in 8 {
            let a = if moved { v(0.15,0.85,0.55) } else { v(0.95,0.28,0.12) };
            let b = if moved { v(0.55,0.18,0.88) } else { v(0.12,0.42,0.92) };
            paint_px.push(if (x < 4) != (y < 4) { a } else { b });
        }
    }
    let paint,e0 = texture_linear(s,8,8,paint_px);
    assert(e0 == "");
    match s.textures[paint] {
        Image img => {
            s.textures[paint] = Texture.Image { img.first,img.width,img.height,img.alpha,
                TextureSampler { wrap_s:10497,wrap_t:10497,mag:9728,minify:9728 } };
        },
        Procedural _ => {},
    }

    // 8x8 RGBA mask exercising Red, Green, Blue and Alpha channels separately.
    var mask_rgba: u8[>..] = [];
    for y in 8 {
        for x in 8 {
            let r: u8 = if x >= 1 && x <= 6 { 230 } else { 20 };
            let g: u8 = if y >= 1 && y <= 6 { 220 } else { 30 };
            let b: u8 = if (x+y) % 2 == 0 { 240 } else { 80 };
            let a: u8 = if (x-3.5)*(x-3.5)+(y-3.5)*(y-3.5) < 10.5 { 240 } else { 0 };
            mask_rgba.push(r); mask_rgba.push(g); mask_rgba.push(b); mask_rgba.push(a);
        }
    }
    let rgba,e1 = texture_rgba(s,8,8,mask_rgba,false);
    assert(e1 == "");

    // 4x4 tangent-space normal map.
    var bump_px: float3[>..] = [];
    for y in 4 {
        for x in 4 {
            let nx: f32 = if x < 2 { 0.72 } else { 0.28 };
            let ny: f32 = if y < 2 { 0.68 } else { 0.32 };
            bump_px.push(v(nx,ny,0.88));
        }
    }
    let bump,e2 = texture_linear(s,4,4,bump_px);
    assert(e2 == "");

    // 2x2 ORM + emission + triplanar axis tiles + procedural pattern.
    let orm,e3 = texture_linear(s,2,2,[
        v(0.55,0.35,0.85),v(0.95,0.80,0.15),
        v(0.75,0.65,0.45),v(0.45,0.25,0.75),
    ]);
    let green,e4 = texture_linear(s,1,1,[v(0.22,0.78,0.18)]);
    assert(e3 == "" && e4 == "");
    let proc = pattern_texture(s,Pattern {
        kind:PatternKind.Noise,a:v(0.18,0.24,0.36),b:v(0.78,0.74,0.62),
        scale:v(3.2,3.2,3.2),seed:41 });
    return paint,rgba,bump,orm,green,proc;
}

fn draw_limit(s: Scene&, mode: i64) {
    var quad = Mesh {};
    panel(quad);
    let qid = add_mesh(s,quad);
    s.camera = Camera { eye:v(0,0,2.5),aim:float3_0,ortho_height:1.4 };
    point_light(s,v(0,1,3),rgb(25));
    if mode == 1 {
        // Exceeds per-receiver decal cap (256).
        instance(s,qid,Transform {},Material { albedo:v(0.4,0.5,0.6),roughness:0.5 });
        for i in 257 {
            let p = decal::Projector { receiver:0,id:i as i32,center:v(-0.4+(i%16)*0.05,-0.4+(i/16)*0.05,0),
                size:float2 { 0.04,0.04 },paint:decal::Paint { color:v(0.9,0.2,0.1),color_mix:1 } };
            assert(decal::place(s,p) == "");
        }
    } else if mode == 2 {
        // Extreme triplanar tile scale that overflows f32 products.
        instance(s,qid,at(v(2,0,0)),Material { albedo:v(0.8,0.7,0.6),
            projection:triplanar::Mapping { space:triplanar::Space.World,tiles:3e38 } });
        s.camera = Camera { eye:v(2,0,2.5),aim:v(2,0,0),ortho_height:1.4 };
    } else if mode == 3 {
        // Extreme decal projector bounds.
        instance(s,qid,Transform {},Material { albedo:v(0.4,0.5,0.6) });
        let p = decal::Projector { receiver:0,id:1,size:float2 { 1e20,1e20 },
            paint:decal::Paint { color:v(0.8,0.2,0.1),color_mix:1 } };
        assert(decal::place(s,p) == "");
    } else if mode == 4 {
        // Extreme instance scale on a projection receiver.
        instance(s,qid,Transform { scale:v(1e-15,1,1) },Material { albedo:v(0.4,0.5,0.6),
            projection:triplanar::Mapping { space:triplanar::Space.Object } });
    } else if mode == 5 {
        // Decal on a cloth surface, exercising both optional sections.
        instance(s,qid,Transform {},Material { albedo:v(0.4,0.5,0.6),sheen_color:v(0.9,0.8,0.7),sheen_roughness:0.4 });
        let p = decal::Projector { receiver:0,id:1,size:float2 { 0.4,0.4 },
            paint:decal::Paint { color:v(0.9,0.2,0.1),color_mix:1 } };
        assert(decal::place(s,p) == "");
    } else if mode == 6 {
        // Exceeds total WebGPU decal cap (4096) while staying under per-receiver cap (256).
        let mat = add_material(s,Material { albedo:v(0.4,0.5,0.6),roughness:0.5 });
        for r in 17 {
            instance(s,qid,at(v(r*1.5,0,0)),mat);
        }
        for r in 17 {
            for i in 242 {
                let p = decal::Projector { receiver:r as i32,id:i as i32,size:float2 { 0.05,0.05 },
                    paint:decal::Paint { color:v(0.9,0.2,0.1),color_mix:1 } };
                assert(decal::place(s,p) == "");
            }
        }
    }
}

fn draw(s: Scene&, f: Frame) {
    let mode = f.param("mode") as i64;
    if mode > 0 { draw_limit(s,mode); return; }
    let pose = f.number;
    let moved = pose == 1;
    let clean = pose == 2;
    let paint,rgba,bump,orm,green,proc = make_textures(s,moved);

    // 0: Mirrored, rotated, non-uniformly scaled, vertex-colored decal receiver.
    var card = Mesh {};
    panel(card);
    for uv,i in card.uvs {
        assert(paint_vertex(card,i,float4 { 0.72+0.25*uv.x,0.88,0.76+0.2*uv.y,1 }));
    }
    let card_id = add_mesh(s,card);
    let shared_mat = add_material(s,Material {
        albedo:v(0.16,0.22,0.30),roughness:0.65,metallic:0.15,
        specular:0.7,specular_color:v(0.75,0.9,1.0),
    });
    let shift: f32 = if moved { 0.14 } else { 0.0 };
    instance(s,card_id,Transform {
        translation:v(-1.15+shift,0.65,0.1),
        rotation:spin(v(0,1,0),0.22+(if moved { 0.25 } else { 0.0 })),
        scale:v(-1.1,0.95,1.0),
    },shared_mat);

    // 1: Unmarked twin sharing shared_mat (must stay unaffected by decals on receiver 0).
    // Also tilted away as a back-face check on instance 2.
    instance(s,card_id,Transform { translation:v(-1.15,-0.55,0.1),scale:v(0.8,0.65,1) },shared_mat);

    // 2: Back-facing panel with a decal on its front face (camera sees rear -> must stay unmarked).
    instance(s,card_id,Transform {
        translation:v(1.25,-0.55,0.1),rotation:spin(v(0,1,0),3.14159265),scale:v(0.75,0.65,1),
    },shared_mat);

    // 3: Object-space triplanar rounded box with negative scale, UV transform, normal map, ORM, AO,
    // AND a projected decal stacked on top of triplanar.
    var rock_box = Mesh {};
    rounded_box(rock_box,v(0.95,0.95,0.85),0.14,4);
    rock_box.uvs.clear();
    let tri_obj = add_material(s,Material {
        albedo:float3_1,roughness:1,metallic:1,emission:v(0.06,0.03,0.02),
        texture:proc,uv_scale:float2 { -1.25,0.9 },uv_offset:float2 { 0.11,-0.07 },uv_rotation:0.38,
        normal_texture:bump,normal_scale:1.25,metallic_roughness_texture:orm,emission_texture:paint,
        occlusion_texture:orm,occlusion_strength:0.75,
        projection:if clean { triplanar::Mapping {} } else {
            triplanar::Mapping { space:triplanar::Space.Object,tiles:1.35,sharpness:6,
                offset:v(0.2,-0.1,0.15),y_color:green }
        },
    });
    instance(s,add_mesh(s,rock_box),Transform {
        translation:v(0.05,0.62+shift*0.4,0.05),
        rotation:spin(unit(v(0.3,1,0.2)),0.45+(if moved { 0.35 } else { 0.0 })),
        scale:v(-1.05,0.92,1.0),
    },tri_obj);

    // 4: Back-facing Object-space triplanar normal-mapped quad (tests back-face normal reflection).
    var plain = Mesh {};
    panel(plain);
    let plain_id = add_mesh(s,plain);
    instance(s,plain_id,Transform {
        translation:v(0.05,-0.55,0.1),rotation:spin(v(0,1,0),3.14159265),scale:v(0.85,0.65,1),
    },tri_obj);

    // 5: World-space triplanar sphere with x/y/z color overrides and high sharpness.
    var orb = Mesh {};
    sphere(orb,0.48,3);
    orb.uvs.clear();
    let tri_world = add_material(s,Material {
        albedo:float3_1,roughness:0.48,metallic:0.15,normal_texture:bump,normal_scale:0.9,
        projection:if clean { triplanar::Mapping {} } else {
            triplanar::Mapping { space:triplanar::Space.World,tiles:1.6,sharpness:18,
                offset:v(0.15,0.05,-0.2),x_color:paint,y_color:green,z_color:proc }
        },
    });
    instance(s,add_mesh(s,orb),Transform { translation:v(1.22+shift*0.5,0.62,0.05) },tri_world);

    // 6: Metallic mirror reflecting an emissive decal on instance 7 (behind camera).
    instance(s,plain_id,Transform { translation:v(0.05,-0.02,-0.55),scale:v(3.1,1.45,1) },
             Material { albedo:v(0.92,0.92,0.92),metallic:0.95,roughness:0.06 });
    instance(s,plain_id,Transform {
        translation:v(0.05,0.02,4.4),rotation:spin(v(0,1,0),3.14159265),scale:v(1.8,1.2,1),
    },Material { albedo:v(0.05,0.05,0.05),roughness:0.8 });

    if !clean {
        // Stacked decals on receiver 0: order -1 (Alpha mask + color_map + mapped normal),
        // order 0 (Green mask + constant extreme-scale normal + roughness/metallic),
        // order 1 (Blue mask + edge fade + emission + opacity).
        let k: f32 = 1e30;
        assert(decal::place(s,decal::Projector {
            receiver:0,id:5,order:-1,center:v(-0.08,0.04,0),size:float2 { 0.72,0.72 },
            behind:0.08,ahead:0.08,mask:rgba,channel:ScalarChannel.Alpha,
            paint:decal::Paint { color_mix:1,color_map:paint,metallic:0.82,metallic_mix:0.9,
                normal_mix:0.85,normal_map:bump },
        }) == "");
        assert(decal::place(s,decal::Projector {
            receiver:0,id:9,order:0,center:v(0.14,-0.08,0),outward:v(0,0,k),up:v(0,k,0),
            size:float2 { 0.56,0.52 },behind:0.08,ahead:0.08,opacity:0.85,edge:0.18,
            mask:rgba,channel:ScalarChannel.Green,
            paint:decal::Paint { color:if moved { v(0.9,0.75,0.15) } else { v(0.15,0.85,0.9) },
                color_mix:0.8,roughness:0.12,roughness_mix:1,
                normal:v(0.5*k,0.35*k,0.8*k),normal_mix:0.9 },
        }) == "");
        assert(decal::place(s,decal::Projector {
            receiver:0,id:2,order:1,center:v(-0.18,-0.16,0),size:float2 { 0.42,0.42 },
            behind:0.08,ahead:0.08,opacity:0.75,edge:0.22,mask:rgba,channel:ScalarChannel.Blue,
            paint:decal::Paint { emission:v(0.8,0.35,0.05),emission_mix:0.9 },
        }) == "");
        // Decal on receiver 2's front face (facing away from camera -> invisible from rear).
        assert(decal::place(s,decal::Projector {
            receiver:2,id:1,size:float2 { 0.8,0.8 },behind:0.2,ahead:0.2,
            paint:decal::Paint { color:v(1,0,0),color_mix:1 },
        }) == "");
        // Combined triplanar + decal on receiver 3 (with angle cutoff & Red mask).
        assert(decal::place(s,decal::Projector {
            receiver:3,id:7,center:v(0,0,0.42),outward:v(0,0,1),up:v(0,1,0),
            size:float2 { 0.68,0.68 },behind:0.35,ahead:0.15,cutoff_deg:42,edge:0.12,
            mask:rgba,channel:ScalarChannel.Red,
            paint:decal::Paint { color:v(0.98,0.82,0.18),color_mix:0.9,
                roughness:0.15,roughness_mix:0.85,normal:v(0.4,-0.3,0.85),normal_mix:0.7 },
        }) == "");
        // Emissive decal on receiver 7 reflected in mirror (instance 6) on bounces >= 2.
        assert(decal::place(s,decal::Projector {
            receiver:7,id:1,size:float2 { 1.1,0.7 },behind:0.1,ahead:0.1,edge:0.15,
            paint:decal::Paint { emission:v(1.6,0.45,0.12),emission_mix:1 },
        }) == "");
    }

    s.camera = Camera { eye:v(0.05,0.08,3.6),aim:v(0.05,0.04,0.0),fov:34 };
    point_light(s,v(-1.8,2.2,2.6),v(36,33,30));
    directional(s,unit(v(0.4,-0.6,-0.5)),1.5,v(1.8,1.7,1.5));
    s.environment = v(0.06,0.09,0.14);
}

fn main() {
    if args().len == 1 {
        let options = [Param { "mode",0,0,6 }];
        for i in [0,2] {
            var s = Scene {};
            draw(s,Frame { i,(i as f32)/24,24,3,options[..] });
            assert(validate(s) == "");
            assert(gpu_preview::wgpu_projection_limits(s) == "");
            var maps: float4[>..] = [float4_0];
            let base = gpu_preview::wgpu_pack_projections(s,maps);
            if i == 0 {
                assert(base == 1 && maps[2].x == s.decals.len && maps[2].y == maps.len-1);
                assert((maps.len-1)%4 == 0);
            } else { assert(base == 0 && maps.len == 1); }
        }
        print("WebGPU projection layout passed");
        return;
    }
    film(Film { title:"WebGPU Projection",frames:3,fps:24,
        params:[Param { "mode",0,0,6 }] },draw);
}
