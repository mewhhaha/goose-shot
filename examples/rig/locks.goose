// Marigold. The animated fibres are instance zero for a vertex bake.
import shot from "../../src";
import locks from "../../studies";

var strands = groom::State {};
var driver = groom::Driver {};
var track = groom::Motion {};

fn copper(s: Scene&) -> Material {
    var texels: float3[>..] = [];
    for y in 96 {
        let t: f32 = (y+0.5)/96.0;
        for x in 64 {
            let strand: f32 = (x+0.5)/64.0;
            let dark = v(0.055,0.008,0.021);
            let light = v(0.642,0.109,0.032);
            let gold = v(0.96,0.427,0.085);
            let p = lerp(dark,light,ease(t,Ease.Smooth));
            let color = lerp(p,gold,ramp(t,0.61,1)*strand);
            texels.push(color*(0.54+strand*0.79));
        }
    }
    let id,err = texture_linear(s,64,96,texels[..]);
    if err.len > 0 { fail(err); }
    Material { albedo:float3_1,texture:id,roughness:0.39,clearcoat:0.07 }
}

fn bust(s: Scene&, shoulder: rig::Pose, head: rig::Pose) {
    let gold = Material { albedo:v(0.88,0.48,0.078),metallic:0.78,roughness:0.26 };
    let sea = Material { albedo:v(0.023,0.253,0.247),roughness:0.47 };
    let deep = Material { albedo:v(0.014,0.047,0.073),roughness:0.39 };
    let porcelain = Material { albedo:v(0.773,0.51,0.31),roughness:0.36,clearcoat:0.08 };
    let glass = Material { albedo:v(0.011,0.034,0.046),roughness:0.18,metallic:0.44 };
    var ball = Mesh {};
    sphere(ball,1,2);
    let oval = add_mesh(s,ball);
    let crossbar = normalize(mul(shoulder.rotation,spin(v(0,0,1),1.57079633)));
    var sleeve = Mesh {};
    var profile: float2[>..] = [];
    for i in 18 {
        let side: f32 = if i < 9 { -1 } else { 1 };
        let t: f32 = if i < 9 { i*0.19634954 } else { (17-i)*0.19634954 };
        profile.push(float2 { 0.073*trig::sin(t),side*(0.174+0.073*trig::cos(t)) });
    }
    lathe_profile(sleeve,profile[..],48,180,true);
    instance(s,add_mesh(s,sleeve),Transform { shoulder.translation,crossbar },sea);
    var seam = Mesh {};
    ring(seam,0.07,0.074,0.007,0.0014,48);
    let band = add_mesh(s,seam);
    for side in [-1,1] {
        let edge = garment::world_point(shoulder,v(side*0.147,0,0));
        instance(s,band,Transform { edge,crossbar },gold);
    }
    var neck = Mesh {};
    sweep(neck,[shoulder.translation,head.translation],0.049,40,true);
    instance(s,add_mesh(s,neck),Transform {},deep);
    let badge = garment::world_point(shoulder,v(0,0,0.072));
    instance(s,oval,Transform { badge,shoulder.rotation,v(0.036,0.036,0.012) },gold);
    instance(s,oval,Transform { badge+v(0,0,0.006),shoulder.rotation,v(0.026,0.026,0.012) },deep);
    instance(s,oval,Transform { badge+v(0,0,0.014),shoulder.rotation,v(0.011,0.011,0.007) },sea);
    var pedestal = Mesh {};
    lathe_profile(pedestal,[float2 { 0,0 },float2 { 0.12,0 },float2 { 0.12,0.021 },
        float2 { 0.109,0.026 },float2 { 0.092,0.064 },float2 { 0.084,0.13 },
        float2 { 0.106,0.193 },float2 { 0,0.202 }],64,32,true);
    instance(s,add_mesh(s,pedestal),Transform {},deep);
    var bezel = Mesh {};
    ring(bezel,0.116,0.121,0.009,0.0017,64);
    instance(s,add_mesh(s,bezel),at(v(0,0.016,0)),gold);
    instance(s,oval,Transform { head.translation,head.rotation,float3_1*0.13 },porcelain);
    let cap = garment::world_point(head,v(0,0.008,-0.01));
    instance(s,oval,Transform { cap,head.rotation,v(0.13,0.127,0.124) },
             Material { albedo:v(0.059,0.009,0.023),roughness:0.62 });
    let front = garment::world_point(head,v(0,0,0.109));
    instance(s,oval,Transform { front,head.rotation,v(0.093,0.043,0.033) },glass);
    for side in [-1,1] {
        let eye = garment::world_point(head,v(side*0.039,0.002,0.137));
        instance(s,oval,Transform { eye,head.rotation,v(0.012,0.017,0.007) },gold);
    }
}

fn draw(s: Scene&, f: Frame) {
    if track.times.len == 0 { locks::build(strands,driver,track,48); }
    driver.volume.strength = f.param("spread");
    let result = groom::seek(strands,driver,track,f.time);
    assert(result.status == groom::Status.Ok && !result.truncated);
    var hair = Mesh {};
    var style = locks::style();
    if f.param("guide") > 0.5 { style.children = 1; }
    assert(groom::fibres(hair,strands,driver,style));
    instance(s,add_mesh(s,hair),Transform {},copper(s));
    bust(s,driver.frames[0],driver.frames[1]);
    var stage = Mesh {};
    cyclorama(stage,5,2,-1.5,0.57,3);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.042,0.069,0.09),roughness:0.84 });
    let aim = v(0,0.323,0);
    let angle = f.param("camera");
    let eye = aim+v(1.34*trig::sin(angle),0.151,1.34*trig::cos(angle));
    let field: f32 = max(31,28*f.height/f.width);
    s.camera = Camera { eye:eye,aim:aim,fov:field,focus:distance(eye,aim) };
    area_light(s,aim+v(-0.49,0.65,0.64),aim,v(0,1,0),0.72,0.46,v(8.7,7.89,6.52));
    area_light(s,aim+v(0.22,0.53,-0.53),aim,v(0,1,0),0.67,0.41,v(9.8,8.35,7.32));
    area_light(s,aim+v(0.51,0.13,0.54),aim,v(0,1,0),0.63,0.69,v(3.2,3.8,4.4));
    s.environment = v(0.13,0.15,0.17);
}

fn main() {
    film(Film { title:"Marigold",frames:76,fps:30,params:[Param { "guide",0,0,1 },
        Param { "spread",0.27,0,1 },Param { "camera",0,-1.25,1.25 }],grade:Grade { denoise:0.95 } },draw);
}
