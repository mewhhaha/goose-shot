import shot from "../src";
import binary;

let W = 201;
let H = 17;
let range_rgb = float3 { 0.31,0.135,0.051 };

fn slit(s: Scene&, scale: f32, split: bool) {
    var card = Mesh {};
    panel(card);
    let mesh = add_mesh(s,card);
    let id = add_material(s,Material { albedo:float3_1,ior:1,subsurface:1,subsurface_radius:range_rgb*scale });
    if split {
        // Both receivers share the mesh and material. The only stripe of
        // light sits on the left instance, just 0.04 units from the edge.
        for side in [-1,1] {
            instance(s,mesh,Transform { translation:v(0.55*side,0,0)*scale,scale:rgb(1.1*scale) },id);
        }
    } else {
        instance(s,mesh,Transform { scale:v(2.2,1.1,1)*scale },id);
    }
    let black = add_material(s,Material { albedo:float3_0,ior:1,camera_visible:false });
    let x: f32 = if split { -0.07 } else { 0 };
    for side in [-1,1] {
        instance(s,mesh,Transform { translation:v(x+1.03*side,0,0.41)*scale,scale:rgb(2*scale) },black);
    }
    s.environment = float3_0;
    directional(s,v(0,0,-1),0,rgb(PI));
    s.camera = Camera { eye:v(0,0,2.4)*scale,aim:float3_0,ortho_height:H*0.01*scale };
    assert(validate(s) == "");
}

fn profile(scale: f32, split: bool, out: float3[>..]&) {
    var s = Scene {};
    slit(s,scale,split);
    let cfg = Render { width:W,height:H,spp:32 };
    render(s,cfg,out);
    var moment = float3_0;
    var total = float3_0;
    for c,i in out {
        assert(finite3(c) && c.x >= 0 && c.y >= 0 && c.z >= 0);
        let x: f32 = (i%W-W/2)*0.01;
        if split && x >= 0.01 { assert(c == float3_0); }
        total += c;
        moment += c*x*x;
    }
    if split { return; }
    let variance = moment/total;
    print("scale ",scale,", stripe RMS ",sqrt(variance.x)," ",sqrt(variance.y)," ",sqrt(variance.z));
    assert(variance.x > 3*variance.y && variance.y > 3*variance.z);
    // The disk has mean squared distance R²/3, equally divided
    // between its axes. Convolution adds the slit variance w²/12.
    let expected = range_rgb*range_rgb/6+rgb(0.06*0.06/12);
    let error = variance/expected-float3_1;
    assert(abs(error.x) < 0.02 && abs(error.y) < 0.02 && abs(error.z) < 0.02);
    assert(abs(total.x/H-6) < 0.4 && abs(total.y/H-6) < 0.4 && abs(total.z/H-6) < 0.4);
    var other: float3[>..] = [];
    let area = Window { 70,3,68,9 };
    var many = cfg;
    many.jobs = 2;
    render(s,many,other,area);
    for c,i in other {
        assert(c == out[(i/area.width+area.y)*W+i%area.width+area.x]);
    }
    let wax = s.materials[0];
    s.materials[0].subsurface = 0;
    render(s,cfg,other);
    var control: float3[>..] = [];
    s.materials[0].subsurface_radius = float3_0;
    render(s,cfg,control);
    for c,i in control { assert(c == other[i]); }
    assert(control[W*(H/2)+W/2].x > 0.99);
    s.materials[0].subsurface = 1;
    render(s,cfg,other);
    for c,i in control { assert(c == other[i]); }
    s.materials[0] = wax;
    s.materials[0].subsurface = 0.25;
    render(s,cfg,other);
    for c,i in control { assert(distance(other[i],lerp(c,out[i],0.25)) < 0.00001); }
}

fn other_lights() {
    var s = Scene {};
    slit(s,1,false);
    s.suns.clear();
    point_light(s,v(0,0,2),rgb(14));
    var pixels: float3[>..] = [];
    let cfg = Render { width:W,height:H,spp:8 };
    render(s,cfg,pixels);
    assert(pixels[108].x > 0 && pixels[108].z == 0);
    s.lights[0].beam = cutscene::Beam { v(0,0,-1),4,0.12,0.42 };
    let point = pixels[108].x;
    render(s,cfg,pixels);
    assert(pixels[108].x > 0 && pixels[108].x < point && pixels[108].z == 0);
    s.lights[0].beam.range = 2;
    render(s,cfg,pixels);
    for c in pixels { assert(c == float3_0); }
    s.lights.clear();
    area_light(s,v(0,0,2),float3_0,v(0,1,0),0.05,0.1,rgb(34));
    render(s,cfg,pixels);
    var sum = float3_0;
    for y in H { sum += pixels[W*y+110]; }
    assert(sum.x > 0 && sum.z == 0);
    // Specular highlights, emission, and fully transmitted light stay local.
    s.materials[0].transmission = 1;
    s.materials[0].ior = 1.45;
    s.materials[0].emission = rgb(0.2);
    render(s,cfg,pixels);
    s.materials[0].subsurface = 0;
    var clear: float3[>..] = [];
    render(s,cfg,clear);
    for c,i in pixels { assert(c == clear[i]); }
}

// A constant tilted normal on a plane under uniform illumination has
// the same diffuse response at the donor and receiver, even on UV1.
fn mapped_plane() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    for uv in m.uvs { m.uvs1.push(float2 { uv.y,uv.x }); }
    let tex,problem = texture_rgb(s,1,1,[225,128,203],false);
    assert(problem == "");
    let mat = Material { albedo:float3_1,ior:1,normal_texture:tex,
        uv_sets:UVSets { normal:1 },subsurface_radius:v(0.14,0,0.14) };
    instance(s,add_mesh(s,m),Transform { scale:v(-1,1,1) },mat);
    s.camera = Camera { eye:v(0,0,1),aim:float3_0,ortho_height:0.65 };
    directional(s,v(-0.25,0,-1),0,rgb(PI));
    assert(validate(s) == "");
    let cfg = Render { width:27,height:27,spp:4 };
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    render(s,cfg,a);
    s.materials[0].subsurface = 1;
    render(s,cfg,b);
    assert(a[0].x > 0.1 && a[0].x < 0.9 && a == b);
}

fn check_asset() {
    var s = Scene {};
    slit(s,1,false);
    assert(save_scene(s,"build/wax.glb") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/wax.glb") == "");
    assert(copy.materials[0].subsurface_radius == range_rgb && copy.materials[0].subsurface == 1);
    for bad in [binary::f32_of_bits(0x7fc00000),binary::f32_of_bits(0x7f800000),-0.1] {
        s.materials[0].subsurface_radius = v(0,bad,0);
        assert(validate(s) != "" && save_scene(s,"build/bad-wax.glb") != "");
    }
    s.materials[0].subsurface_radius = range_rgb;
    s.materials[0].subsurface = 1.05;
    assert(validate(s) != "");
    // An unlit fallback has no diffuse term. Keep the optional authoring
    // data on reload in case the material becomes lit again.
    s.materials[0] = Material { albedo:float3_0,emission:float3_1,ior:1,unlit_base:true,
        subsurface:0.35,subsurface_radius:range_rgb };
    assert(save_scene(s,"build/wax-unlit.gltf") == "");
    assert(load_scene(copy,"build/wax-unlit.gltf") == "");
    assert(copy.materials[0].unlit_base && copy.materials[0].subsurface == 0.35);
    assert(copy.materials[0].subsurface_radius == range_rgb);
}

fn main() {
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    profile(1,false,a);
    profile(2,false,b);
    for c,i in a { assert(distance(c,b[i]) < 0.000001); }
    profile(1,true,b);
    other_lights();
    mapped_plane();
    check_asset();
}
