// A complete two-second film. Change the materials, orbit or light and run
// ./goose-shot orbit --at f12 --still build/orbit.png
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var hoop = Mesh {};
    torus(hoop, 0.88, 0.155, 96, 24);
    let center = v(0,1.15,0);
    let angle = f.time * 3.14159265;
    let axis = unit(v(trig::cos(angle), 0.45, trig::sin(angle)));
    instance(s, add_mesh(s,hoop), Transform { translation: center, rotation: spin(axis,1.21) },
             Material { albedo: v(0.06,0.42,0.57), roughness: 0.28 });

    var pearl = Mesh {};
    sphere(pearl, 0.46, 3);
    instance(s, add_mesh(s,pearl), at(center),
             Material { albedo: v(0.95,0.38,0.095), roughness: 0.4 });

    var floor = Mesh {};
    plane(floor, 180, 180);
    instance(s, add_mesh(s,floor), Transform {}, Material { albedo: v(0.17,0.2,0.26), emission: v(0.008,0.013,0.021) });
    s.camera = orbit(center, 4.7, 0.12, 1.5, 33);
    point_light(s, v(-3,6,4), v(105,100,95));
    s.environment = v(0.014,0.024,0.046);
}

fn main() {
    film(Film { title: "Orbit", frames: 48, fps: 24 }, draw);
}
