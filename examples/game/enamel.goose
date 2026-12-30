// Two mugs share the same blue paint, brass and mask atlas.
// Export with --set baked=1 to freeze the finishes for a game.
import shot from "../../src";

fn chips(s: Scene&) -> i32 {
    let w = 512;
    let h = 256;
    var pixels: float3[>..] = [];
    for j in h {
        let v0: f32 = (j+0.5)/h;
        let edge = max(0.0,1-26*min(abs(v0-0.51),abs(v0-0.81)));
        for i in w {
            let t: f32 = TAU*(i+0.5)/w;
            let p = v(5*trig::cos(t),31*v0,5*trig::sin(t));
            let grit = texture::cloud(p*4.7,37);
            let broad = texture::cloud(p,3);
            // Red holds small nicks. Green adds larger areas of missing paint.
            let grain = broad*0.52+grit*0.48+0.19*edge;
            let light = clamp(27*(grain-0.692),0.0,1.0);
            let heavy = clamp(31*(grain-0.573),0.0,1.0);
            pixels.push(v(light,heavy,0));
        }
    }
    let id,err = texture_linear(s,w,h,pixels);
    assert(err == "");
    id
}

fn draw(s: Scene&, f: Frame) {
    var cup = Mesh {};
    let profile = [float2 { 0,0.016 },float2 { 0.39,0.016 },float2 { 0.438,0.021 },
        float2 { 0.47,0.048 },float2 { 0.48,0.09 },float2 { 0.504,0.85 },
        float2 { 0.5,0.864 },float2 { 0.476,0.864 },float2 { 0.469,0.848 },
        float2 { 0.447,0.123 },float2 { 0.418,0.074 },float2 { 0,0.069 }];
    lathe_profile(cup,profile,96,55,true);
    var rim = Mesh {};
    torus(rim,0.491,0.027,96,12);
    var grip = Mesh {};
    let path = spline([v(0.49,0.72,0),v(0.67,0.758,0),v(0.816,0.64,0),v(0.812,0.456,0),
                       v(0.643,0.256,0),v(0.46,0.2,0)],8,false);
    sweep(grip,path,0.045,14,true);
    var drink = Mesh {};
    cylinder(drink,0.474,0.024,96,true);
    let paint = add_material(s,Material { albedo:v(0.015,0.294,0.414),roughness:0.31,clearcoat:0.16 });
    let metal = add_material(s,Material { albedo:v(0.96,0.482,0.146),roughness:0.59,metallic:0.96 });
    let ink = add_material(s,Material { albedo:v(0.008,0.032,0.07),roughness:0.23 });
    let tea = add_material(s,Material { albedo:v(0.099,0.024,0.008),roughness:0.08 });
    let shell = add_mesh(s,cup);
    let dark = add_mesh(s,rim);
    let handle = add_mesh(s,grip);
    let liquid = add_mesh(s,drink);
    let mask = chips(s);
    for side,i in [-1,1] {
        let center = v(0.582*side,0,0.126*side);
        let id = s.instances.len;
        let tilt: f32 = if i == 0 { PI+0.26 } else { -0.13 };
        instance(s,shell,at(center),paint);
        let channel = if i == 0 { ScalarChannel.Red } else { ScalarChannel.Green };
        let amt: f32 = if i == 0 { 0.7 } else { 1 };
        assert(wear::bind(s,id,metal,wear::Mask { texture:mask,channel:channel,amount:amt }) == "");
        if f.param("baked") > 0 { assert(wear::bake(s,id,512,256) == ""); }
        instance(s,dark,at(center+v(0,0.856,0)),ink);
        instance(s,handle,Transform { translation:center,rotation:spin(v(0,1,0),tilt) },paint);
        instance(s,liquid,at(center+v(0,0.74,0)),tea);
    }
    var table = Mesh {};
    plane(table,40,40);
    instance(s,add_mesh(s,table),at(v(0,0.016,0)),Material { albedo:v(0.36,0.249,0.174),roughness:0.77 });
    s.camera = Camera { eye:v(0.38,1.93,4.18),aim:v(0,0.4,0),fov:25 };
    s.environment = v(0.19,0.24,0.32);
    let up = v(0,1,0);
    area_light(s,v(-2,3,2),float3_0,up,1.6,2.1,v(119,108,95));
    area_light(s,v(3,2,1),float3_0,up,2.5,2.5,v(55,66,98));
    directional(s,v(-0.2,-0.65,0.86),4,rgb(1.7));
}

fn main() {
    film(Film { title:"Camp enamel",frames:1,fps:24,render:Render { width:512,height:288,spp:8 },
                params:[Param { "baked",0,0,1 }] },draw);
}
