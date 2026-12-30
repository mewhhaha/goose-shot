// Cordial. An open-front cutaway shows the same closed-bottom moving
// vessel that the particles see. The gauge marks follow the cup.
import shot from "../../src";
import pour from "../../studies";

var fluid = liquid::State {};

fn body(s: Scene&, shape: i32, pose: rig::Pose, at0: float3, finish: i32) {
    instance(s,shape,Transform { liquid::world(pose,at0),pose.rotation },finish);
}

fn panel0(s: Scene&, size: float3, bevel: f32) -> i32 {
    var m = Mesh {};
    rounded_box(m,size,bevel,3);
    add_mesh(s,m)
}

fn fixture(s: Scene&, cup: liquid::Cup, pose: rig::Pose) {
    let teal = add_material(s,Material { albedo:v(0.013,0.215,0.232),roughness:0.31,clearcoat:0.27 });
    let mint = add_material(s,Material { albedo:v(0.45,0.8,0.74),roughness:0.26,clearcoat:0.22 });
    let navy = add_material(s,Material { albedo:v(0.018,0.046,0.072),roughness:0.3 });
    let brass = add_material(s,Material { albedo:v(0.92,0.515,0.106),metallic:0.86,roughness:0.25 });
    let h = cup.half;
    let w = cup.wall;
    let wall = panel0(s,v(w,2*h.y,2*(h.z+w)),0.0015);
    let rim = panel0(s,v(w+0.001,0.005,2*(h.z+w)+0.001),0.0011);
    for side in [-1,1] {
        let x = side*(h.x+0.5*w);
        body(s,wall,pose,v(x,0,0),teal);
        body(s,rim,pose,v(x,h.y-0.0025,0),brass);
    }
    let bottom = panel0(s,v(2*(h.x+w),w,2*(h.z+w)),0.0015);
    body(s,bottom,pose,v(0,-h.y-0.5*w,0),teal);
    let back = panel0(s,v(2*h.x,2*h.y,w),0.0012);
    body(s,back,pose,v(0,0,-h.z-0.5*w),mint);
    let lip = panel0(s,v(2*h.x,0.0046,w+0.001),0.001);
    for side in [-1,1] {
        body(s,lip,pose,v(0,h.y-0.0023,side*(h.z+0.5*w)),brass);
        body(s,lip,pose,v(0,-h.y+0.0023,side*(h.z+0.5*w)),teal);
    }
    let fine = panel0(s,v(0.007,0.0015,0.002),0.00039);
    let broad = panel0(s,v(0.016,0.002,0.002),0.00043);
    for i in 1..12 {
        let major = i%3 == 0;
        let x = -h.x+(if major { 0.008 } else { 0.0035 });
        body(s,if major { broad } else { fine },pose,v(x,0.01*(i-6),h.z+0.004),navy);
    }
    let post = panel0(s,v(0.068,0.118,0.04),0.012);
    instance(s,post,at(v(-0.08,0.059,-0.089)),navy);
    let foot = panel0(s,v(0.106,0.012,0.073),0.004);
    instance(s,foot,at(v(-0.08,0.006,-0.087)),teal);
    var pivot = Mesh {};
    cylinder(pivot,0.035,0.018,48,true);
    instance(s,add_mesh(s,pivot),Transform { v(-0.08,0.108,-0.061),spin(v(1,0,0),1.57079633) },brass);

    var pipe = Mesh {};
    cylinder(pipe,0.026,0.19,40,true);
    instance(s,add_mesh(s,pipe),at(v(-0.08,0.33,0)),teal);
    var spout = Mesh {};
    lathe_profile(spout,[float2 { 0.022,0 },float2 { 0.024,0 },float2 { 0.025,0.002 },
        float2 { 0.025,0.018 },float2 { 0.03,0.022 },float2 { 0.03,0.032 },
        float2 { 0.028,0.034 },float2 { 0,0.034 }],48,45,true);
    instance(s,add_mesh(s,spout),at(v(-0.08,0.205,0)),brass);
    var gasket = Mesh {};
    ring(gasket,0.023,0.026,0.005,0.001,48);
    instance(s,add_mesh(s,gasket),at(v(-0.08,0.215,0)),navy);
    var deck = Mesh {};
    cyclorama(deck,2,0.9,-0.25,0.08,18);
    instance(s,add_mesh(s,deck),Transform {},Material { albedo:v(0.032,0.077,0.122),roughness:0.39 });
}

fn draw(s: Scene&, f: Frame) {
    var p = liquid::Plan {};
    let fine = f.param("fine") > 0.5;
    let syrup = f.param("syrup");
    let c = pour::build(p,fine,0.000001+0.003999*syrup);
    let r = liquid::solve(fluid,p,c,f.time);
    assert(r.status == liquid::Status.Ok);
    let fx = f.param("effect") >= 0.5;
    if !fx { fixture(s,c.vessel,fluid.vessel); }
    let material = Material { albedo:v(0.96,0.183,0.014),roughness:0.17,emission:v(0.043,0.007,0.001),
                              ior:1.36,clearcoat:0.32,coat_roughness:0.12,transmission:0.18 };
    var m = Mesh {};
    if fluid.particles.len == 0 {
        // Blank lead-in frames retain the same camera and light rig.
        sphere(m,0.001,0);
        instance(s,add_mesh(s,m),at(p.inlets[0].center),Material { camera_visible:false });
    } else if f.param("points") > 0.5 {
        sphere(m,liquid::RADIUS*c.spacing,1);
        let id = add_mesh(s,m);
        let paint = add_material(s,material);
        for &parcel in fluid.particles { instance(s,id,at(parcel.position),paint); }
    } else {
        let surface = liquid::surface(m,fluid,liquid::Surface { step:0.39,support:1.63,level:0.63 });
        assert(surface.status == liquid::Status.Ok && surface.triangles > 0);
        instance(s,add_mesh(s,m),Transform {},material);
    }
    let aim = v(-0.008,0.111,0);
    s.camera = Camera { eye:v(0.026,0.327,0.65),aim:aim,ortho_height:0.261 };
    if fx {
        let target = v(-0.0175,0.10,0);
        s.camera = Camera { eye:target+v(0.034,0.216,0.65),aim:target,ortho_height:0.36,aspect:1.5 };
    }
    area_light(s,v(0.18,0.34,0.23),aim,v(0,1,0),0.20,0.15,v(1.7,1.3,1.1));
    area_light(s,v(-0.23,0.26,0.18),aim,v(0,1,0),0.18,0.24,v(1.24,0.98,0.76));
    area_light(s,v(-0.02,0.37,-0.25),aim,v(0,1,0),0.31,0.09,v(1.34,2.0,2.1));
    s.environment = v(0.17,0.23,0.26);
}

fn main() {
    film(Film { title:"Cordial",frames:88,fps:30,render:Render { width:432,height:288,spp:8,jobs:2 },
          params:[Param { "syrup",0,0,1 },Param { "fine",0,0,1 },Param { "effect",0,0,1 },
                  Param { "points",0,0,1 }],grade:Grade { denoise:0.92 } },draw);
}
