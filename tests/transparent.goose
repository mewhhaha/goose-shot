import shot from "../src";

// High-contrast camera background reveals contamination at moving edges.
fn draw(s: Scene&, f: Frame) {
    s.camera = Camera { eye: v(0,0,3),aim: float3_0,ortho_height: 2 };
    s.environment = v(0,1,1);
    var card = Mesh {};
    panel(card);
    let offset = f.time*f.fps-f.number;
    let color = if f.number == 0 { float3_0 } else { v(1,0.2,0) };
    let mat = Material { albedo: float3_0,emission: color,camera_visible: f.number != 2 };
    instance(s,add_mesh(s,card),Transform {
        translation: v(offset-0.4,0,0),rotation: spin(v(0,0,1),0.15),scale: v(1,1.1,1)
    },mat);
}

fn check() {
    assert(save_rgba("build/pixel.png",1,1,[80,190,20,127]) == "");
    assert(save_rgba("build/pixel.png",1,2,[0,0,0,0]) != "");
    assert(save_rgba("build/pixel.ppm",1,1,[0,0,0,0]) != "");
    var s = Scene {};
    draw(s,Frame { 1,1,1,3,[] });
    var cfg = Render { width: 137,height: 85,spp: 7,jobs: 4 };
    var p: float3[>..] = [];
    var a: f32[>..] = [];
    render_covered(s,cfg,p,a);
    var partial = 0;
    for alpha,i in a {
        assert(alpha >= 0 && alpha <= 1);
        assert(distance(p[i],v(1,0.2,0)*alpha) < 1e-5);
        if alpha > 0 && alpha < 1 { partial++; }
    }
    assert(partial > 40);
    assert(save_frame("build/covered.png",cfg,Grade {},p,false,a) == "");
    assert(save_frame("build/covered.ppm",cfg,Grade {},p,false,a) != "");
    // A clipped-out mask has no coverage. A surviving transmissive
    // surface has geometric coverage even when it shows the sky.
    s.materials[0] = Material { albedo: float3_1,roughness: 0.02,transmission: 1,alpha: 0,alpha_mask: true };
    render_covered(s,cfg,p,a);
    for alpha,i in a { assert(alpha == 0 && p[i] == float3_0); }
    cfg.bounces = 2;
    s.materials[0].alpha_mask = false;
    render_covered(s,cfg,p,a);
    let center = 42*137+56;
    assert(a[center] == 1 && p[center].y > 0.2 && p[center].x == 0);
    assert(a[0] == 0 && p[0] == float3_0);
    s.materials[0] = Material { albedo: float3_1,roughness: 0.02,metallic: 1 };
    render_covered(s,cfg,p,a);
    assert(a[center] == 1 && p[center].y > 0.5 && p[center].x == 0);
    // The point-light fast path has its own background loop.
    point_light(s,v(0,1,1),rgb(14));
    cfg.bounces = 1;
    s.camera.ortho_height = 0;
    render_covered(s,cfg,p,a);
    for alpha,i in a { if alpha == 0 { assert(p[i] == float3_0); } }
    // A subsequent RGB exposure must still show the environment.
    render(s,cfg,p);
    assert(distance(p[0],s.environment) < 1e-5);
}

fn main() {
    if args().len > 1 { film(Film { title: "Moving card",frames: 3,fps: 1 },draw); return; }
    check();
    print("transparent coverage tests passed");
}
