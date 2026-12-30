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
    let nan = binary::f32_of_bits(0x7fc00000);
    for invalid in [nan,-0.1,1.1] {
        a[0] = invalid;
        assert(save_frame("build/covered.png",cfg,Grade {},p,false,a) != "");
    }
    a[0] = 0;
    assert(save_frame("build/covered.png",cfg,Grade {},p[..1],false,a[..1]) != "");
    assert(save_frame("build/covered.png",cfg,Grade {},p,false,a[..1]) != "");
    // Sub-byte coverage rounds to a canonical transparent black pixel.
    var low: u8[>..] = [255,64,16,255,64,16];
    coverage::pack(low,[0.001,0.002]);
    let expected: u8[8] = [0,0,0,0,255,64,16,1];
    assert(low[..] == expected[..]);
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

// A dense, masked mesh and four lens samples select one plate per worker.
// Check every fractional edge against independent BVH intersections.
fn check_lens() {
    var s = Scene {};
    s.environment = v(0,1,1);
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,aperture:0.19,focus:1.75,
                        blades:5,anamorphic_squeeze:1.4 };
    var ball = Mesh {};
    uv_sphere(ball,0.63,48,24);
    let checker: u8[16] = [255,255,255,255,255,255,255,0,255,255,255,0,255,255,255,255];
    let tint,issue = texture_rgba(s,2,2,checker);
    assert(issue == "");
    let ink = v(0.25,0.5,1);
    instance(s,add_mesh(s,ball),at(v(0.11,0,0)),Material {
        albedo:float3_0,emission:ink,texture:tint,alpha_mask:true
    });
    var cfg = Render { width:137,height:85,spp:4,jobs:1 };
    assert(cfg.width*cfg.height <= 6*ball.faces.len);
    var color: float3[>..] = [];
    var alpha: f32[>..] = [];
    var parallel: float3[>..] = [];
    var coverage0: f32[>..] = [];
    render_covered(s,cfg,color,alpha);
    cfg.jobs = 4;
    render_covered(s,cfg,parallel,coverage0);
    assert(parallel == color && coverage0 == alpha);
    var world = World {};
    bake(world,s);
    var tree = Tree {};
    build_tree(tree,world,s.materials);
    prepare_masks(tree,world,s);
    var reference: f32[>..] = [];
    reference.resize(alpha.len,0);
    for sample in cfg.spp {
        let pixel = pixel_sample(sample,cfg.spp,cfg.seed);
        let lens = lens_sample(sample,cfg.spp,cfg.seed,false);
        let cam = view(s.camera,cfg.width,cfg.height,pixel,lens);
        for y in cfg.height {
            for x in cfg.width {
                let hit = trace(tree,camera_origin(cam,x,y),camera_ray(cam,x,y),100,-1,false);
                if hit.id >= 0 { reference[y*cfg.width+x] += 0.25; }
            }
        }
    }
    var partial = 0;
    for a,i in reference {
        assert(alpha[i] == a && color[i] == ink*a);
        if a > 0 && a < 1 { partial++; }
    }
    assert(partial > 100);
}

fn main() {
    if args().len > 1 { film(Film { title: "Moving card",frames: 3,fps: 1 },draw); return; }
    check();
    check_lens();
    print("transparent coverage tests passed");
}
