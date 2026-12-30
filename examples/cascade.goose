// Cascade. One impulse starts a curved row of porcelain dominoes.
import shot from "../src";

var motion = rigid::State {};

// Four inset brass marks on each face, all sharing the tile's local frame.
fn inlay(s: Scene&) -> i32 {
    var m = Mesh {};
    for side in 2 {
        let x: f32 = if side == 0 { -0.08 } else { 0.08 };
        let start = m.positions.len;
        box(m, v(0.003, 0.012, 0.49));
        for &p in m.positions[start..] { p.x += x; }
        for j in 4 {
            let y = if j == 3 { -0.258 } else { 0.14 + 0.123*j };
            let z = if j == 3 { 0.0 } else { 0.131*(j-1) };
            let first = m.positions.len;
            cylinder(m, 0.041, 0.006, 16, true);
            for &p in m.positions[first..] { p = v(p.y + x, y - p.x, z + p.z); }
            for &n in m.normals[first..] { n = v(n.y, -n.x, n.z); }
        }
    }
    add_mesh(s, m)
}

fn draw(s: Scene&, f: Frame) {
    let half = v(0.08, 0.54, 0.31);
    var row: rigid::Body[>..] = [];
    for i in 11 {
        let x: f32 = (i - 5) * 0.368;
        let yaw = -trig::atan2(0.12*x + 0.18, 1.0 as f32);
        row.push(rigid::Body {
            shape: rigid::Shape.Box { half }, position: v(x, half.y, 0.06*x*x + 0.18*x),
            rotation: spin(v(0, 1, 0), yaw), mass: 0.55, friction: 0.73, restitution: 0.04
        });
    }
    let cfg = rigid::Config {
        impacts: [rigid::Impact { 0.12, 0, v(f.param("push"), 0, 0), v(0, 0.39, 0) }]
    };
    if !rigid::solve(motion, row, cfg, f.time * 1.22) { fail("invalid domino row"); }

    var tile = Mesh {};
    rounded_box(tile, half * 2.0, 0.025, 3);
    let model = add_mesh(s, tile);
    let marks = inlay(s);
    let brass = Material { albedo: v(0.81, 0.46, 0.13), roughness: 0.34, metallic: 0.68 };
    for i in row.len {
        let xf = rigid::transform(motion, i);
        let color = if i == 5 { v(0.58, 0.044, 0.018) } else if i % 2 == 0 {
            v(0.016, 0.075, 0.18)
        } else { v(0.76, 0.67, 0.52) };
        let first = s.instances.len;
        instance(s, model, Transform {}, Material { albedo: color, roughness: 0.34, clearcoat: 0.16 });
        instance(s, marks, Transform {}, brass);
        let name = str("Domino",i);
        let problem = rigid::bind_body(s,name,row[i],xf,[first,first+1]);
        if problem.len != 0 { fail(problem); }
    }
    var cove = Mesh {};
    cyclorama(cove, 24, 8, -4.0, 1.9, 8);
    instance(s, add_mesh(s, cove), Transform {}, Material {
        albedo: v(0.025, 0.035, 0.061), roughness: 0.78
    });
    area_light(s, v(-1.6, 3.8, 2.1), float3_0, v(0, 1, 0), 2.0, 1.7, v(146, 143, 148));
    point_light(s, v(3.2, 1.9, -1.6), v(23, 16, 11));
    point_light(s, v(2.6, 2.1, 3.4), v(22, 23, 30));
    let u = ease(progress(f), Ease.Smooth);
    let eye = v(2.85 - 0.44*u, 1.89 + 1.09*u, 5.58);
    let aim = v(-0.02 + 0.53*u, 0.43 - 0.18*u, 0.15);
    s.camera = Camera { eye: eye, aim: aim, fov: 29, focus: distance(eye, aim), aperture: 0.036 };
}

fn main() {
    film(Film {
        title: "Cascade", frames: 72, fps: 30,
        params: [Param { "push", 0.61, 0.27, 1.4 }],
        grade: Grade { vignette: 0.19, bloom: 0.021, denoise: 0.78, denoise_range: 0.28 }
    }, draw);
}
