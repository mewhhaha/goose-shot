// A moving camera and warm spot share a turntable pivot. Reload the
// exported camera and lamps at each sample before rendering the comparison.
import shot from "../src";

fn beacon(s: Scene&) {
    let teal = add_material(s,Material { albedo: v(0.028,0.27,0.34),roughness: 0.32,clearcoat: 0.38 });
    let brass = add_material(s,Material { albedo: v(0.83,0.41,0.10),roughness: 0.32,metallic: 0.72 });
    var body = Mesh {};
    rounded_box(body,v(1.65,0.28,1.14),0.065,4);
    instance(s,add_mesh(s,body),at(v(0,0.14,0)),teal);
    var lip = Mesh {};
    rounded_box(lip,v(1.54,0.056,1.04),0.02,3);
    instance(s,add_mesh(s,lip),at(v(0,0.301,0)),brass);
    var post = Mesh {};
    let profile = [float2 { 0,0 },float2 { 0.36,0 },float2 { 0.36,0.07 },
                   float2 { 0.21,0.13 },float2 { 0.12,0.33 },float2 { 0.12,0.7 },float2 { 0,0.7 }];
    lathe_profile(post,profile,64,50,true);
    instance(s,add_mesh(s,post),at(v(0,0.32,0)),teal);
    let pivot = v(0,1.38,0);
    var rim = Mesh {};
    torus(rim,0.69,0.084,96,24);
    instance(s,add_mesh(s,rim),Transform { pivot,spin(v(1,0,0),1.57) },brass);
    var band = Mesh {};
    torus(band,0.57,0.052,96,16);
    instance(s,add_mesh(s,band),Transform { pivot,spin(v(0.37,0,1),1.31) },teal);
    var glow = Mesh {};
    sphere(glow,0.349,2);
    instance(s,add_mesh(s,glow),at(pivot),Material {
        albedo: v(0.79,0.071,0.016),roughness: 0.26,emission: v(0.038,0.003,0.001),clearcoat: 0.5
    });
    var floor = Mesh {};
    plane(floor,160,160);
    instance(s,add_mesh(s,floor),Transform {},Material { albedo: v(0.18,0.22,0.25),roughness: 0.79 });
}

fn main() {
    var s = Scene {};
    beacon(s);
    let base = add_node(s,-1,Transform { v(0,0.98,0),spin(v(0,1,0),-0.72) },"Pivot");
    let eye = add_node(s,base,Transform { v(0,1.9,5.1),spin(v(1,0,0),-0.3566) },"Lens");
    let p = v(-1.25,2.12,3.9);
    let lamp = add_node(s,base,Transform { p,cutscene::orientation(-p,v(0,1,0)) },"Key");
    let rim = add_node(s,-1,at(v(2.1,3.7,-2.4)),"Rim");
    let fill = add_node(s,-1,Transform { rotation: spin(v(1,0,0),-1.42) },"Sky");
    assert(cutscene::camera(s,eye,cutscene::Lens { 0.54,320.0/272,0.1,32 }) == "");
    assert(cutscene::light(s,fill,cutscene::Lamp { cutscene::Kind.Directional,v(0.54,0.70,1),325 }) == "");
    assert(cutscene::light(s,lamp,cutscene::Lamp { cutscene::Kind.Spot,v(1,0.82,0.63),42000,8,0.15,0.42 }) == "");
    assert(cutscene::light(s,rim,cutscene::Lamp { cutscene::Kind.Point,v(0.41,0.66,1),18300 }) == "");
    var poses: Transform[>..] = [];
    append_pose(poses,s);
    let rest = s.nodes[base].local;
    s.nodes[base].local.rotation = spin(v(0,1,0),0.72);
    append_pose(poses,s);
    s.nodes[base].local = rest;
    let file = "build/beacon.glb";
    assert(save_animation(s,file,[0,1],poses,"Beacon") == "");
    var pixels: float3[>..] = [];
    var image: float3[>..] = [];
    let cfg = Render { width: 320,height: 272,spp: 12,bounces: 1,jobs: 2 };
    image.resize(cfg.width*cfg.height*3,float3_0);
    for t,i in [0.0 as f32,0.5,1.0] {
        var frame = Scene {};
        assert(load_scene_at(frame,file,0,t) == "");
        assert(cutscene::activate(frame,find_node(frame,"Lens"),true) == "");
        frame.environment = v(0.196,0.236,0.31);
        render(frame,cfg,pixels);
        for c,k in pixels { image[(k/cfg.width*3+i)*cfg.width+k%cfg.width] = c; }
    }
    let full = Render { width: 960,height: 272 };
    assert(save_frame("build/cutscene.png",full,Grade { denoise: 0.68 },image) == "");
}
