// Brass on blue. The staged props and stunt double share the same
// contact solver, hinges and offset body frames.
import shot from "../../src";
import stunt from "../../studies";

var motion = rigid::State {};
var setup = stunt::Setup {};
var actor = rig::Skeleton {};
var brass = Material { albedo:v(0.82,0.492,0.124),metallic:0.72,roughness:0.29 };
var ink = Material { albedo:v(0.014,0.039,0.07),roughness:0.35,metallic:0.4 };
var sea = Material { albedo:v(0.018,0.285,0.285),roughness:0.36,clearcoat:0.24 };
var shell = Material { albedo:v(0.92,0.755,0.565),roughness:0.33 };
var orange = Material { albedo:v(0.9,0.135,0.032),roughness:0.32 };

fn bind(s: Scene&, i: i64, first: i64, name: const u8[:], pose: Transform) {
    var ids: i64[>..] = [];
    for k in first..s.instances.len { ids.push(k); }
    let err = rigid::bind_body(s,name,setup.bodies[i],pose,ids[..]);
    if err.len > 0 { fail(err); }
}

fn sphere_part(s: Scene&, center: float3, radius: f32, material: Material) {
    var m = Mesh {};
    sphere(m,radius,1);
    instance(s,add_mesh(s,m),at(center),material);
}

fn panel(s: Scene&, center: float3, size: float3, material: Material, radius: f32) {
    var m = Mesh {};
    rounded_box(m,size,radius,3);
    instance(s,add_mesh(s,m),at(center),material);
}

fn hardware(s: Scene&, t: f32) {
    if setup.bodies.len != 11 { stunt::props(setup); }
    assert(rigid::solve(motion,setup.bodies[..],setup.config,t,setup.joints[..]));
    let names = stunt::hardware();
    for &body,i in setup.bodies {
        let start = s.instances.len;
        match body.shape {
            Sphere ball => { sphere_part(s,float3_0,ball.radius,brass); },
            Box b => {
                let colour = if i == 0 { ink } else if i == 1 { sea } else if i%2 == 0 { ink } else { orange };
                panel(s,float3_0,b.half*2,colour,0.017);
            },
        }
        if i == 0 {
            sphere_part(s,v(0,0.942,0),0.068,brass);
            for y in [-0.71 as f32,0.71 as f32] {
                panel(s,v(0.02,y,0.03),v(0.12,0.087,0.064),brass,0.018);
            }
        }
        if i == 1 {
            for y in [-0.35 as f32,0.35 as f32] {
                panel(s,v(0,y,0.037),v(0.674,0.619,0.025),ink,0.009);
                panel(s,v(0,y,0.047),v(0.615,0.56,0.026),sea,0.009);
                for x in [-0.298 as f32,0.298 as f32] {
                    for dy in [-0.27 as f32,0.27 as f32] { sphere_part(s,v(x,y+dy,0.058),0.017,brass); }
                }
            }
            panel(s,v(0.344,-0.047,0.064),v(0.08,0.24,0.056),brass,0.018);
            sphere_part(s,v(0.344,-0.024,0.119),0.059,brass);
        }
        if i >= 3 && i < 10 {
            sphere_part(s,v(-0.09,0,0),0.046,brass);
            panel(s,v(0.012,0,0.035),v(0.072,0.018,0.011),shell,0.004);
        }
        bind(s,i,start,names[i],rigid::transform(motion,i));
    }
}

fn double(s: Scene&, t: f32) {
    if setup.bodies.len != 10 { stunt::robot(setup); }
    assert(stunt::sample(actor,motion,setup,t));
    let names = stunt::labels();
    for &body,i in setup.bodies {
        let start = s.instances.len;
        let local = setup.bindings[i].local;
        let pose = rig::place(actor,i as i32,Transform { local.translation,local.rotation });
        match body.shape {
            Sphere ball => { sphere_part(s,float3_0,ball.radius,shell); },
            Box b => {
                let colour = if i == 0 { orange } else if i%2 == 0 { sea } else { shell };
                panel(s,float3_0,b.half*2,colour,if i == 0 { 0.065 } else { 0.038 });
                if i > 1 {
                    let radius: f32 = if i < 6 { 0.053 } else { 0.067 };
                    sphere_part(s,-local.translation,radius,ink);
                    panel(s,v(0,0.45*b.half.y,b.half.z),v(1.37*radius,0.021,0.012),brass,0.005);
                }
            },
        }
        if i == 0 {
            panel(s,v(0,0.057,0.104),v(0.239,0.15,0.028),ink,0.013);
            for k in 3 {
                panel(s,v((k-1)*0.065,0.057,0.123),v(0.039,0.078,0.02),if k == 0 { orange } else { brass },0.009);
            }
            panel(s,v(0,-0.118,0),v(0.33,0.05,0.23),ink,0.021);
        }
        if i == 1 {
            panel(s,v(0,0,0.107),v(0.23,0.087,0.079),ink,0.038);
            for x in [-0.049 as f32,0.049 as f32] {
                sphere_part(s,v(x,0,0.14),0.02,brass);
            }
            for x in [-0.144 as f32,0.144 as f32] { sphere_part(s,v(x,0,0),0.034,orange); }
        }
        bind(s,i,start,names[i],pose);
    }
}

fn draw(s: Scene&, f: Frame) {
    let robot = f.param("dummy") > 0.5;
    if robot { double(s,f.time); }
    else { hardware(s,f.time); }
    var stage = Mesh {};
    cyclorama(stage,16,6,-3.3,1.3,8);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.048,0.073,0.11),roughness:0.74 });
    let focus = if robot { v(0.63,0.755,0.18) } else { v(0.223,0.94,0) };
    let eye = focus+(if robot { v(0.76,1.42,3.55) } else { v(1.58,0.93,4.52) });
    let field: f32 = if robot { max(33,43*f.height/f.width) } else { max(29,50*f.height/f.width) };
    s.camera = Camera { eye:eye,aim:focus,fov:field,focus:distance(eye,focus) };
    area_light(s,focus+v(-1.7,2.1,1.75),focus,v(0,1,0),2.3,1.8,v(77,69,55));
    area_light(s,focus+v(0.95,1.6,-1.7),focus,v(0,1,0),1.8,1.4,v(64,78,88));
    area_light(s,focus+v(0.8,0.55,2.1),focus,v(0,1,0),2.6,1.7,v(22,25,29));
    s.environment = v(0.091,0.11,0.14);
}

fn main() {
    film(Film { title:"Brass on blue",frames:105,fps:30,params:[Param { "dummy",0,0,1 }],
        grade:Grade { denoise:0.93,vignette:0.11 } },draw);
}
