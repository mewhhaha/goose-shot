// Glide. A porcelain goose and a train of capillary waves.
// Render the cover from the repository root with
// ./goose-shot docs/glide.goose --at f0 --size 1440x960 --spp 64 --still build/glide.png
import shot from "../src";

let neck_lift: f32 = 0.121;
let glaze = Material {
    albedo: float3 { 0.95, 0.875, 0.735 }, roughness: 0.31, clearcoat: 0.46, coat_roughness: 0.126
};
let orange = Material {
    albedo: float3 { 1.0, 0.133, 0.009 }, roughness: 0.29, clearcoat: 0.47, coat_roughness: 0.19
};

fn body(m: Mesh&) {
    // Match points on the chest and back profiles to tilt each cross-section.
    // The third component of the chest profile sets the half width.
    let chest = spline([
        v(-0.2, -0.296, 0.048), v(-0.64, -0.185, 0.382), v(-0.931, 0.02, 0.538),
        v(-1.012, 0.251, 0.573), v(-0.987, 0.449, 0.523), v(-0.86, 0.675, 0.4),
        v(-0.779, 0.841, 0.291), v(-0.752, 0.989, 0.214), v(-0.751, 1.11, 0.186),
        v(-0.797, 1.19, 0.182), v(-0.926, 1.26, 0.229), v(-1.056, 1.378, 0.297),
        v(-1.103, 1.511, 0.331), v(-1.073, 1.662, 0.304), v(-0.979, 1.788, 0.219),
        v(-0.88, 1.842, 0.113), v(-0.766, 1.86, 0.003)
    ], 7, false);
    let back = spline([
        v(0.33, -0.296, 0), v(0.787, -0.19, 0), v(1.116, 0.069, 0),
        v(1.246, 0.387, 0), v(1.185, 0.509, 0), v(0.79, 0.643, 0),
        v(0.281, 0.67, 0), v(-0.138, 0.75, 0), v(-0.31, 0.896, 0),
        v(-0.392, 1.07, 0), v(-0.428, 1.223, 0), v(-0.401, 1.399, 0),
        v(-0.396, 1.539, 0), v(-0.435, 1.684, 0), v(-0.537, 1.794, 0),
        v(-0.635, 1.842, 0), v(-0.759, 1.86, 0)
    ], 7, false);
    var points: float3[>..] = [];
    let ring = mesh_circle(96);
    for a, i in chest {
        let b = back[i];
        for q in ring[..96] {
            let t = (1.0 + q.x)*0.5;
            let y = a.y + (b.y-a.y)*t;
            let lift = neck_lift*ease(ramp(y, 0.81, 1.228), Ease.Smooth);
            points.push(v(a.x + (b.x-a.x)*t, y+lift, -q.y*a.z));
        }
    }
    loft(m, points, 96, LoftOptions { cap: true });
}

// Loft an ellipse through stations along the long axis.
fn shape(m: Mesh&, path: const float3[:], cross_section: const float3[:]) {
    let line = spline(path, 6, false);
    let radii = spline(cross_section, 6, false);
    var points: float3[>..] = [];
    let ring = mesh_circle(52);
    for p, i in line {
        let d = radii[i];
        for q in ring[..52] {
            points.push(v(p.x, p.y+q.x*d.x, p.z+q.y*d.y));
        }
    }
    loft(m, points, 52, LoftOptions { cap: true });
}

fn wings(s: Scene&) {
    var m = Mesh {};
    shape(m, [
        v(-0.452, 0.294, 0.37), v(-0.378, 0.358, 0.478), v(-0.147, 0.388, 0.534),
        v(0.262, 0.401, 0.557), v(0.735, 0.418, 0.458), v(1.128, 0.544, 0.289), v(1.363, 0.723, 0.159)
    ], [
        v(0.015, 0.015, 0), v(0.171, 0.074, 0), v(0.271, 0.115, 0),
        v(0.29, 0.138, 0), v(0.248, 0.127, 0), v(0.134, 0.077, 0), v(0.008, 0.007, 0)
    ]);
    // Three relief feathers emerge from the shoulder and sweep up to the tip.
    for i in 3 {
        let q: f32 = i;
        let y = 0.239 + 0.133*q;
        let z = 0.643-0.035*abs(q-1);
        shape(m, [
            v(-0.15+0.13*q, y+0.04, 0.531), v(0.185+0.10*q, y, 0.625),
            v(0.493+0.132*q, y+0.026, z), v(0.848+0.127*q, y+0.065, 0.493-0.044*q),
            v(1.049+0.127*q, y+0.19, 0.369-0.049*q)
        ], [
            v(0.016, 0.01, 0), v(0.083, 0.05, 0), v(0.086, 0.088, 0),
            v(0.065, 0.084, 0), v(0.007, 0.004, 0)
        ]);
    }
    let id = add_mesh(s, m);
    for side in [-1.0 as f32, 1.0] {
        instance(s, id, Transform { scale: v(1, 1, side) }, glaze);
    }
}

fn features(s: Scene&) {
    var bill = Mesh {};
    shape(bill, [
        v(-1.485, 1.39, 0), v(-1.464, 1.401, 0), v(-1.387, 1.417, 0), v(-1.255, 1.436, 0),
        v(-1.138, 1.477, 0), v(-1.053, 1.489, 0), v(-0.971, 1.481, 0)
    ], [
        v(0.008, 0.014, 0), v(0.039, 0.073, 0), v(0.053, 0.12, 0), v(0.076, 0.135, 0),
        v(0.117, 0.145, 0), v(0.133, 0.147, 0), v(0.074, 0.121, 0)
    ]);
    let up = v(0, neck_lift, 0);
    instance(s, add_mesh(s, bill), at(up), orange);
    var lip = Mesh {};
    shape(lip, [
        v(-1.466, 1.374, 0), v(-1.383, 1.367, 0), v(-1.246, 1.349, 0), v(-1.142, 1.358, 0), v(-1.027, 1.387, 0)
    ], [
        v(0.009, 0.074, 0), v(0.029, 0.104, 0), v(0.039, 0.122, 0), v(0.046, 0.133, 0), v(0.043, 0.098, 0)
    ]);
    instance(s, add_mesh(s, lip), at(up), Material {
        albedo: v(0.923, 0.09, 0.003), roughness: 0.31, clearcoat: 0.29
    });
    // Use one unit sphere for the glass eyes and nostrils.
    var egg = Mesh {};
    uv_sphere(egg, 1, 48, 32);
    let id = add_mesh(s, egg);
    let glass = Material { albedo: v(0.004, 0.002, 0.001), roughness: 0.14, clearcoat: 0.67 };
    for side in [-1.0 as f32, 1.0] {
        let c = v(-0.872, 1.53, 0.287*side);
        instance(s, id, Transform { c+up, spin(v(0, 1, 0), -0.38*side), v(0.071, 0.076, 0.049) }, glass);
        instance(s, id, Transform { v(-1.222, 1.511, 0.083*side)+up, spin(v(0, 0, 1), 0.38), v(0.029, 0.009, 0.013) },
                 Material { albedo: v(0.205, 0.04, 0.008) });
    }
}

fn waves(s: Scene&, phase: f32) {
    var mesh = Mesh {};
    var points: float3[>..] = [];
    // Cluster vertices around the waterline and stretch the back edge
    // far enough for the reflected sky to fill the whole frame.
    for j in 173 {
        let u: f32 = (j-86)/86.0;
        let z = -u*(2.9 + 1.73*u*u + (if u>0.0 { 44.0*u*u*u*u*u*u*u*u } else { 0.0 }));
        for i in 209 {
            let w: f32 = (i-104)/104.0;
            let x = w*(3.46 + w*w*(2.61+35.0*w*w*w*w*w*w));
            let r = sqrt(0.49*x*x+z*z);
            let d = r - 0.74 - 0.058*x;
            let a = 0.026/(1.0+4.4*d*d);
            let h = a*trig::cos(16.0*d-2.0*phase) + 0.0016*trig::sin(12.0*x+9.0*z)*trig::cos(17.0*z-phase);
            points.push(v(x, h, z));
        }
    }
    loft(mesh, points, 209, LoftOptions { closed_u: false });
    instance(s, add_mesh(s, mesh), Transform {}, Material {
        albedo: v(0.006, 0.066, 0.081), roughness: 0.24, ior: 1.333,
        metallic: 0.45, clearcoat: 0.42, coat_roughness: 0.161
    });
}

fn draw(s: Scene&, f: Frame) {
    // Include the interval from the last frame back to the first.
    let cycle: f32 = f.time*f.fps/f.frames;
    let phase: f32 = 6.28318530718*(cycle-floor(cycle));
    waves(s, phase);
    let first = s.instances.len;
    var bird = Mesh {};
    body(bird);
    instance(s, add_mesh(s, bird), Transform {}, glaze);
    features(s);
    wings(s);
    // Move the entire porcelain model about the waterline. The faster
    // wave train lifts it twice for every turn of the slower swell.
    let drift = v(-0.027*trig::sin(phase), 0.016*trig::sin(2*phase), 0);
    let yaw = spin(v(0, 1, 0), 0.054*trig::sin(phase));
    let pitch = spin(v(0, 0, 1), -0.013*trig::sin(2*phase));
    let rock = normalize(mul(yaw, pitch));
    for &part in s.instances[first..] {
        part.transform.translation = drift + rotate(rock, part.transform.translation);
        part.transform.rotation = normalize(mul(rock, part.transform.rotation));
    }
    let aim = v(-0.02, 0.887, 0);
    let eye = v(-2.86, 2.72, 6.3);
    s.camera = Camera { eye: eye, aim: aim, fov: 23.0, focus: distance(eye, aim) };
    // Warm softbox, cool backlight and a narrow catchlight below the bill.
    area_light(s, v(-3.64, 4.96, 2.1), aim, v(0, 1, 0), 2.88, 2.21, v(186, 142, 88));
    area_light(s, v(2.3, 2.74, -2.46), aim, v(0, 1, 0), 2.33, 1.02, v(29, 109, 155));
    area_light(s, v(1.24, 0.85, 3.98), aim, v(0, 1, 0), 3.7, 1.21, v(16, 25, 39));
    s.environment = v(0.019, 0.036, 0.065);
}

fn main() {
    film(Film {
        title: "Glide", frames: 90, fps: 30,
        render: Render { width: 900, height: 600, bounces: 2, jobs: 2, spp: 16 },
        grade: Grade { vignette: 0.32, bloom: 0.14, denoise: 0.94, denoise_range: 0.65, denoise_passes: 3 }
    }, draw);
}
