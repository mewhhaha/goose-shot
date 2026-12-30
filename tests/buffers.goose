import shot from "../src";

// Dirty every pixel, change the worker count and resolution, then render
// a black margin. Reallocation, page sharing and clearing must agree even
// when the new row boundaries cut through an old strip.
fn check_image(s: const Scene&, cfg: Render, expected: float3) {
    var frame: float3[>..] = [];
    render(s,cfg,frame);
    assert(frame.len == cfg.width*cfg.height);
    for p in frame { assert(p == expected); }
}

fn sequence() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,2), aim: float3_0, focus: 2, fov: 50 };
    let red = v(1,0,0);
    let blue = v(0,0,0.5);
    var m = Mesh {};
    rectangle(m,float3_0,v(20,0,0),v(0,20,0));
    instance(s,add_mesh(s,m),Transform {},Material { emission: red });
    for jobs,i in [1,4,1,3,2,4] {
        let w = [97,193,65,123,221,103];
        let h = [67,101,64,127,99,53];
        var cfg = Render { width: w[i], height: h[i], jobs: jobs, spp: 4 };
        s.instances[0].transform.translation = float3_0;
        s.camera.aperture = 0.0;
        s.environment = float3_0;
        check_image(s,cfg,red);
        cfg.pass = Pass.Depth;
        check_image(s,cfg,rgb(2));
        s.instances[0].transform.translation = v(0,0,5);
        // Keep only a prefix of each buffer visible, then grow again.
        let width = cfg.width;
        cfg.width -= 17;
        for pass in [Pass.Depth,Pass.Emission,Pass.Beauty] {
            cfg.pass = pass;
            check_image(s,cfg,float3_0);
        }
        cfg.width = width;
        cfg.pass = Pass.Depth;
        check_image(s,cfg,float3_0);
        cfg.pass = Pass.Beauty;
        check_image(s,cfg,float3_0);
        s.environment = blue;
        check_image(s,cfg,blue);
        s.camera.aperture = 0.03;
        s.environment = float3_0;
        check_image(s,cfg,float3_0);
    }
}

fn main() {
    sequence();
    print("frame buffer tests passed");
}
