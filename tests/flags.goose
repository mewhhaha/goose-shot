import shot from "../src";

// The card is in front of the receiver. Primary rays, including those
// from a finite pupil, go through it. Point shadows and reflections stop.
fn draw(s: Scene&, f: Frame) {
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, focus: 3 };
    s.environment = float3_0;
    var sheet = Mesh {};
    panel(sheet);
    let id = add_mesh(s,sheet);
    instance(s,id,at(v(0,0,1)),Material { albedo: float3_0, camera_visible: false });
    let ground = Material { albedo: v(0.7,0.5,0.2), ior: 1.0, camera_visible: f.number != 1 };
    instance(s,id,Transform { scale: v(5,5,1) },ground);
    point_light(s,v(0,0,2.4),rgb(50));
    if f.number == 2 {
        // Half of the panel fits behind the flag as seen from the center.
        point_light(s,v(2,0,2),rgb(20));
        area_light(s,v(0,0,2.4),float3_0,v(0,1,0),4.8,1.5,rgb(80));
        directional(s,v(-1,0,-1),0,rgb(2));
        directional(s,v(0,0,-1),2,rgb(2));
    } else if f.number == 3 {
        s.instances[0].transform = at(v(8,0,1));
        area_light(s,v(0,0,1),float3_0,v(0,1,0),1,1,rgb(4),false,true);
        area_light(s,v(0,0,2),v(0,0,3),v(0,1,0),1,1,rgb(4));
        directional(s,v(0,0,-1),2,rgb(2));
    }
}

fn check_primary() {
    var s = Scene {};
    draw(s,Frame { 0,0,24,2,[] });
    let cam = view(s.camera,97,65);
    let center = 32*97+48;
    var pixels: float3[>..] = [];
    var cfg = Render { width: 97, height: 65, spp: 1, jobs: 3 };
    render(s,cfg,pixels);
    assert(pixels[center] == float3_0 && pixels[center+40].x > 0.1);
    cfg.pass = Pass.Depth;
    render(s,cfg,pixels);
    assert(pixels[center] == rgb(3));
    cfg.pass = Pass.Albedo;
    cfg.spp = 4;
    s.camera.aperture = 0.08;
    render(s,cfg,pixels);
    assert(distance(pixels[center],s.materials[1].albedo) < 0.00001);
    s.materials[0].camera_visible = true;
    render(s,cfg,pixels);
    assert(pixels[center] == float3_0);

    // Picks retain the original triangle, material and instance IDs.
    var w = World {};
    var tree = Tree {};
    bake(w,s);
    build_tree(tree,w,s.materials);
    let ray = camera_ray(cam,48,32);
    let a = trace(tree,cam.eye,ray,100,-1,false);
    assert(a.t == 2 && w.facets[a.id].object == 0);
    s.materials[0].camera_visible = false;
    build_tree(tree,w,s.materials);
    let b = trace(tree,cam.eye,ray,100,-1,false);
    assert(b.t == 3 && w.facets[b.id].object == 1 && b.id >= 2);

    // With no visible surfaces there is only the sky. A regular BVH
    // must still find the hidden surfaces.
    s.materials[1].camera_visible = false;
    build_tree(tree,w,s.materials);
    assert(tree.nodes.len == 0 && trace(tree,cam.eye,ray,100,-1,false).id < 0);
    build_tree(tree,w);
    assert(trace(tree,cam.eye,ray,100,-1,false).t == 2);
    s.environment = v(0.25,0.5,1);
    cfg.pass = Pass.Beauty;
    render(s,cfg,pixels);
    for p in pixels { assert(p == s.environment); }
}

fn check_reflection() {
    var s = Scene {};
    draw(s,Frame { 0,0,24,2,[] });
    s.lights.clear();
    s.materials[0].emission = v(5,0,0);
    s.materials[1] = Material { metallic: 1, roughness: 0.02, albedo: float3_1 };
    var out: float3[>..] = [];
    var cfg = Render { width: 65, height: 65, spp: 8, jobs: 2 };
    let center = 65*32+32;
    render(s,cfg,out);
    assert(out[center] == float3_0);
    cfg.bounces = 2;
    render(s,cfg,out);
    assert(out[center].x > 4.9 && out[center].y == 0.0 && out[center].z == 0.0);
    assert(out[center+27] == float3_0);
}

fn check_framing() {
    var s = Scene {};
    draw(s,Frame { 0,0,24,2,[] });
    s.instances[0].transform = at(v(120,50,0));
    assert(fit_camera(s,140,130) == "" && abs(s.camera.eye.x) < 0.001);
    let cam = view(s.camera,140,130);
    var state = qa::State {};
    qa::check(state,s,cam,0,qa::Settings { include_large: true });
    assert(state.current.ignored == 1 && state.current.checked == 1);
    s.materials[0].camera_visible = true;
    s.instances[0].transform = at(float3_0);
    qa::check(state,s,cam,1,qa::Settings { include_large: true });
    assert(state.current.checked == 2 && state.current.visibility == 0);
    s.materials[0].camera_visible = false;
    s.materials[1].camera_visible = false;
    qa::check(state,s,cam,2,qa::Settings { object: 1 });
    assert(state.current.offscreen == 1 && state.current.ignored == 0);
    let before = s.camera;
    assert(fit_camera(s,140,130) != "" && s.camera == before);
}

fn main() {
    if args().len > 1 { film(Film { title: "Flags", frames: 4 },draw); return; }
    check_primary();
    check_reflection();
    check_framing();
    print("camera visibility tests passed");
}
