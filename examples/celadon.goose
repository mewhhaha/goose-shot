// Adapted from Anomaly's Celadon study in Bloodshot. See NOTICE.
// The camera lifts from the brass foot to the far wall of the cup.
import shot from "../src";

fn profile(r: f32, h: f32) -> float2 { float2 { r, h } }

fn vessel(m: Mesh&) {
    let outline = [
        profile(0.0,0.064), profile(0.48,0.064), profile(0.52,0.048), profile(0.54,0.003),
        profile(0.55,0.0), profile(0.61,0.0), profile(0.62,0.008), profile(0.627,0.077),
        profile(0.66,0.114), profile(0.733,0.16), profile(0.815,0.26), profile(0.90,0.40),
        profile(0.97,0.59), profile(1.011,0.82), profile(1.036,1.06), profile(1.051,1.275),
        profile(1.049,1.287), profile(1.042,1.297), profile(1.028,1.304), profile(1.013,1.302),
        profile(1.002,1.294), profile(0.996,1.28), profile(0.979,1.061), profile(0.95,0.83),
        profile(0.901,0.61), profile(0.839,0.45), profile(0.758,0.33), profile(0.672,0.255),
        profile(0.56,0.204), profile(0.41,0.179), profile(0.27,0.172), profile(0.0,0.172)
    ];
    lathe(m, outline, 144);
}

fn draw(s: Scene&, f: Frame) {
    var clay = Mesh {};
    vessel(clay);
    instance(s, add_mesh(s, clay), Transform {}, Material {
        albedo: v(0.219, 0.415, 0.36), roughness: 0.4, ior: 1.46,
        clearcoat: 0.36, coat_roughness: f.param("glaze")
    });
    var band = Mesh {};
    ring(band, 0.611, 0.644, 0.037, 0.006, 144);
    instance(s, add_mesh(s, band), at(v(0,0.055,0)), Material {
        albedo: v(0.76, 0.39, 0.122), metallic: 1.0, roughness: 0.23
    });
    var cove = Mesh {};
    cyclorama(cove, 30, 10, -8.0, 3.6, 12);
    instance(s, add_mesh(s, cove), Transform {}, Material {
        albedo: v(0.029, 0.038, 0.057), roughness: 0.69
    });

    let target = v(0, 0.78, 0);
    // Bloodshot's photographic cards emit the same flux on each side.
    area_light(s, v(f.param("key_x"), 4.12, 2.45), target, v(0,1,0),
               f.param("key_width"), 3.85, v(159, 146, 116), true);
    area_light(s, v(2.89, 3.38, -1.09), target, v(0,1,0),
               0.83, 3.43, v(91, 105, 128), true);
    s.environment = v(0.032, 0.038, 0.043);
    s.exposure = 1.15;

    let start = 0.001 * f.param("lift");
    let u = bezier(ramp(f.time, start, start + 1.48), 0.38, 0.0, 0.21, 1.0);
    let eye = v(-1.67 + 2.96*u, 1.91 + 1.16*u, 5.58 - 1.28*u);
    let aim = v(0, 0.595 + 0.084*u, 0);
    let lip = unit(v(eye.x, 0, eye.z)) * 1.024 + v(0,1.30,0);
    let focus = dot(lip - eye, unit(aim - eye));
    s.camera = photograph(eye, aim, focus, 0.24, 0.49, 5.6);
}

fn main() {
    film(Film {
        title: "Celadon", frames: 120, fps: 60,
        params: [Param { "lift", 220, 0, 500 }, Param { "key_x", -2.85, -5.0, 5 },
                 Param { "key_width", 2.9, 0.5, 6 }, Param { "glaze", 0.215, 0.05, 0.8 }],
        grade: Grade { vignette: 0.16, bloom: 0.042, threshold: 1.45, bloom_radius: 18.0 }
    }, draw);
}
