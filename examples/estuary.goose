// Estuary. Two channels weather a limestone ridge. A copper strand passes
// through the lower channel and a lacquered seed floats in the upper one.
import shot from "../src";

var ridge = Mesh {};

// Scaling a sphere by different amounts along each axis gives an ellipsoid.
// Multiplying by the shortest radius bounds the change in distance.
fn pebble(p: float3, center: float3, radii: float3) -> f32 {
    let r = min(radii.x, min(radii.y, radii.z));
    (length((p - center) / radii) - 1.0) * r
}

fn channel(x: f32, y: f32, width: f32, height: f32) -> f32 {
    (length(float2 { x / width, y / height }) - 1.0) * min(width, height)
}

fn limestone(p: float3) -> f32 {
    let shore = pebble(p, v(-0.65, 0.48, 0.04), v(1.34, 0.75, 0.56));
    let bank = pebble(p, v(0.52, 0.66, -0.06), v(1.36, 0.97, 0.61));
    let crest = pebble(p, v(0.72, 1.42, 0.02), v(1.0, 1.11, 0.48));
    let lip = pebble(p, v(-0.25, 1.48, -0.09), v(0.97, 0.60, 0.39));
    let base = sdf::smooth_union(shore, bank, 0.18);
    let form = sdf::smooth_union(base, sdf::smooth_union(crest, lip, 0.16), 0.22);

    let x = p.x + 0.22 * p.z;
    let y = p.y - 0.14 * p.z;
    let low = channel(x + 0.59, y - 0.72 - 0.12 * (x + 0.59), 0.86, 0.41);
    let bend = channel(x + 0.08, y - 1.03, 0.45, 0.45);
    let high = channel(x - 0.84 - 0.19 * (y - 1.71), y - 1.71, 0.43, 0.48);
    let inlet = sdf::smooth_union(low, bend, 0.14);
    let holes = sdf::union(inlet, high);
    return sdf::smooth_intersect(sdf::smooth_subtract(form, holes, 0.19), 0.1 - p.y, 0.06);
}

fn stone(s: Scene&, polish: f32) {
    // All frames share the same solid. The moving camera can start at any time.
    if ridge.positions.len == 0 {
        let grid = sdf::Grid { cells: int3 { 128, 84, 52 }, lipschitz: 1.4 };
        sdf::surface(ridge, v(-2.15, 0, -0.85), v(2.05, 2.7, 0.85), grid) { p => limestone(p) };
    }
    instance(s, add_mesh(s, ridge), Transform {}, Material {
        albedo: v(0.68, 0.57, 0.41), roughness: polish, ior: 1.44
    });
}

// A closed tube with a gently changing section. Its two Z crossings lie
// inside the lower channel and beyond the far left edge of the stone.
fn strand(s: Scene&) {
    var path: SweepPoint[>..] = [];
    for i in 96 {
        let angle = TAU * i / 96.0;
        let x = trig::cos(angle) as f32;
        let z = trig::sin(angle) as f32;
        let p = v(-1.66 + 0.72 * x, 0.655 + 0.12 * x - 0.32 * z, 0.89 * z);
        path.push(SweepPoint { p, 0.081 + 0.025 * z });
    }
    path.push(path[0]);
    var wire = Mesh {};
    sweep(wire, path, 12, false);
    instance(s, add_mesh(s, wire), Transform {}, Material {
        albedo: v(0.79, 0.28, 0.088), metallic: 0.76, roughness: 0.26
    });
}

fn seed(s: Scene&, t: f32) {
    var bead = Mesh {};
    sphere(bead, 0.288, 1);
    let p = v(0.84, 1.71 + 0.05 * trig::sin(t * 2.6), 0.02);
    instance(s, add_mesh(s, bead), at(p), Material {
        albedo: v(0.76, 0.054, 0.014), roughness: 0.28, clearcoat: 0.28, coat_roughness: 0.18
    });
}

fn stage(s: Scene&) {
    var base = Mesh {};
    let profile = [float2 { 0, 0 }, float2 { 0.95, 0 }, float2 { 1, 0.027 },
                   float2 { 1, 0.081 }, float2 { 0.988, 0.10 }, float2 { 0, 0.10 }];
    lathe_profile(base, profile, 112, 55.0, true);
    instance(s, add_mesh(s, base), Transform { scale: v(2.21, 1, 0.92) }, Material {
        albedo: v(0.024, 0.068, 0.071), roughness: 0.28, metallic: 0.22
    });
    var backdrop = Mesh {};
    cyclorama(backdrop, 30, 8, -4.5, 2.4, 10);
    instance(s, add_mesh(s, backdrop), Transform {}, Material {
        albedo: v(0.018, 0.064, 0.074), roughness: 0.78
    });
    let target = v(0, 1.1, 0);
    let up = v(0, 1, 0);
    area_light(s, v(-3.2, 4.7, 3.8), target, up, 2.1, 3.0, v(194, 161, 122));
    area_light(s, v(2.4, 3.7, -1.7), target, up, 1.2, 2.7, v(115, 167, 228));
    point_light(s, v(3, 1.75, 2.2), v(6, 7.8, 10));
    s.environment = v(0.038, 0.09, 0.11);
}

fn draw(s: Scene&, f: Frame) {
    stone(s, f.param("roughness"));
    strand(s);
    seed(s, f.time);
    stage(s);

    let u = ease(ramp(f.time, 0.0, 2.4), Ease.Smooth);
    let angle = -0.46 + 0.8 * u;
    let radius = 6.35 - 0.35 * u;
    let eye = v(radius * trig::sin(angle), 2.18 - 0.35 * u, radius * trig::cos(angle));
    let aim = v(-0.16, 1.11, 0);
    s.camera = Camera { eye: eye, aim: aim, fov: 31.5, focus: distance(eye, aim), aperture: 0.02 };
}

fn main() {
    film(Film {
        title: "Estuary", frames: 72, fps: 30,
        params: [Param { "roughness", 0.48, 0.1, 0.9 }],
        grade: Grade { vignette: 0.12, bloom: 0.016, denoise: 0.85, denoise_range: 0.30 }
    }, draw);
}
