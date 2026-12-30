import bake_texture from "../src";
import bake_texture.mesh;
import bake_texture.interchange;

fn center(i: i64, width: i64, height: i64) -> float2 {
    float2 { (i%width + 0.5)/width, (i/width + 0.5)/height }
}

fn check_checker() {
    var s = Scene {};
    var m = Mesh {};
    box(m, float3_1); // All six sides use the same UV chart.
    let map = pattern_texture(s, Pattern {
        kind: PatternKind.Checker, a: v(1,0,0), b: v(0,0,1), scale: v(3,2,1),
    });
    let original = Material {
        texture: map, albedo: v(0.75,0.5,0.25), roughness: 0.27, clearcoat: 0.3,
        uv_scale: float2 { 2,0.5 }, uv_offset: float2 { 0.13,-0.25 }, uv_rotation: 0.4,
    };
    instance(s, add_mesh(s, m), Transform {}, original);
    let id, err = bake_texture(s, 0, 16, 8);
    assert(err == "" && id == 1 && s.texels.len == 128);
    assert(s.materials.len == 1 && s.materials[0].texture == id);
    let baked = s.materials[0];
    assert(baked.albedo == original.albedo && baked.roughness == original.roughness);
    assert(baked.clearcoat == original.clearcoat && baked.uv_scale == float2_1);
    assert(baked.uv_offset == float2_0 && baked.uv_rotation == 0.0);
    for i in s.texels.len {
        let uv = center(i, 16, 8);
        let expected = material_color(s, original, uv, float3_0);
        assert(expected == material_color(s, baked, uv, float3_0));
    }

    var copy = Scene {};
    let file = "build/baked-checker.glb";
    assert(save_scene(s, file) == "" && load_scene(copy, file) == "");
    assert(copy.textures.len == 1 && copy.materials[0].texture == 0);
    assert(copy.texels == s.texels && copy.materials[0].albedo == original.albedo);
    assert(copy.uvs == s.uvs && copy.faces == s.faces);
}

fn check_world() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    // A nonzero vertex base exercises global face indices. The unrelated
    // image and shared material must survive baking just the second panel.
    let other = add_mesh(s, m);
    let mesh = add_mesh(s, m);
    let sky, loaded = texture_linear(s, 1, 1, [v(2,3,4)]);
    assert(sky == 0 && loaded == "");
    s.environment_texture = sky;
    let noise = pattern_texture(s, Pattern { kind: PatternKind.Noise, seed: 39, a: v(0.2,0,0) });
    let original = Material { texture: noise, albedo: v(0.25,0.75,1) };
    instance(s, other, Transform {}, original);
    let xf = Transform { v(1,2,-3.0), floatq { 0,0,0.6,0.8 }, v(-2.0,3,1) };
    s.instances.push(Instance { mesh, 0, xf });
    let id, err = bake_texture(s, 1, 17, 17, 0);
    assert(err == "" && id == 2 && s.materials.len == 2);
    assert(s.texels.len == 290 && s.texels[0] == v(2,3,4) && s.environment_texture == 0);
    assert(s.instances[0].material == 0 && s.materials[0] == original);
    assert(s.instances[1].material == 1 && s.materials[1].texture == id);
    for i in 289 {
        let uv = center(i, 17, 17);
        let local = v(uv.x-0.5, 0.5-uv.y, 0);
        let p = rotate(xf.rotation, local*xf.scale) + xf.translation;
        let expected = material_color(s, original, uv, p);
        let actual = material_color(s, s.materials[1], uv, p);
        assert(distance(expected, actual) < 0.00001);
    }
    assert(validate_textures(s) == "");
}

fn check_padding() {
    var m = Mesh {};
    panel(m);
    // Occupy only the first texel. Dilation across either repeat seam
    // must reach exactly the requested radius, including diagonal steps.
    for &uv in m.uvs { uv = uv * 0.125; }
    for radius in 4 {
        var s = Scene {};
        let tint = v(1,0.25,0.5);
        let map = pattern_texture(s, Pattern { kind: PatternKind.Wood, a: tint, b: tint });
        instance(s, add_mesh(s, m), Transform {}, Material { texture: map });
        let id, err = bake_texture(s, 0, 8, 8, radius);
        assert(id == 1 && err == "");
        for c, i in s.texels {
            let x = i % 8;
            let y = i / 8;
            let inside = min(x,8-x) <= radius && min(y,8-y) <= radius;
            assert(c == (if inside { tint } else { float3_0 }));
        }
    }
}

fn check_errors() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    let sky, loaded = texture_linear(s, 1, 1, [v(2,3,4)]);
    assert(sky == 0 && loaded == "");
    let wood = pattern_texture(s, Pattern { kind: PatternKind.Wood });
    let original = Material { texture: wood };
    instance(s, add_mesh(s, m), Transform {}, original);
    for args in [int4 { -1,8,8,1 }, int4 { 1,8,8,1 }, int4 { 0,0,8,1 },
                 int4 { 0,8,8,-1 }, int4 { 0,65535,65535,1 }] {
        let id, err = bake_texture(s, args.x, args.y, args.z, args.w);
        assert(id == -1 && err != "");
    }
    // Both failures below occur after partially rasterizing into the tail.
    let face = s.faces[1];
    s.faces[1] = s.faces[0];
    let a, overlap = bake_texture(s, 0, 8, 8);
    assert(a == -1 && overlap != "");
    s.faces[1].x = -1;
    let b, bounds = bake_texture(s, 0, 8, 8);
    assert(b == -1 && bounds != "");
    s.faces[1] = face;
    s.uvs[1].x = -0.5;
    let c, invalid = bake_texture(s, 0, 8, 8);
    assert(c == -1 && invalid != "");
    for &uv in s.uvs { uv = float2_0; }
    let d, empty = bake_texture(s, 0, 8, 8);
    assert(d == -1 && empty != "");
    assert(s.materials.len == 1 && s.materials[0] == original);
    assert(s.textures.len == 2 && s.texels.len == 1 && s.texels[0] == v(2,3,4));
}

// Resetting a shared transform must never shift another texture slot.
fn check_shared_transform() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    let bump, e = texture_rgb(s, 1, 1, [128,128,255], false);
    assert(e == "");
    let checker = pattern_texture(s, Pattern { kind: PatternKind.Checker });
    let original = Material {
        texture: checker, normal_texture: bump, normal_scale: 0.6,
        uv_offset: float2 { 0.25, 0.5 },
    };
    instance(s, add_mesh(s, m), Transform {}, original);
    let bad, err = bake_texture(s, 0, 4, 4);
    assert(bad == -1 && err != "");
    assert(s.materials[0] == original && s.textures.len == 2 && s.texels.len == 1);
    s.materials[0].normal_texture = -1;
    s.materials[0].clearcoat_texture = bump;
    let conflict, issue = bake_texture(s, 0, 4, 4);
    assert(conflict == -1 && issue != "" && s.textures.len == 2);
    s.materials[0] = original;
    s.materials[0].uv_offset = float2_0;
    let id, ok = bake_texture(s, 0, 4, 4);
    assert(id == 2 && ok == "" && s.materials[0].texture == id);
    assert(s.materials[0].normal_texture == bump && s.materials[0].normal_scale == 0.6);
}

fn main() {
    check_checker();
    check_world();
    check_padding();
    check_errors();
    check_shared_transform();
    print("texture bake tests passed");
}
