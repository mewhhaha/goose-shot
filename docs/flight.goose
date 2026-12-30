// Flight, an origami goose at blue hour. Four seconds at 24 fps.
// From the repository root, render the homepage still with
// ./goose-shot docs/flight.goose --at f0 --size 1440x960 --spp 64 --still build/flight.png
import shot from "../src";

// Sharp creases need independent face normals.
fn fold(m: Mesh&, a: float3, b: float3, c: float3) {
    let n = unit(cross(b-a, c-a));
    let first = m.positions.len;
    for p in [a, b, c] {
        mesh_vertex(m, p, n, float2_0);
    }
    mesh_face(m, first, first+1, first+2);
}

fn half(paper: Mesh&, bill: Mesh&, side: f32) {
    let throat = v(-1.27, 1.87, 0);
    let chin = v(-1.26, 1.88, 0.12*side);
    let crown = v(-1.18, 2.29, 0);
    let cheek = v(-1.28, 2.21, 0.16*side);
    let brow = v(-1.49, 2.13, 0);
    let c = v(-1.48, 2.01, 0.12*side);
    let lip = v(-1.43, 1.885, 0);
    let tip = v(-1.907, 1.947, 0);
    let point = v(-1.862, 1.891, 0.043*side);
    let mouth = v(-1.843, 1.886, 0);
    let hinge = v(-1.065, 2.025, 0.176*side);
    let nape = v(-0.94, 2.12, 0);
    fold(bill, brow, tip, c);
    fold(bill, point, c, tip);
    fold(bill, lip, c, point);
    fold(bill, mouth, point, tip);
    fold(bill, mouth, lip, point);
    fold(paper, c, brow, cheek);
    fold(paper, brow, cheek, crown);
    fold(paper, crown, cheek, nape);
    fold(paper, nape, cheek, hinge);
    fold(paper, cheek, c, hinge);
    fold(paper, hinge, c, chin);
    fold(paper, c, lip, chin);
    fold(paper, chin, lip, throat);

    let keel = v(-0.75, -0.23, 0);
    let breast = v(-1.01, 0.54, 0);
    let joint = v(-0.79, 0.39, 0.42*side);
    let front = v(-0.61, 0.36, 0.54*side);
    let low = v(-0.51, -0.15, 0.45*side);
    let spine = v(-0.41, 0.79, 0);
    let ridge = v(-0.36, 0.76, 0.30*side);
    let top = v(0.35, 0.68, 0);
    let tail = v(1.76, 1.04, 0);
    let end = v(0.87, -0.18, 0.39*side);
    let stern = v(1.03, -0.16, 0);
    let back = v(1.18, 0.48, 0.34*side);
    fold(paper, throat, chin, breast);
    fold(paper, breast, chin, joint);
    fold(paper, chin, hinge, joint);
    fold(paper, hinge, nape, spine);
    fold(paper, spine, joint, hinge);
    fold(paper, breast, joint, keel);
    fold(paper, keel, joint, low);
    fold(paper, low, joint, front);
    fold(paper, front, joint, ridge);
    fold(paper, ridge, joint, spine);
    fold(paper, ridge, spine, top);
    fold(paper, top, tail, back);
    fold(paper, back, top, ridge);
    fold(paper, back, tail, stern);
    fold(paper, back, end, stern);
    fold(paper, low, keel, end);
    fold(paper, keel, end, stern);
    fold(paper, low, front, end);
    fold(paper, front, back, end);
    fold(paper, ridge, front, back);

    // Accordion-folded wing.
    let shoulder = v(-0.58, 0.445, 0.48*side);
    let base = v(-0.42, 0.04, 0.58*side);
    let crease = v(-0.26, 0.18, 0.63*side);
    let blade = v(1.07, 1.83, 0.64*side);
    let blade2 = v(1.56, 1.38, 0.83*side);
    let blade3 = v(1.57, 0.84, 0.796*side);
    let bend = v(0.41, 0.83, 0.48*side);
    let t = v(0.89, 0.47, 0.59*side);
    let foot = v(0.63, -0.04, 0.52*side);
    fold(paper, ridge, shoulder, blade);
    fold(paper, shoulder, blade, bend);
    fold(paper, bend, shoulder, base);
    fold(paper, blade, bend, blade2);
    fold(paper, blade2, bend, crease);
    fold(paper, crease, bend, base);
    fold(paper, crease, blade2, t);
    fold(paper, t, blade2, blade3);
    fold(paper, crease, blade3, t);
    fold(paper, base, crease, t);
    fold(paper, t, blade3, foot);
    fold(paper, base, t, foot);
    fold(paper, foot, base, low);
    fold(paper, foot, end, low);
    fold(paper, base, front, low);
    fold(paper, front, shoulder, base);
}

// Two traveling wave crests and a slower cross ripple share a four-second period.
fn height(x: f32, z: f32, phase: f32) -> f32 {
    let d = sqrt(0.67*x*x + 1.21*z*z + 0.0001);
    let r = d - 0.014*trig::sin(x*4.28+z*2.03);
    let k = 1.0 / (1.0+1.18*d*d);
    return 0.023*k*trig::sin(15*r-2*phase)
          +0.005*k*trig::cos(24*r-2*phase)
          +0.001*trig::cos(3*x+4*z+phase)
          +0.0007*trig::sin(8*z-phase);
}

fn pool(m: Mesh&, phase: f32) {
    // Stretch the outer rows of vertices toward the horizon. Near the
    // goose, central differences give a smooth normal for each reflection.
    let n = 256;
    for j in n+1 {
        for i in n+1 {
            let u = (2.0*i / n - 1.0) as! f32;
            let w = (2.0*j / n - 1.0) as! f32;
            let x = u * (4.0+43.0*u*u*u*u);
            let z = w * (4.0+51.0*w*w*w*w);
            let dx = height(x-0.007, z, phase)-height(x+0.007, z, phase);
            let dz = height(x, z-0.007, phase)-height(x, z+0.007, phase);
            mesh_vertex(m, v(x, height(x, z, phase), z), unit(v(dx, 0.014, dz)), float2_0);
        }
        if j>0 { mesh_strip(m, j*(n+1), (j-1)*(n+1), n); }
    }
}

// The pool reflects two soft bands of color in the sky.
fn sky(s: Scene&) {
    var pixels: float3[>..] = [];
    for j in 128 {
        let y: f32 = (64-j)*0.024543693;
        for i in 256 {
            let x: f32 = (i-128)*0.024543693;
            let source = 1.0 / (1.0+116.0*(y-0.485)*(y-0.485));
            let sun = source / (1.0+31.0*(x+0.12)*(x+0.12));
            let moon = source / (1.0+31.0*(x-0.764)*(x-0.764));
            pixels.push(v(0.005, 0.033, 0.071) + v(2.6, 1.0, 0.31)*sun*source*source +
                        v(0.55, 2.5, 4.32)*moon*source*source);
        }
    }
    let id, err = texture_linear(s, 256, 128, pixels);
    if err.len > 0 { fail(err); }
    s.environment_texture = id;
}

fn draw(s: Scene&, f: Frame) {
    var paper = Mesh {};
    var bill = Mesh {};
    half(paper, bill, 1.0);
    half(paper, bill, -1.0);
    // Frame 96 would be the first frame again. Use time instead of
    // normalizing both endpoints so the cut never repeats a pose.
    let phase: f32 = 1.57079633 * f.time;
    let yaw = spin(v(0, 1, 0), 0.042*trig::sin(phase));
    let pitch = spin(v(0, 0, 1), 0.014*trig::sin(2*phase));
    let xf = Transform {
        translation: v(0.026*trig::sin(phase), 0.020*trig::sin(2*phase), 0),
        rotation: normalize(mul(yaw, pitch))
    };
    instance(s, add_mesh(s, paper), xf, Material { albedo: v(0.89, 0.885, 0.82), roughness: 0.68 });
    instance(s, add_mesh(s, bill), xf, Material {
        albedo: v(1, 0.22, 0.005), emission: v(0.109, 0.022, 0.001), roughness: 0.49
    });
    var eye = Mesh {};
    sphere(eye, 0.039, 3);
    let pupil = xf.translation + rotate(xf.rotation, v(-1.316, 2.085, 0.139));
    instance(s, add_mesh(s, eye), at(pupil), Material { albedo: rgb(0.008), roughness: 0.34 });
    var water = Mesh {};
    pool(water, phase);
    instance(s, add_mesh(s, water), Transform {}, Material {
        albedo: v(0.003, 0.024, 0.033), roughness: 0.147, metallic: 0.62,
        ior: 1.333, clearcoat: 0.72, coat_roughness: 0.134
    });

    let focus = v(-0.045, 0.924, 0);
    let up = v(0, 1, 0);
    area_light(s, v(-3.9, 5.1, 2.4), focus, up, 3, 3, v(323, 253, 198));
    area_light(s, v(2.64, 4.4, -1.62), focus, up, 2.2, 3, v(28, 108, 161));
    area_light(s, v(0.12, 2.24, 4.63), focus, up, 3, 3, v(22, 25, 32));
    sky(s);
    let cam = v(-3.23, 3.69, 9.2);
    s.camera = Camera { eye: cam, aim: focus, fov: 19.18, focus: length(cam-focus), aperture: 0.024 };
}

fn main() {
    film(Film {
        title: "Flight", frames: 96, fps: 24,
        render: Render { width: 720, height: 480, bounces: 2, jobs: 2, spp: 8 },
        grade: Grade { vignette: 0.38, bloom: 0.11, denoise: 0.94, denoise_range: 0.43, denoise_passes: 3 }
    }, draw);
}
