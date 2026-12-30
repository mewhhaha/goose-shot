import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var bark = Mesh {};
    var leaves = Mesh {};
    let maple = foliage::Tree {
        seed: 2, height: 1.37, radius: 0.1, levels: 3, forks: 5,
        spread: 74, shrink: 0.73, crown_start: 0.44, lift: 0.26,
        lean: float2 { 0.32, -0.08 }, leaves: 14, leaf_length: 0.15,
        leaf_width: 0.082, wind: float2 { 0.062, 0.017 }, hz: 0.31
    };
    assert(foliage::grow(bark,leaves,maple,f.time));
    let root = at(v(-0.30,0.28,0));
    instance(s,add_mesh(s,bark),root,Material { albedo: v(0.18,0.071,0.026), roughness: 0.82 });
    let dye = pattern_texture(s,Pattern {
        kind: PatternKind.Noise, scale: v(2.5,2.1,2.5),
        a: v(0.58,0.004,0.007), b: v(0.96,0.235,0.022)
    });
    instance(s,add_mesh(s,leaves),root,Material {
        texture: dye, albedo: float3_1, roughness: 0.56, emission: v(0.068,0.009,0.001)
    });

    var pot = Mesh {};
    lathe_profile(pot,[float2 { 0,0 },float2 { 0.46,0 },float2 { 0.46,0.05 },
        float2 { 0.61,0.085 },float2 { 0.735,0.28 },float2 { 0.735,0.32 },
        float2 { 0.68,0.32 },float2 { 0.67,0.27 },float2 { 0,0.27 }],64,38,true);
    let oval = Transform { scale: v(1.09,1,0.73) };
    instance(s,add_mesh(s,pot),oval,Material {
        albedo: v(0.019,0.17,0.198), roughness: 0.25, clearcoat: 0.55
    });
    var rim = Mesh {};
    ring(rim,0.728,0.74,0.028,0.003,64);
    instance(s,add_mesh(s,rim),Transform { scale: oval.scale, translation: v(0,0.298,0) },
             Material { albedo: v(0.92,0.59,0.18), metallic: 0.74, roughness: 0.24 });
    var pebble = Mesh {};
    sphere(pebble,1,1);
    let stone = add_mesh(s,pebble);
    instance(s,stone,Transform { scale: v(0.731,0.126,0.49), translation: v(0,0.245,0) },
             Material { albedo: v(0.047,0.072,0.014), roughness: 0.87 });
    let slate = Material { albedo: v(0.081,0.112,0.134), roughness: 0.41 };
    instance(s,stone,Transform { translation: v(0.28,0.354,-0.05), scale: v(0.143,0.086,0.108) },slate);
    instance(s,stone,Transform { translation: v(0.41,0.328,0.049), scale: v(0.081,0.062,0.079) },slate);

    var studio = Mesh {};
    cyclorama(studio,18,8,-4,1.7,9);
    instance(s,add_mesh(s,studio),Transform {},Material { albedo: v(0.026,0.067,0.084) });
    var sun = Mesh {};
    cylinder(sun,1.19,0.035,96,true);
    instance(s,add_mesh(s,sun),Transform {
        translation: v(1.46,1.63,-2.61), rotation: spin(v(1,0,0),1.571)
    },Material { albedo: float3_0, emission: v(1.83,0.89,0.35) });
    let target = v(0,1.24,0);
    area_light(s,v(-2.8,4.7,3.8),target,v(0,1,0),2.3,1.7,v(293,220,170));
    area_light(s,v(3.2,3.4,1.2),target,v(0,1,0),2.6,2.5,v(83,107,162));
    area_light(s,v(0.2,3.5,-1.62),target,v(0,1,0),1.8,1.2,v(107,67,26));
    s.camera = Camera { eye: v(-0.21+0.52*progress(f),1.8,6.89), aim: target, fov: 29 };
}

fn main() {
    film(Film {
        title: "Ember", frames: 72, fps: 24,
        grade: Grade { vignette: 0.28, bloom: 0.12, denoise: 0.91, denoise_range: 0.4, denoise_passes: 2 },
        render: Render { spp: 12, jobs: 4 }
    },draw);
}
