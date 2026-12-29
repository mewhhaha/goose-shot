// Kinetic. A jointed instrument sweeps a glowing lens over a dial.
// All motion is a function of sample time, including the flex of the cable.
import shot from "../src";

let shoulder = float3 { -1.17, 0.665, 0 };
let upper: f32 = 1.49;
let lower: f32 = 1.55;
let brass = Material { albedo: float3 { 0.85, 0.48, 0.17 }, metallic: 0.79, roughness: 0.26 };
let graphite = Material { albedo: float3 { 0.024, 0.044, 0.065 }, metallic: 0.3, roughness: 0.32 };
let enamel = Material { albedo: float3 { 0.72, 0.061, 0.017 }, clearcoat: 0.38, roughness: 0.28 };
let ivory = Material { albedo: float3 { 0.82, 0.69, 0.49 }, clearcoat: 0.27, roughness: 0.33 };

fn casing(s: Scene&, xf: Transform, size: float3, bevel: f32, material: Material) {
    var m = Mesh {};
    rounded_box(m, size, bevel, 3);
    instance(s, add_mesh(s, m), xf, material);
}

fn disc(s: Scene&, xf: Transform, radius: f32, height: f32, material: Material) {
    var m = Mesh {};
    cylinder(m, radius, height, 48, true);
    instance(s, add_mesh(s, m), xf, material);
}

fn platform(s: Scene&) {
    casing(s, at(v(0,0.077,0)), v(3.92,0.154,1.66), 0.065, graphite);
    casing(s, at(v(0,0.148,0)), v(3.79,0.025,1.54), 0.01, brass);
    casing(s, at(v(0,0.17,0)), v(3.75,0.03,1.50), 0.013, graphite);
    let pivot = v(shoulder.x, 0, 0);
    disc(s, at(pivot + v(0,0.211,0)), 0.462, 0.052, brass);
    var foot = Mesh {};
    let profile = [float2 { 0.45,0.237 }, float2 { 0.45,0.283 }, float2 { 0.428,0.31 },
                   float2 { 0.31,0.352 }, float2 { 0.24,0.412 }, float2 { 0.22,0.46 },
                   float2 { 0,0.46 }];
    lathe_profile(foot, profile, 64, 54.0, true);
    instance(s, add_mesh(s, foot), at(pivot), enamel);
    disc(s, at(pivot + v(0,0.48,0)), 0.219, 0.04, brass);
    casing(s, at(pivot + v(0,0.566,0)), v(0.359,0.17,0.32), 0.04, graphite);

    let dial = v(1.02,0.212,0);
    disc(s, at(dial), 0.705, 0.055, brass);
    disc(s, at(dial + v(0,0.031,0)), 0.675, 0.012, Material {
        albedo: v(0.024,0.109,0.125), roughness: 0.39
    });
    var stroke = Mesh {};
    box(stroke, v(0.016,0.006,0.069));
    let tick = add_mesh(s, stroke);
    for i in 36 {
        let q = spin(v(0,1,0), i * 0.174532925);
        let major = i%3 == 0;
        let p = rotate(q, v(0,0.039, if major { 0.571 } else { 0.604 }));
        instance(s, tick, Transform { dial+p, q, if major { v(1.6,1,2.0) } else { float3_1 } }, ivory);
    }
    var circle = Mesh {};
    torus(circle, 0.421, 0.005, 64, 6);
    instance(s, add_mesh(s, circle), at(dial+v(0,0.038,0)), brass);
    disc(s, at(dial+v(0,0.04,0)), 0.045, 0.012, brass);
}

fn link(s: Scene&, arm: const rig::Skeleton&, id: i32, span: f32, material: Material) {
    let center = v(0.5*span,0,0);
    casing(s, rig::place(arm,id,at(center)), v(span,0.219,0.183), 0.058, material);
    casing(s, rig::place(arm,id,at(center+v(0,0,0.092))), v(span-0.44,0.052,0.011), 0.005, graphite);
    casing(s, rig::place(arm,id,at(center+v(0,0,0.098))), v(span-0.48,0.018,0.005), 0.002, brass);
}

fn hub(s: Scene&, arm: const rig::Skeleton&, id: i32, r: f32) {
    let q = spin(v(1,0,0), 1.57079633);
    disc(s, rig::place(arm,id,Transform { rotation: q }), r, 0.265, graphite);
    disc(s, rig::place(arm,id,Transform { translation: v(0,0,0.141), rotation: q }), r*0.83, 0.027, brass);
    disc(s, rig::place(arm,id,Transform { translation: v(0,0,0.158), rotation: q }), r*0.61, 0.020, graphite);
    disc(s, rig::place(arm,id,Transform { translation: v(0,0,0.173), rotation: q }), r*0.32, 0.014, brass);
}

// The tube is modeled in rest space along +X. Its two attachment points
// follow the links exactly. Only the loop at the elbow has mixed weights.
fn cable(s: Scene&, arm: const rig::Skeleton&, a: i32, b: i32, slack: f32) {
    var path: float3[>..] = [];
    for i in 41 {
        let t: f32 = i / 40.0;
        let height = 0.065 + 0.137 * min(1.0, 7.0*min(t,1.0-t));
        path.push(shoulder + v(0.24 + t*(upper+lower-0.48), height, -0.035));
    }
    var rest = Mesh {};
    sweep(rest, path, 0.019, 8, false);
    var weights: rig::Weights[>..] = [];
    var bulge: rig::Delta[>..] = [];
    for p,i in rest.positions {
        let dx = p.x - shoulder.x - upper;
        weights.push(rig::pair(a,b,ease(ramp(dx,-0.36,0.36),Ease.Smooth)));
        if abs(dx) < 0.58 {
            let h = 0.105 * ease(1.0-abs(dx)/0.58, Ease.Smooth);
            bulge.push(rig::Delta { vertex: i, position: v(0,h,0) });
        }
    }
    var live = Mesh {};
    rig::skin(live, rest, arm, weights, [rig::Morph { bulge[..], slack }]);
    instance(s, add_mesh(s, live), Transform {}, brass);
}

fn lens(s: Scene&, arm: const rig::Skeleton&, tip: i32, power: f32) {
    disc(s, rig::place(arm,tip,at(v(0,-0.156,0))), 0.047, 0.185, graphite);
    let center = rig::place(arm,tip,at(v(0,-0.445,0))).translation;
    let q = spin(v(1,0,0), 1.57079633);
    var rim = Mesh {};
    torus(rim, 0.258, 0.022, 56, 10);
    instance(s, add_mesh(s,rim), rig::place(arm,tip,Transform { translation: v(0,-0.445,0), rotation: q }), brass);
    disc(s, rig::place(arm,tip,at(v(0,-0.225,0))), 0.027, 0.105, brass);
    var bulb = Mesh {};
    uv_sphere(bulb, 0.188, 40, 20);
    instance(s, add_mesh(s,bulb), at(center), Material {
        albedo: v(0.81,0.23,0.019), roughness: 0.225,
        emission: v(1.8,0.42,0.052)*power, clearcoat: 0.31
    });
    point_light(s, center+v(0,-0.197,0), v(0.46,0.127,0.021)*power);
}

fn draw(s: Scene&, f: Frame) {
    platform(s);
    let phase = f.time*2.0943951;
    let yaw = spin(v(0,1,0), 0.148 * trig::sin(phase));
    var arm = rig::Skeleton {};
    let mast = rig::joint(arm, -1, shoulder);
    let a = rig::joint(arm, mast, float3_0);
    let b = rig::joint(arm, a, v(upper,0,0));
    let tip = rig::joint(arm, b, v(lower,0,0));
    let slide = f.param("travel") * trig::cos(phase);
    let rise = 0.67 + 0.20*trig::sin(phase) + 0.076*trig::cos(2*phase);
    let target = shoulder + rotate(yaw, v(2.19+slide, rise, 0));
    arm.joints[mast].delta.rotation = yaw;
    let reached = rig::reach(arm, tip, target, shoulder+v(0,3,0));
    assert(reached);
    let left = rig::Pose { rotation: spin(v(0,1,0), -0.31) };
    let right = rig::Pose { rotation: spin(v(0,1,0), 0.42) };
    let keys = [Key<rig::Pose> { time: 0, value: left }, Key<rig::Pose> { time: 1.5, value: right },
                Key<rig::Pose> { time: 3, value: left }];
    rig::orient(arm, tip, rig::sample(f.time, keys).rotation);
    link(s, arm, a, upper, enamel);
    link(s, arm, b, lower, ivory);
    hub(s, arm, a, 0.191);
    hub(s, arm, b, 0.158);
    hub(s, arm, tip, 0.124);
    cable(s, arm, a, b, 0.5-0.5*trig::cos(phase));
    lens(s, arm, tip, f.param("glow"));

    var studio = Mesh {};
    cyclorama(studio, 24, 6, -3.4, 1.8, 8.0);
    instance(s, add_mesh(s,studio), Transform {}, Material { albedo: v(0.27,0.36,0.345), roughness: 0.82 });
    let aim = v(0,1.025,0);
    let eye = v(1.61+0.38*trig::sin(phase), 2.64, 5.84);
    s.camera = Camera { eye: eye, aim: aim, fov: 31.0, focus: distance(eye,aim) };
    area_light(s, v(-2.95,4.35,3.8), aim, v(0,1,0), 2.4, 2.9, v(201,176,139));
    area_light(s, v(0.95,2.9,-1.45), v(0.85,2.06,1.45), v(0,1,0), 1.1, 1.9, v(61,82,91));
    area_light(s, v(3.6,2.1,3.8), aim, v(0,1,0), 2.8, 2.8, v(30,34,41));
}

fn main() {
    film(Film {
        title: "Kinetic", frames: 90, fps: 30,
        params: [Param { "travel", 0.406, 0.0, 0.55 }, Param { "glow", 1.0, 0.0, 2.0 }],
        grade: Grade { vignette: 0.13, bloom: 0.08, bloom_radius: 18.0, denoise: 0.86, denoise_range: 0.35 }
    }, draw);
}
