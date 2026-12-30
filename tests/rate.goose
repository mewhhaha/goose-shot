import shot from "../src";

// Emissive panels isolate visibility from shading. Neither a sliver of
// the right panel nor the environment may borrow the left panel's color.
fn test_coverage() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, fov: 50, aperture: 0.04, focus: 2.8 };
    s.environment = v(0,0,1);
    var m = Mesh {};
    panel(m);
    let id = add_mesh(s,m);
    instance(s,id,at(v(-0.88,0,0)),Material { emission: v(1,0,0) });
    instance(s,id,Transform { translation: v(0.13,0,0.02), scale: v(0.035,0.7,1) },
             Material { emission: v(0,1,0) });
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    for k in [1,2,3,4,5,15,16,17,31,33,65] {
        var cfg = Render { width: k, height: k, spp: 5 };
        render(s,cfg,a);
        for n in [2,4] {
            cfg.shade_block = n;
            cfg.jobs = 3;
            render(s,cfg,b);
            assert(a == b);
        }
    }
    var red = 0;
    var green = 0;
    var blue = 0;
    for p in a {
        if p.x > 0.0 { red += 1; }
        if p.y > 0.0 { green += 1; }
        if p.z > 0.0 { blue += 1; }
        assert(abs(p.x+p.y+p.z-1) < 0.00001);
    }
    assert(red > 0 && green > 0 && blue > 0);
}

fn test_lighting() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, fov: 50 };
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material {});
    area_light(s,v(-1,2,2),float3_0,v(0,1,0),2,2,rgb(37));
    var cfg = Render { width: 83, height: 67, spp: 4, bounces: 3 };
    var full: float3[>..] = [];
    var preview: float3[>..] = [];
    var other: float3[>..] = [];
    render(s,cfg,full);
    for n in [2,4] {
        cfg.shade_block = n;
        cfg.jobs = 1;
        render(s,cfg,preview);
        assert(full != preview);
        var energy: f32 = 0;
        var target: f32 = 0;
        for p,i in preview {
            assert(finite3(p) && nonnegative(p));
            energy += luminance(p);
            target += luminance(full[i]);
        }
        assert(abs(energy-target) < 0.05*target);
        cfg.jobs = 4;
        render(s,cfg,other);
        assert(preview == other);
        cfg.interpolate = false;
        render(s,cfg,other);
        assert(full == other);
        cfg.interpolate = true;
    }

    // Mapped receivers, sharp lobes and transmitting objects shade
    // independently, even when the per-sample paths are stochastic.
    let map = pattern_texture(s,Pattern { kind: PatternKind.Checker, scale: rgb(8) });
    let sky, err = texture_linear(s,2,2,[v(1,0,0),v(0,1,0),float3_0,v(0,0,1)]);
    assert(err.len == 0);
    s.environment_texture = sky;
    for mat in [Material { texture: map }, Material { roughness: 0.08 },
                Material { clearcoat: 0.1, coat_roughness: 0.05 }, Material { transmission: 0.8 }] {
        s.materials[0] = mat;
        assert(validate(s) == "");
        cfg.shade_block = 1;
        render(s,cfg,full);
        cfg.shade_block = 4;
        render(s,cfg,other);
        assert(full == other);
    }
    s.materials[0] = Material {};
    for pass in [Pass.Depth,Pass.Object,Pass.Position,Pass.Normal] {
        cfg.pass = pass;
        cfg.shade_block = 1;
        render(s,cfg,full);
        cfg.shade_block = 4;
        render(s,cfg,other);
        assert(full == other);
    }
}

// Compare the single point-light kernel to the general integrator.
// The block path shades mapped and sharp materials at every sample.
fn test_mapped_point() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, fov: 50, aperture: 0.06, focus: 2.8 };
    var m = Mesh {};
    panel(m);
    let id = add_mesh(s,m);
    let image, err = texture_linear(s,2,2,[v(0.9,0.3,1),v(0.7,0.9,0.8),v(0.1,0.5,1),v(0.5,0.5,1)]);
    assert(err.len == 0);
    let map = pattern_texture(s,Pattern { kind: PatternKind.Checker, scale: rgb(7) });
    s.environment_texture = image;
    instance(s,id,Transform {},Material {});
    instance(s,id,Transform { translation: v(0.15,0,0.5), scale: v(0.2,0.4,1) },
             Material { transmission: 0.25, texture: map });
    point_light(s,v(1,1,1.8),v(18,23,11));
    var full: float3[>..] = [];
    var general: float3[>..] = [];
    for mat in [Material { roughness: 0.08 }, Material { normal_texture: image },
                Material { metallic: 0.7, metallic_roughness_texture: image },
                Material { emission: rgb(0.2), emission_texture: image },
                Material { metallic: 0.4, emission: rgb(0.2), clearcoat: 0.5, texture: map,
                           normal_texture: image, metallic_roughness_texture: image, emission_texture: image }] {
        s.materials[0] = mat;
        assert(validate(s) == "");
        for spp in [1,4] {
            var cfg = Render { width: 83, height: 67, spp: spp, bounces: 1 };
            render(s,cfg,full);
            cfg.shade_block = 4;
            cfg.jobs = 3;
            render(s,cfg,general);
            assert(full == general);
        }
    }
}

fn test_filter() {
    // At block spacing, a shared impulse should have support only
    // inside its own block. The ordinary filter sees many matches.
    var field = [float3_0; 13*13];
    for y in 4..8 { for x in 4..8 { field[y*13+x] = float3_1; } }
    let g = Grade { curve: Curve.Linear, denoise: 1.0 };
    var dst: u8[>..] = [];
    develop(field,13,13,g,dst);
    assert(dst[3*(6*13+6)] == 255);
    develop(field,13,13,g,dst,1,4);
    for p in dst { assert(p == 0); }
    for n in [2,4] {
        for k in 1..6 {
            let grade = Grade { curve: Curve.Linear, denoise: 0.95, denoise_passes: k };
            develop([float3_1; 6],2,3,grade,dst,2,n);
            for p in dst { assert(p == 255); }
        }
    }
}

fn main() {
    test_coverage();
    test_lighting();
    test_mapped_point();
    test_filter();
    print("shared shading tests passed");
}
