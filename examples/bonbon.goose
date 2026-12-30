import shot from "../src";
import bonbon from "../studies";

var candy = soft::State {};

fn draw(s: Scene&, f: Frame) {
    var ball = Mesh {};
    bonbon::pose(ball,candy,f.time);
    let stripes = pattern_texture(s,Pattern {
        kind: PatternKind.Checker, a: v(0.9,0.016,0.05), b: v(1,0.72,0.41), scale: v(6,0,1)
    });
    instance(s,add_mesh(s,ball),Transform {},Material {
        albedo: float3_1, texture: stripes, roughness: 0.26, clearcoat: 0.38
    });

    var base = Mesh {};
    lathe_profile(base,[float2 { 1.51,-0.32 },float2 { 1.56,-0.27 },
        float2 { 1.56,-0.065 },float2 { 1.55,-0.03 },float2 { 1.51,0 },
        float2 { 0,0 }],112,55.0,true);
    instance(s,add_mesh(s,base),Transform {},Material { albedo: v(0.018,0.16,0.17), roughness: 0.38 });
    var band = Mesh {};
    ring(band,1.55,1.566,0.042,0.004,112);
    let gold = Material { albedo: v(0.93,0.54,0.19), roughness: 0.28, metallic: 0.82 };
    instance(s,add_mesh(s,band),at(v(0,-0.1,0)),gold);
    var inlay = Mesh {};
    ring(inlay,1.295,1.315,0.002,0,112);
    instance(s,add_mesh(s,inlay),Transform {},gold);
    var floor = Mesh {};
    cyclorama(floor,20,7,-4,2,9);
    instance(s,add_mesh(s,floor),at(v(0,-0.32,0)),Material { albedo: v(0.027,0.092,0.129) });

    let focus = soft::center(candy);
    s.camera = Camera { eye: v(1.24,2.06,5.2), aim: v(0,0.82*focus.y+0.04,0), fov: 31.5 };
    let up = v(0,1,0);
    area_light(s,v(-2.2,3.8,2.25),v(0,1,0),up,1.8,2.6,v(119,101,87));
    area_light(s,v(2.4,3.1,-1.7),v(0,1,0),up,0.9,2.4,v(107,128,157));
    area_light(s,v(1.4,1.1,3.8),v(0,0.65,0),up,3.2,2.4,v(19,22,29));
    s.environment = v(0.065,0.084,0.11);
}

fn main() {
    film(Film { title: "Bonbon", frames: 66, fps: 30,
        grade: Grade { vignette: 0.19, denoise: 0.94, denoise_range: 0.32 } },draw);
}
