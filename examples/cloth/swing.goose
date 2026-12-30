// A loose sleeve clamped to the wrist. The four upper straps can slide.
import shot from "../../src";
import swing from "../../studies";

var fabric = garment::State {};
var driver = garment::Driver {};
var motion = garment::Motion {};
var pattern = garment::Pattern {};

fn jacquard(s: Scene&) -> Material {
    var pixels: float3[>..] = [];
    let blue = v(0.018,0.07,0.145);
    let gold = v(0.99,0.466,0.053);
    let cream = v(0.94,0.85,0.59);
    for j in 384 {
        let y: f32 = (j+0.5)/384.0;
        for i in 512 {
            let x = fract((i+0.5)/256.0);
            let u = (x-0.05)/0.9;
            let h = min(y,1-y);
            let zig = abs(fract(8*u)-0.5);
            let line = abs(fract(10*y+0.46*zig)-0.5);
            var base = if line < 0.18 { v(0.028,0.155,0.232) } else { blue };
            if h < 0.107 { base = if line < 0.18 { cream } else { gold }; }
            if h < 0.036 || abs(h-0.12) < 0.007 { base = cream; }
            if min(x,1-x) < 0.072 { base = v(0.67,0.155,0.018); }
            pixels.push(base);
        }
    }
    let id,err = texture_linear(s,512,384,pixels[..]);
    if err.len > 0 { fail(err); }
    Material { albedo:float3_1,texture:id,roughness:0.72 }
}

fn display(s: Scene&, r: const rig::Skeleton&) {
    let grey = Material { albedo:v(0.27,0.39,0.5),metallic:0.74,roughness:0.25 };
    let brass = Material { albedo:v(0.84,0.43,0.075),metallic:0.8,roughness:0.21 };
    let dark = Material { albedo:v(0.021,0.036,0.052),roughness:0.4 };
    for &c in driver.colliders {
        var tip = Mesh {};
        sphere(tip,c.radius,1);
        let id = add_mesh(s,tip);
        let mat = if c.a == c.b { brass } else { grey };
        instance(s,id,rig::place(r,c.joint,at(c.a)),mat);
        if c.a == c.b { continue; }
        instance(s,id,rig::place(r,c.joint,at(c.b)),mat);
        var shaft = Mesh {};
        cylinder(shaft,c.radius,length(c.b-c.a),48,false);
        instance(s,add_mesh(s,shaft),rig::place(r,c.joint,at((c.a+c.b)*0.5)),mat);
    }
    var cuff = Mesh {};
    ring(cuff,0.040,0.072,0.022,0.004,64);
    instance(s,add_mesh(s,cuff),rig::place(r,2,at(v(0,-0.009,0))),brass);
    var hand = Mesh {};
    sphere(hand,1,1);
    let id = add_mesh(s,hand);
    instance(s,id,rig::place(r,2,Transform { translation:v(0,-0.059,0),scale:v(0.047,0.071,0.034) }),dark);
    instance(s,id,rig::place(r,2,Transform { translation:v(0.041,-0.049,0),
        rotation:spin(v(0,0,1),0.38),scale:v(0.018,0.031,0.019) }),dark);
    var cap = Mesh {};
    cylinder(cap,0.061,0.047,64,true);
    instance(s,add_mesh(s,cap),rig::place(r,0,at(v(0,0.015,0))),brass);
}

fn draw(s: Scene&, f: Frame) {
    if fabric.tick < 0 { swing::create(fabric,driver,motion,pattern); }
    var r = rig::Skeleton {};
    assert(garment::pose(r,motion,f.time));
    if f.param("sleeve") > 0.5 {
        let report = garment::seek(fabric,driver,motion,f.time);
        assert(report.status == garment::Status.Ok);
        var mesh = Mesh {};
        assert(garment::surface(mesh,fabric));
        instance(s,add_mesh(s,mesh),Transform {},jacquard(s));
    }
    if f.param("body") > 0.5 { display(s,r); }
    var stage = Mesh {};
    cyclorama(stage,6,3,-1.7,0.64,3);
    instance(s,add_mesh(s,stage),at(v(0,-0.045,0)),Material { albedo:v(0.091,0.125,0.136),roughness:0.8 });
    let focus = v(0.125,0.411,-0.076);
    let eye = focus+v(-0.49,0.36,1.52);
    s.camera = Camera { eye:eye,aim:focus,fov:32,focus:distance(eye,focus) };
    area_light(s,focus+v(-0.49,0.58,0.59),focus,v(0,1,0),0.6,0.8,v(8.7,8.2,7.3));
    area_light(s,focus+v(0.67,0.46,-0.45),focus,v(0,1,0),0.55,0.6,v(7.6,8.2,9.2));
    s.environment = v(0.058,0.071,0.075);
}

fn main() {
    film(Film { title:"Wrist turn",frames:61,fps:30,grade:Grade { denoise:0.94 },
        params:[Param { "sleeve",1,0,1 },Param { "body",1,0,1 }] },draw);
}
