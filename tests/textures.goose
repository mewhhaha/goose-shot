import shot from "../src";

fn close(a: float3, b: float3) -> bool { distance(a, b) < 0.00001 }

fn check_files() {
    var s = Scene {};
    let image = "build/map-test.png";
    let pixels: u8[6] = [10, 11, 128, 0, 255, 64];
    assert(save_rgb(image, 2, 1, pixels) == "");
    let id, err = load_texture(s, image);
    assert(err.len == 0 && id == 0);
    // Values on each side of the sRGB knee, plus mid-gray.
    assert(close(s.texels[0], v(0.00303527, 0.00334654, 0.21586050)));
    assert(close(s.texels[1], v(0.0, 1.0, 0.05126946)));
    let raw, err2 = load_texture(s, image, false);
    assert(err2.len == 0 && raw == 1);
    assert(close(s.texels[2], v(10, 11, 128) / 255.0));

    let linear = [v(0.025, 0.032, 0.18), v(6, 9, 20)];
    let sky = "build/map-test.pfm";
    assert(save_linear(sky, 2, 1, linear) == "");
    assert(load_environment(s, sky, 0.0, 2.0) == "");
    assert(s.environment_texture == 2 && s.texels[4..] == linear);
    assert(close(environment_color(s, v(1, 0, 0)), linear[1] * 2.0));

    // Neither failed file input nor malformed in-memory input can partially
    // extend the texture table or change the previously assigned panorama.
    assert(write_file("build/map-broken.png", "broken"));
    let bad, error = load_texture(s, "build/map-broken.png");
    assert(bad == -1 && error.len > 0);
    assert(load_environment(s, "build/map-broken.png").len > 0);
    assert(load_environment(s, sky, 0.0, -0.5).len > 0);
    let broken, msg = texture_rgb(s, 1, 1, pixels);
    assert(broken == -1 && msg.len > 0);
    let negative, invalid = texture_linear(s, 1, 1, [v(-0.2, 0, 0)]);
    assert(negative == -1 && invalid.len > 0);
    assert(s.textures.len == 3 && s.texels.len == 6);
    assert(s.environment_texture == 2 && s.environment_strength == 2.0);
    assert(validate_textures(s) == "");
}

fn sample(s: const Scene&, m: Material, u: f32, t: f32) -> float3 {
    material_color(s, m, float2 { u, t }, float3_0)
}

fn check_repeat() {
    var s = Scene {};
    let a = v(1, 0, 0);
    let b = v(0, 1, 0);
    let c = v(0, 0, 1);
    let d = float3_1;
    let id, err = texture_linear(s, 2, 2, [a, b, c, d]);
    assert(err.len == 0);
    var m = Material { albedo: float3_1, texture: id };
    assert(sample(s, m, 0.25, 0.25) == a);
    assert(sample(s, m, 0.75, 0.25) == b);
    assert(sample(s, m, 0.25, 0.75) == c);
    assert(sample(s, m, 0.75, 0.75) == d);
    assert(sample(s, m, 0.5, 0.5) == v(0.5, 0.5, 0.5));
    assert(sample(s, m, 0.0, 0.25) == (a + b) * 0.5);
    assert(sample(s, m, 0.25, 1.0) == (a + c) * 0.5);
    assert(sample(s, m, -0.75, 1.75) == c);
    assert(sample(s, m, 12.25, -5.75) == a);

    m.uv_scale = float2 { 2, 3 };
    m.uv_rotation = 1.570796327;
    m.uv_offset = float2 { 0.5, 0.25 };
    assert(close(sample(s, m, 0.25, 0.25), d));
    m.albedo = v(0.2, 0.4, 0.8);
    assert(close(sample(s, m, 0.25, 0.25), m.albedo));
    m.texture = -1;
    assert(sample(s, m, 0.5, 0.5) == m.albedo);
    let single, error = texture_linear(s, 1, 1, [v(2, 1, 0)]);
    assert(error.len == 0);
    m.texture = single;
    assert(sample(s, m, -4.25, 9.73) == v(0.4, 0.4, 0));

    // Filtering takes place after sRGB decoding.
    let bytes: u8[6] = [0, 0, 0, 255, 255, 255];
    let row, msg = texture_rgb(s, 2, 1, bytes);
    assert(msg.len == 0);
    assert(close(sample(s, Material { albedo: float3_1, texture: row }, 0.5, 0.5), float3_1 * 0.5));
}

fn check_panorama() {
    var s = Scene {};
    let north = v(2, 1, 0);
    let south = v(0, 2, 3);
    let west = v(0.25, 0, 0);
    let east = v(0, 0.5, 0);
    let colors = [north, north, west, east, south, south];
    assert(environment_color(s, v(0, 0, 1)) == s.environment);
    let id, err = texture_linear(s, 2, 3, colors);
    assert(err.len == 0);
    s.environment_texture = id;
    // At a pole, V clamps to its nearest row. A panorama still wraps in U.
    assert(close(environment_color(s, v(0, 1, 0)), north));
    assert(close(environment_color(s, v(0, -1.0, 0)), south));
    assert(close(environment_color(s, v(-1.0, 0, 0)), west));
    assert(close(environment_color(s, v(1, 0, 0)), east));
    assert(close(environment_color(s, v(0, 0, -1.0)), (west + east) * 0.5));
    assert(close(environment_color(s, v(0, 0, 1)), (west + east) * 0.5));
    s.environment_rotation = 1.570796327;
    s.environment_strength = 3.0;
    assert(close(environment_color(s, v(0, 0, -5.0)), east * 3.0));
    assert(close(environment_color(s, v(0, 0, 1)), west * 3.0));
    assert(environment_color(s, float3_0) == s.environment);
}

fn check_patterns() {
    var s = Scene {};
    let id = pattern_texture(s, Pattern { kind: PatternKind.Checker });
    var m = Material { albedo: float3_1, texture: id };
    assert(sample(s, m, 0.0, 0.1) == float3_0);
    assert(sample(s, m, 0.8, 0.1) == float3_1);
    assert(sample(s, m, -0.2, 0.1) == float3_1);
    assert(sample(s, m, 0.8, 0.8) == float3_0);
    let q = v(0.5, 0.73, -1.27);
    for kind in [PatternKind.Marble, PatternKind.Wood, PatternKind.Noise] {
        let map = Pattern { kind: kind, seed: 319 };
        m.texture = pattern_texture(s, map);
        let v0 = material_color(s, m, float2_0, q);
        let v1 = material_color(s, m, float2_1, q);
        assert(v0 == v1 && v0.x >= 0.0 && v0.x <= 1.0);
        let v2 = material_color(s, m, float2_0, q + v(0.1, 0.2, 0.3));
        assert(v0 != v2);
        assert(material_color(s, m, float2_0, q * 1.0e30) == map.a);
    }
    let tex = pattern_texture(s, Pattern { kind: PatternKind.Noise, use_uv: true });
    m.texture = tex;
    let n = material_color(s, m, float2_1, q);
    assert(n == material_color(s, m, float2_1, -q));
    assert(n != material_color(s, m, float2_0, q));
    m.texture = pattern_texture(s, Pattern { kind: PatternKind.Noise, seed: 1, use_uv: true });
    assert(n != material_color(s, m, float2_1, q));
    assert(s.texels.len == 0 && validate_textures(s) == "");
}

fn check_errors() {
    var s = Scene {};
    for bad in [Material { clearcoat_texture: 0 }, Material { coat_roughness_texture: -2 },
                Material { transmission_texture: 1 }] {
        s.materials.push(bad);
        assert(validate_textures(s) == "invalid material texture index");
        s.materials.clear();
    }
    s.materials.push(Material { texture: 0 });
    assert(validate_textures(s).len > 0);
    let id = pattern_texture(s, Pattern { kind: PatternKind.Wood });
    assert(validate_textures(s) == "");
    s.environment_texture = id;
    assert(validate_textures(s).len > 0);
    s.environment_texture = -1;
    s.textures.push(Texture.Image { first: 1, width: 1, height: 1 });
    assert(validate_textures(s).len > 0);
    clear_scene(s);
    assert(s.texels.len == 0 && s.textures.len == 0 && s.environment_texture == -1);
    assert(validate_textures(s) == "");
}

// Pin the material UV to a texel center so the mapped and constant BSDFs
// must match, including the selected continuation and terminal lobes.
fn check_layers() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,1), aim: float3_0, fov: 40 };
    s.environment = v(0.9,0.2,0.15);
    var quad = Mesh {};
    panel(quad);
    let coat, a = texture_linear(s, 2,1, [v(0.75,0.25,1),v(0,1,0)]);
    let glass, b = texture_linear(s, 1,1, [v(0.5,0,1)]);
    assert(a == "" && b == "");
    let mapped = Material {
        albedo: v(0.7,0.5,0.3), clearcoat: 1.0, coat_roughness: 0.5, transmission: 0.75,
        uv_scale: float2_0, uv_offset: float2 { 0.25,0.5 },
        clearcoat_texture: coat, coat_roughness_texture: coat, transmission_texture: glass,
    };
    let fixed = Material {
        albedo: mapped.albedo, clearcoat: 0.75, coat_roughness: 0.125, transmission: 0.375,
    };
    instance(s,add_mesh(s,quad),Transform {},mapped);
    assert(validate(s) == "" && !smooth_receiver(mapped));
    let mid = sample_material(s,mapped,float2_1,float3_0);
    assert(mid.clearcoat == fixed.clearcoat && mid.coat_roughness == fixed.coat_roughness);
    assert(mid.transmission == fixed.transmission);
    var actual: float3[>..] = [];
    var expected: float3[>..] = [];
    for mode in 3 {
        s.lights.clear();
        if mode == 0 { point_light(s,v(0.25,0.1,2),rgb(4)); }
        if mode == 1 { area_light(s,v(0,0,2),float3_0,v(0,1,0),1.2,1.2,rgb(4)); }
        let cfg = Render { width: 7, height: 7, spp: 8, bounces: if mode == 2 { 3 } else { 1 } };
        s.materials[0] = mapped;
        render(s,cfg,actual);
        s.materials[0] = fixed;
        render(s,cfg,expected);
        assert(peak(expected[24]) > 0.0 && actual == expected);
    }
}

// A unit panel at Z=0 covers the four central pixels exactly. This also
// checks that the renderer reconstructs UVs in image order after projection.
fn check_render() {
    var s = Scene {};
    s.camera = Camera { eye: v(0, 0, 1), aim: float3_0, fov: 90 };
    var quad = Mesh {};
    panel(quad);
    let bytes: u8[12] = [255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255];
    let image, err = texture_rgb(s, 2, 2, bytes);
    let sky = v(1.5, 0.75, 0.35);
    let panorama, msg = texture_linear(s, 1, 1, [sky]);
    assert(err.len == 0 && msg.len == 0);
    s.environment_texture = panorama;
    s.environment_strength = 2.0;
    let tint = v(0.8, 0.6, 0.4);
    instance(s, add_mesh(s, quad), Transform {}, Material { texture: image, albedo: tint, ior: 1.0 });
    point_light(s, s.camera.eye, float3_1 * 3.14159265);
    assert(validate(s) == "");
    let colors = [v(0.8, 0, 0), v(0, 0.6, 0), v(0, 0, 0.4), tint];
    let indices = [5, 6, 9, 10];
    var cfg = Render { width: 4, height: 4, spp: 1, pass: Pass.Albedo };
    var pixels: float3[>..] = [];
    render(s, cfg, pixels);
    assert(pixels.len == 16 && pixels[0] == float3_0);
    for i, j in indices { assert(close(pixels[i], colors[j])); }

    cfg.pass = Pass.Beauty;
    render(s, cfg, pixels);
    assert(close(pixels[0], sky * 2.0));
    // At each hit, distance^2 is 1 + 0.25^2 + 0.25^2, and cos(theta)=1/d.
    let d2: f32 = 1.125;
    for i, j in indices { assert(close(pixels[i], colors[j] / (d2 * sqrt(d2)))); }

    s.lights.clear();
    cfg.bounces = 2;
    render(s, cfg, pixels);
    // Cosine-weighted sampling on a diffuse surface under a constant sky
    // recovers the exact irradiance in one sample.
    for i, j in indices { assert(close(pixels[i], colors[j] * sky * 2.0)); }
}

fn main() {
    check_files();
    check_repeat();
    check_panorama();
    check_patterns();
    check_errors();
    check_layers();
    check_render();
    print("texture sampling tests passed");
}
