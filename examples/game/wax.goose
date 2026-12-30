// Sunlight through shutters. Turn scatter down to zero for a hard shadow.
import shot from "../../src";

fn pillar(s: Scene&, center: float3, radius: f32, height: f32, tint: float3, amount: f32) {
    var body = Mesh {};
    let r = radius;
    let h = height;
    lathe_profile(body,[float2 { 0,0 },float2 { r*0.94,0 },float2 { r*0.98,0.008 },
        float2 { r,0.025 },float2 { r,h-0.029 },float2 { r*0.985,h-0.012 },
        float2 { r*0.95,h },float2 { r*0.82,h-0.003 },float2 { r*0.58,h-0.027 },
        float2 { 0.068,h-0.037 },float2 { 0,h-0.035 }],96,55,true);
    for &p in body.positions {
        if p.y > h-0.06 {
            p.y += 0.014*trig::sin(12*p.x+5*p.z)+0.008*trig::sin(14*p.z-5*p.x);
        }
    }
    recompute_normals(body);
    let finish = Material { albedo:tint,roughness:0.54,ior:1.425,subsurface:amount,
        subsurface_radius:v(0.211,0.121,0.067) };
    instance(s,add_mesh(s,body),at(center),finish);
    var wick = Mesh {};
    let thread = spline([v(0,-0.05,0),v(0,0,0),v(0.008,0.046,0.01),v(0.039,0.081,0.003)],6,false);
    sweep(wick,thread,0.011,9,true);
    instance(s,add_mesh(s,wick),at(center+v(0,h,0)),Material { albedo:v(0.043,0.017,0.004) });
}

fn draw(s: Scene&, f: Frame) {
    let a = f.param("scatter");
    pillar(s,v(-0.54,0.049,0.055),0.29,1.14,v(0.98,0.68,0.33),a);
    pillar(s,v(0.08,0.049,-0.271),0.326,1.53,v(0.93,0.81,0.74),a);
    pillar(s,v(0.43,0.049,0.34),0.245,0.767,v(0.97,0.328,0.223),a);
    var tray = Mesh {};
    lathe_profile(tray,[float2 { 0,0 },float2 { 0.87,0 },float2 { 0.951,0.027 },
        float2 { 0.985,0.075 },float2 { 0.986,0.105 },float2 { 0.964,0.109 },
        float2 { 0.952,0.078 },float2 { 0.909,0.049 },float2 { 0,0.049 }],96,58,true);
    instance(s,add_mesh(s,tray),Transform {},Material { albedo:v(0.022,0.147,0.195),roughness:0.57 });
    var rim = Mesh {};
    torus(rim,0.975,0.012,96,10);
    instance(s,add_mesh(s,rim),at(v(0,0.106,0)),Material { albedo:v(0.87,0.57,0.32),roughness:0.34,metallic:0.94 });
    var stage = Mesh {};
    cyclorama(stage,18,8,-2.8,0.43,6);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.053,0.112,0.151),roughness:0.85 });
    let light = normalize(v(-0.61,0.37,1));
    let slant = normalize(v(1,0.157,0));
    let up = normalize(cross(light,slant));
    var blinds = Mesh {};
    for j in -18..19 {
        rectangle(blinds,light*2.7+up*(0.214+j*0.47),slant*22,up*0.236);
    }
    instance(s,add_mesh(s,blinds),Transform {},Material { albedo:float3_0,camera_visible:false });
    directional(s,-light,0.26,v(6.6,5.58,4.47));
    directional(s,v(-1,-0.55,-0.6),8,v(0.91,1.04,1.32));
    directional(s,v(0.55,-1,-0.66),12,v(0.68,0.78,1.02));
    point_light(s,v(1.46,2.52,1.18),v(3.2,3.8,4.1));
    s.camera = Camera { eye:v(1.42,2.38,4.97),aim:v(0,0.757,0),fov:23.1 };
}

fn main() {
    film(Film { title:"Last light",frames:1,fps:24,render:Render { width:512,height:288,spp:8 },
        params:[Param { "scatter",0.85,0,1 }] },draw);
}
