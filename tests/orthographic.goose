import shot from "../src";

fn scale_and_fit() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,5),aim: float3_0,aperture: 0.6,ortho_height: 3 };
    var m = Mesh {};
    box(m,float3_1);
    let id = add_mesh(s,m);
    instance(s,id,at(v(-1,0,1.5)),Material { albedo: v(1,0,0) });
    instance(s,id,at(v(1,0,-6.5)),Material { albedo: v(0,1,0) });
    point_light(s,v(0,1,4),rgb(14));
    let cam = view(s.camera,160,96);
    assert(cam.orthographic && cam.focal == 32);
    assert(camera_ray(cam,0,0) == camera_ray(cam,159,95));
    assert(camera_origin(cam,0,0) != camera_origin(cam,159,95));
    assert(cam == view(s.camera,160,96,float2 { 0.5,0.5 },float2 { 0.5,-0.1 }));
    for p in [v(-1.3,1,2),v(0.7,-0.12,-6),v(5,0,0)] {
        let q = project(cam,p);
        let back = camera_origin(cam,q.x,q.y) + camera_ray(cam,q.x,q.y)*q.z;
        assert(distance(back,p) < 1e-5);
    }
    var cfg = Render { width: 160,height: 96,spp: 1,jobs: 3,pass: Pass.Albedo };
    var full: float3[>..] = [];
    var cropped: float3[>..] = [];
    render(s,cfg,full);
    for p,i in full {
        let x = i%160;
        let y = i/160;
        var expected = float3_0;
        if 32 <= y && y < 64 {
            if 32 <= x && x < 64 { expected = v(1,0,0); }
            if 96 <= x && x < 128 { expected = v(0,1,0); }
        }
        assert(p == expected);
    }
    let area = Window { 47,23,80,56 };
    for pass in [Pass.Depth,Pass.Position,Pass.Beauty,Pass.UV,Pass.Normal] {
        cfg.pass = pass;
        cfg.spp = if pass == Pass.Beauty { 4 } else { 1 };
        render(s,cfg,full);
        render(s,cfg,cropped,area);
        for y in area.height {
            let start = (area.y+y)*cfg.width+area.x;
            assert(cropped[y*area.width..(y+1)*area.width] == full[start..start+area.width]);
        }
        let a = full[48*160+48];
        let b = full[48*160+112];
        if pass == Pass.Depth { assert(abs(a.x-3) < 1e-5 && abs(b.x-11) < 1e-5); }
        if pass == Pass.Position {
            assert(distance(a,v(-0.984375,-0.015625,2)) < 1e-5);
            assert(distance(b,v(1.015625,-0.015625,-6)) < 1e-5);
        }
        if pass == Pass.Beauty { assert(a.x > 0 && b.y > 0); }
    }
    assert(save_scene(s,"build/ortho-cubes.glb") == "");
    var state = qa::State {};
    qa::check(state,s,cam,0);
    assert(state.current.issues == 0 && state.current.checked == 2);
    assert(pin_subject(s.camera,v(1,0,-6),160,96,0.25,0.75));
    let pinned_view = view(s.camera,160,96);
    let pinned = project(pinned_view,v(1,0,-6));
    assert(abs(pinned.x-39.5) < 1e-5 && abs(pinned.y-71.5) < 1e-5);
    for width in [60,240,600] {
        assert(fit_camera(s,width,120) == "");
        assert(abs(s.camera.ortho_height-max(360.0/width,1.0)/0.88) < 0.0001);
        let fitted = view(s.camera,width,120);
        var check = qa::State {};
        qa::check(check,s,fitted,0,qa::Settings { margin_px: 3 });
        assert(check.current.issues == 0);
    }
    s.camera.ortho_height = -1;
    assert(validate(s) != "");
}

fn tilted_card() {
    // At a tilt the true depth varies linearly across each row. Clip the
    // left half of the card, compare the rest against exact BVH hits.
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,2),aim: float3_0,near: 2,ortho_height: 2.5 };
    var m = Mesh {};
    panel(m);
    let i = add_mesh(s,m);
    instance(s,i,Transform { rotation: spin(v(0,1,0),0.73),scale: v(3,2,1) },Material {});
    var w = World {};
    var tree = Tree {};
    bake(w,s);
    build_tree(tree,w);
    let cfg = Render { width: 128,height: 72,spp: 1,pass: Pass.Depth };
    let cam = view(s.camera,128,72);
    var full: float3[>..] = [];
    render(s,cfg,full);
    var hits = 0;
    for x in cfg.width {
        let ray = camera_ray(cam,x,36);
        let origin = camera_origin(cam,x,36)+ray*cam.near;
        let h = trace(tree,origin,ray,1e30,-1,false);
        let z = full[36*cfg.width+x].x;
        if h.id < 0 { assert(z == 0); }
        else { assert(abs(z-(cam.near+h.t)) < 1e-5); hits++; }
    }
    assert(hits == 32);
}

fn cubes(s: Scene&, f: Frame) {
    // The first cube starts exactly at the near plane. It must remain
    // visible to both pick rays and the rasterizer.
    s.camera = Camera { eye: v(0,0,5),aim: float3_0,near: 3 };
}

fn main() {
    if args().len > 1 { film(Film { title: "Orthographic",frames: 1 },cubes); return; }
    scale_and_fit();
    tilted_card();
    print("orthographic tests passed");
}
