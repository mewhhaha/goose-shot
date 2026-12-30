// Skipper. The same mask mixes water and foam in the pool and cuts out
// just the whitewater for a game atlas on a transparent background.
import shot from "../../src";

var waves = water::State {};
var splash = water::Whitewater {};
const HIT: f32 = 0.125;

fn skip(s: Scene&, t: f32) {
    let a = t-HIT;
    let speed: f32 = if a < 0 { -2.35 } else { 1.86 };
    let p = v(4.5*a,0.023+speed*a-4.905*a*a,-0.36*a);
    let tilt = mul(spin(v(0,0,1),0.17),spin(v(0,1,0),17*a));
    var disk = Mesh {};
    let profile = [float2 { 0,-0.026 },float2 { 0.058,-0.025 },float2 { 0.076,-0.019 },
        float2 { 0.083,0 },float2 { 0.076,0.019 },float2 { 0.058,0.025 },float2 { 0,0.026 }];
    lathe_profile(disk,profile[..],32,89,true);
    instance(s,add_mesh(s,disk),Transform { p,tilt },Material {
        albedo:v(0.984,0.097,0.008),roughness:0.26,clearcoat:0.36 });
    var crown = Mesh {};
    ring(crown,0.043,0.058,0.004,0.001,32);
    let top = p+rotate(tilt,v(0,0.026,0));
    instance(s,add_mesh(s,crown),Transform { top,tilt },Material {
        albedo:v(0.94,0.57,0.096),metallic:0.68,roughness:0.27 });
}

fn draw(s: Scene&, f: Frame) {
    let overlay = f.param("overlay") > 0.5;
    let pool = water::Pool { width:3.5,depth:3.6,columns:191,rows:201,mean_depth:0.11,damping:2.1,hz:120,
        drops:[water::Drop { HIT,float2_0,0.235,-1.72*f.param("power") }] };
    let c = water::Splash { enabled:f.param("effect") > 0.5,seed:f.param("seed") as u64,
                            burst:155,launch:1.55,decay:1.32 };
    var sheet = Mesh {};
    let report = water::splash_surface(sheet,splash,waves,pool,c,f.time);
    assert(report.status == water::SplashStatus.Ok && report.clipped == 0);
    let surface = add_mesh(s,sheet);
    var foam = Material { albedo:v(0.69,0.92,0.95),roughness:0.75,ior:1.333 };
    if overlay {
        foam.alpha_mask = true;
        foam.alpha_cutoff = 0.086;
        foam.camera_visible = c.enabled;
        instance(s,surface,Transform {},foam);
    } else {
        let water0 = Material { albedo:v(0.005,0.11,0.157),roughness:0.24,
                                 metallic:0.28,clearcoat:0.17,ior:1.333 };
        instance(s,surface,Transform {},water0);
        if c.enabled {
            let suds = add_material(s,foam);
            assert(wear::bind(s,0,suds,wear::Mask { vertex:true,channel:ScalarChannel.Alpha }) == "");
        }
        skip(s,f.time);
    }
    if splash.droplets.len > 0 {
        var pearl = Mesh {};
        sphere(pearl,1,1);
        let model = add_mesh(s,pearl);
        let glass = add_material(s,Material { albedo:v(0.28,0.78,0.92),clearcoat:0.66,
            roughness:0.15,coat_roughness:0.12,metallic:0.14,ior:1.33,emission:v(0.017,0.089,0.124) });
        for d in splash.droplets {
            let q = rig::swing(v(0,1,0),unit(d.velocity),v(1,0,0));
            let scale = v(0.89,1.08+0.23*length(d.velocity),0.89)*d.radius;
            instance(s,model,Transform { d.position,q,scale },glass);
        }
    }
    let y: f32 = if overlay { 0 } else { 0.14 };
    let h: f32 = if overlay { 1.86 } else { 1.34 };
    s.camera = Camera { eye:v(0,1.47+y,2.24),aim:v(0,y,0),ortho_height:h };
    area_light(s,v(-0.88,1.52,-0.74),float3_0,v(0,1,0),1.85,0.26,v(7,11,14));
    area_light(s,v(-1.14,1.18,0.53),float3_0,v(0,1,0),1.31,1.38,v(14,14.4,13.2));
    directional(s,v(0.62,-1,-0.62),0.46,v(2.82,2.71,2.36));
    s.environment = v(0.14,0.23,0.29);
}

fn main() {
    film(Film { title:"Skipper",frames:36,fps:24,render:Render { width:320,height:240,spp:8,jobs:2 },
          params:[Param { "overlay",0,0,1 },Param { "power",1,0,1.2 },
                  Param { "effect",1,0,1 },Param { "seed",41,0,65535 }],grade:Grade { denoise:0.63 } },draw);
}
