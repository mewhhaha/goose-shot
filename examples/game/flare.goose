// Flare. The front rim and brass guard occlude the volume through
// the ordinary scene depth pass. The flame adds its own radiance.
import shot from "../../src";
import flare from "../../studies";

var medium = volume::Field {};
var camera0 = Camera {};

fn burner(s: Scene&, heat: f32) {
    let paint = add_material(s,Material { albedo:v(0.011,0.28,0.32),roughness:0.3,clearcoat:0.49 });
    let rubber = add_material(s,Material { albedo:v(0.01,0.018,0.026),roughness:0.65 });
    let brass = add_material(s,Material { albedo:v(0.92,0.49,0.13),metallic:0.84,roughness:0.26 });
    let copper = add_material(s,Material { albedo:v(0.79,0.24,0.088),metallic:0.75,roughness:0.34 });
    var body = Mesh {};
    lathe_profile(body,[float2 { 0,0.021 },float2 { 0.325,0.021 },float2 { 0.345,0.033 },
        float2 { 0.35,0.05 },float2 { 0.35,0.114 },float2 { 0.343,0.135 },
        float2 { 0.328,0.148 },float2 { 0.242,0.174 },float2 { 0.224,0.19 },
        float2 { 0.224,0.217 },float2 { 0,0.217 }],64,40,true);
    instance(s,add_mesh(s,body),Transform {},paint);
    var foot = Mesh {};
    cylinder(foot,0.33,0.03,64,true);
    instance(s,add_mesh(s,foot),at(v(0,0.016,0)),rubber);
    var trim = Mesh {};
    ring(trim,0.345,0.354,0.018,0.004,64);
    instance(s,add_mesh(s,trim),at(v(0,0.064,0)),brass);
    var cap0 = Mesh {};
    ring(cap0,0.154,0.244,0.045,0.008,64);
    instance(s,add_mesh(s,cap0),at(v(0,0.215,0)),brass);
    var mouth = Mesh {};
    lathe_profile(mouth,[float2 { 0.17,0.214 },float2 { 0.19,0.232 },float2 { 0.19,0.271 },
        float2 { 0.216,0.31 },float2 { 0.216,0.324 },float2 { 0.171,0.324 },
        float2 { 0.157,0.31 },float2 { 0.147,0.228 }],64,48,true);
    instance(s,add_mesh(s,mouth),Transform {},copper);
    var grate = Mesh {};
    cylinder(grate,0.152,0.03,48,true);
    instance(s,add_mesh(s,grate),at(v(0,0.243,0)),
             Material { albedo:rgb(0.026),roughness:0.6,emission:v(4.5,1.2,0.05)*heat });
    var screws = Mesh {};
    sphere(screws,0.013,1);
    let stud = add_mesh(s,screws);
    var posts = Mesh {};
    for i in 12 {
        let angle: f32 = i*6.28318530718/12;
        let out0 = v(trig::cos(angle),0,trig::sin(angle));
        instance(s,stud,at(out0*0.345+v(0,0.107,0)),brass);
        if i%3 != 1 { continue; }
        let path = spline([out0*0.269+v(0,0.15,0),out0*0.267+v(0,0.214,0),
            out0*0.245+v(0,0.317,0),out0*0.252+v(0,0.445,0)],4,false);
        sweep(posts,path[..],0.008,10,true);
    }
    instance(s,add_mesh(s,posts),Transform {},brass);
    var rail = Mesh {};
    ring(rail,0.239,0.263,0.026,0.006,64);
    instance(s,add_mesh(s,rail),at(v(0,0.439,0)),brass);
}

fn draw(s: Scene&, f: Frame) {
    let kind = if f.param("kind") > 1.5 { flare::Kind.Flame }
               else if f.param("kind") > 0.5 { flare::Kind.Dust } else { flare::Kind.Smoke };
    let enabled = f.param("volume") > 0.5;
    if enabled {
        let report = flare::sample(medium,kind,f.time,f.param("seed") as u64);
        if report.status != volume::Status.Ok { fail(volume::reason(report.status)); }
        let budget = volume::screen_budget(medium,f.width,f.height);
        if budget != volume::Status.Ok { fail(volume::reason(budget)); }
    }
    let heat = if kind == flare::Kind.Flame { ramp(f.time,0.04,0.24)*(1-ramp(f.time,1.38,1.66)) } else { 0.0 };
    burner(s,heat);
    if heat > 0 { point_light(s,v(0,0.54,0.03),v(0.50,0.106,0.012)*heat); }
    var stage = Mesh {};
    cyclorama(stage,6,2,-1.34,0.49,4);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.028,0.059,0.10),roughness:0.56 });
    camera0 = flare::camera();
    s.camera = camera0;
    area_light(s,v(-1.3,2.1,0.87),v(0,0.15,0),v(0,1,0),0.94,1.2,v(23,18,14));
    area_light(s,v(1.3,0.91,0.24),v(0,0.12,0),v(0,1,0),0.39,1.24,v(7,11,14));
    area_light(s,v(0.32,1.32,-0.69),v(0,0.43,0),v(0,1,0),0.62,0.67,v(2.8,5.5,6.1));
    s.environment = v(0.085,0.113,0.146);
    s.screen_passes.push(screen::Stage { name:"atmosphere",enabled:enabled });
}

fn shade(p: const screen::Pixel&, e: const screen::Effect&) -> float3,bool {
    if e.name != "atmosphere" { return float3_0,false; }
    let cam = view(camera0,p.width,p.height);
    let result = volume::pixel(medium,cam,p.x,p.y,screen::depth(p));
    return volume::over(result,screen::color(p)),result.status == volume::Status.Ok;
}

fn main() {
    let effects = [screen::Effect { name:"atmosphere",depth:true }];
    film_with_passes(Film { title:"Flare",frames:41,fps:20,render:Render { width:352,height:440,spp:8,jobs:2 },
        params:[Param { "kind",0,0,2 },Param { "seed",79,1,65536 },Param { "volume",1,0,1 }],
        grade:Grade { denoise:0.7 } },effects,draw,shade);
}
