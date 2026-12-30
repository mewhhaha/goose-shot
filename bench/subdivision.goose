import shot from "../src";

fn main() {
    var control = cage::Model {};
    let obj = "v -1 -1 -1\nv 1 -1 -1\nv 1 1 -1\nv -1 1 -1\nv -1 -1 1\nv 1 -1 1\nv 1 1 1\nv -1 1 1\nf 1 4 3 2\nf 5 6 7 8\nf 1 2 6 5\nf 4 8 7 3\nf 1 5 8 4\nf 2 3 7 6";
    assert(cage::from_obj(control,obj) == "");
    var stage = Scene {};
    let blue = add_material(stage,Material { albedo: v(0.026,0.28,0.41),metallic: 0.19,roughness: 0.41 });
    var creases: subdivision::Crease[>..] = [];
    for e in control.edges { creases.push(subdivision::Crease { cage::Pair { e.a,e.b },0 }); }
    for strength,i in [0.0 as f32,0.83,1.67,3.0] {
        for &c in creases { c.sharpness = strength; }
        var result = subdivision::Result {};
        var smooth = cage::Model {};
        let config = subdivision::Settings { level: 3 };
        assert(subdivision::evaluate(smooth,result,control,config,creases) == "");
        var m = Mesh {};
        var map = cage::RenderMap {};
        assert(cage::triangulate(m,map,smooth) == "");
        var low: f32 = 0;
        for p in m.positions { low = min(low,p.y); }
        let xf = Transform { v((i-1.5)*2.95,-low,0),spin(v(0,1,0),0.49) };
        instance(stage,add_mesh(stage,m),xf,blue);
    }
    var floor = Mesh {};
    plane(floor,42,42);
    instance(stage,add_mesh(stage,floor),Transform {},Material { albedo: v(0.21,0.235,0.25),roughness: 0.85 });
    let focus = v(0,1,0);
    stage.camera = Camera { eye: v(0,4.3,11),aim: focus,ortho_height: 3.8 };
    stage.environment = v(0.21,0.25,0.34);
    area_light(stage,v(-3.7,6.1,3.4),focus,v(0,1,0),2.2,5.7,v(191,176,154));
    area_light(stage,v(3.6,6,-3.3),focus,v(0,1,0),4,5,v(107,136,177));
    area_light(stage,v(4.5,2.7,5.7),focus,v(0,1,0),3.7,2.8,v(95,102,115));
    let cfg = Render { width: 864,height: 264,spp: 64,bounces: 1,jobs: 2 };
    var pixels: float3[>..] = [];
    render(stage,cfg,pixels);
    assert(save_frame("build/subdivision.png",cfg,Grade { denoise: 0.59 },pixels) == "");
}
