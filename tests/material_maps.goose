import shot from "../src";

fn single(s: Scene&, c: float3) -> i32 {
    let index, err = texture_linear(s,1,1,[c]);
    assert(err.len == 0);
    index
}

fn center(s: const Scene&, pass: Pass, jobs: i64 = 1, bounces: i64 = 1) -> float3 {
    var out: float3[>..] = [];
    render(s,Render { width: 61, height: 45, spp: 1, pass: pass, jobs: jobs, bounces: bounces },out);
    out[out.len / 2]
}

fn verify_maps() {
    var s = Scene {};
    s.environment = float3_0;
    s.camera = Camera { eye: v(0,0,3), aim: float3_0 };
    var wall = Mesh {};
    panel(wall);
    let bump = single(s,v(0.8,0.5,0.9));
    let surface = single(s,v(0.01,0.5,0.25));
    let base = single(s,v(0.3,1,0.7));
    let glow = single(s,v(0.5,0.25,1));
    let paint = Material {
        albedo: v(0.5,0.75,0.875), roughness: 0.8, metallic: 0.4,
        emission: v(0.2,0.8,0.6), texture: base, normal_texture: bump,
        metallic_roughness_texture: surface, emission_texture: glow,
    };
    instance(s,add_mesh(s,wall),Transform {},paint);
    assert(validate(s) == "");
    assert(distance(center(s,Pass.Normal),v(0.8,0.5,0.9)) < 0.00001);
    assert(distance(center(s,Pass.Geometric),v(0.5,0.5,1)) < 0.00001);
    assert(distance(center(s,Pass.Roughness),rgb(0.4)) < 0.00001);
    assert(distance(center(s,Pass.Metallic),rgb(0.1)) < 0.00001);
    let color = v(0.15,0.75,0.6125);
    let emission = v(0.1,0.2,0.6);
    assert(distance(center(s,Pass.Albedo),color) < 0.00001);
    assert(distance(center(s,Pass.Emission),emission) < 0.00001);
    assert(distance(center(s,Pass.Beauty),emission) < 0.00001);
    point_light(s,v(0,0,3),rgb(23));
    let lit = center(s,Pass.Beauty);
    assert(lit == center(s,Pass.Beauty,3));
    s.materials[0].normal_scale = -1;
    assert(distance(center(s,Pass.Normal),v(0.2,0.5,0.9)) < 0.00001);
    s.materials[0].normal_scale = 0;
    let flat = center(s,Pass.Beauty);
    assert(distance(lit,flat) > 0.02);
    // Packed map and Albedo/Emission LUTs must agree with the equivalent
    // constants in both a direct and an indirect path.
    s.materials[0] = Material { albedo: color, metallic: 0.1, roughness: 0.4, emission: emission };
    assert(distance(flat,center(s,Pass.Beauty)) < 0.00001);
    assert(distance(flat,center(s,Pass.Beauty,2,2)) < 0.00001);
    s.materials[0] = paint;
    s.instances[0].transform.scale.x = -1.0;
    assert(distance(center(s,Pass.Normal),v(0.2,0.5,0.9)) < 0.00001);
    for &uv in s.uvs { uv = float2_0; }
    assert(distance(center(s,Pass.Normal),v(0.5,0.5,1.0)) < 0.00001);
    s.materials[0].emission_texture = 44;
    assert(validate(s) != "");
}

fn main() {
    verify_maps();
    print("material map tests passed");
}
