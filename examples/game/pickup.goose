// Floating gem pickup. The blink at frame 5 is an empty sprite with a
// real duration. The ring center remains fixed at (48,68) on a 96x88 cell.
import shot from "../../src";

fn draw(s: Scene&, f: Frame) {
    s.camera = Camera { eye: v(0,0.6,4),aim: v(0,0.6,0),ortho_height: 2.2 };
    let t: f32 = f.time*6.28318530718;
    let gold = Material { albedo: v(0.94,0.48,0.045),roughness: 0.26,metallic: 0.38,emission: v(0.33,0.095,0.008) };
    let blue = Material { albedo: v(0.035,0.31,0.97),roughness: 0.13,emission: v(0.015,0.13,0.35) };
    var jewel = Mesh {};
    lathe_profile(jewel,[float2 { 0,-0.46 },float2 { 0.36,0.05 },float2 { 0.35,0.13 },
                          float2 { 0.19,0.28 },float2 { 0,0.28 }],6,0,false);
    let center = v(0,0.86+0.12*trig::sin(t),0);
    instance(s,add_mesh(s,jewel),Transform { center,mul(spin(v(1,0,0),0.29),spin(v(0,1,0),t)) },blue);
    var hoop = Mesh {};
    torus(hoop,0.5,0.034,36,8);
    let ring = add_mesh(s,hoop);
    instance(s,ring,Transform { rotation: spin(v(1,0,0),0.27) },gold);
    instance(s,ring,Transform { center,mul(spin(v(1,0,0),0.33),spin(v(0,0,1),t)),rgb(1.13) },gold);
    var star = Mesh {};
    box(star,float3_1);
    let point = add_mesh(s,star);
    for sign in [-1,1] {
        let q = center+v(0.67*sign,0.23*sign,0.15);
        let k = 0.74+0.25*trig::cos(t*2.0);
        for size in [v(0.06,0.28,0.06),v(0.21,0.05,0.06)] {
            instance(s,point,Transform { q,spin(v(0,0,1),t),size*k },gold);
        }
    }
    directional(s,v(-0.4,-1,-0.38),0,v(3.9,3.8,3.7));
    point_light(s,v(-2,1.4,2),v(14,17,28));
    if f.number == 5 { for &m in s.materials { m.camera_visible = false; } }
}

fn main() {
    film(Film { title: "Star shard",frames: 12,fps: 12,render: Render { width: 96,height: 88,spp: 8,jobs: 2 } },draw);
}
