import shot from "../src";

fn compare(s: const Scene&, var cfg: Render) {
    let w = cfg.width;
    let h = cfg.height;
    var full: float3[>..] = [];
    var detail: float3[>..] = [];
    render(s,cfg,full);
    for r,i in [Window { 0,0,1,1 },Window { w-1,h-1,1,1 },Window { 0,31,w,8 },
                Window { 13,15,37,29 },Window { w/2-9,16,19,17 },Window { 6,0,w-17,h }] {
        cfg.jobs = if i%2 == 0 { 1 } else { 4 };
        render(s,cfg,detail,r);
        assert(detail.len == r.width*r.height);
        for y in r.height {
            let first = (r.y+y)*w+r.x;
            assert(detail[y*r.width..(y+1)*r.width] == full[first..first+r.width]);
        }
    }
    // A partial frame must never leave the next exposure believing
    // skipped strips were cleared, even when the new frame is all sky.
    render(s,cfg,detail);
    assert(detail == full);
}

fn main() {
    assert(!valid_window(Window { -1,0,1,1 },1,1));
    assert(!valid_window(Window { 1,0,1,1 },1,1));
    assert(!valid_window(Window { 0,0,0,1 },1,1));
    assert(valid_window(Window { 0,0,1,1 },1,1));
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, fov: 50, focus: 2.7 };
    s.environment = v(0.06,0.12,0.23);
    var wall = Mesh {};
    panel(wall);
    let id = add_mesh(s,wall);
    instance(s,id,Transform { scale: v(6,2.4,1) },Material {});
    instance(s,id,Transform { translation: v(0.25,0.2,0.5), scale: v(0.8,0.75,1) },
             Material { albedo: v(0.82,0.46,0.21), metallic: 0.3 });
    point_light(s,v(1,1,2),rgb(14));
    var cfg = Render { width: 137, height: 65, spp: 4, jobs: 3 };
    for pass in [Pass.Beauty,Pass.Depth,Pass.Normal,Pass.Position,Pass.UV,Pass.Emission] {
        cfg.pass = pass;
        compare(s,cfg);
    }
    cfg.pass = Pass.Beauty;
    // Exercise forward-differenced light spans even in a small test.
    s.camera.fov = 3;
    compare(s,cfg);
    s.camera.fov = 50;
    area_light(s,v(-1,1,2),float3_0,v(0,1,0),2,2,rgb(21));
    s.camera.aperture = 0.1;
    cfg.bounces = 3;
    for n in [1,2,4] {
        cfg.shade_block = n;
        cfg.balanced_preview = n == 4;
        compare(s,cfg);
    }
    s.camera.aperture = 0.0;
    s.environment = float3_0;
    for &item in s.instances { item.transform.translation.z = 5; }
    compare(s,cfg);
    cfg.pass = Pass.Depth;
    compare(s,cfg);
    print("render window tests passed");
}
