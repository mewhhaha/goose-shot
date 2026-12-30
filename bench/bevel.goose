// Orthographic comparison with identical lighting and placement angle.
import shot from "../src";
import .bracket;

fn main() {
    var stage = Scene {};
    let steel = add_material(stage,Material { albedo: v(0.32,0.40,0.45),metallic: 0.33,roughness: 0.34 });
    let enamel = add_material(stage,Material { albedo: v(0.055,0.38,0.64),metallic: 0.33,roughness: 0.32 });
    for steps,i in [0,2,6] {
        var shape = Mesh {};
        var slots: i64[>..] = [];
        bracket::build(shape,slots);
        var r = bevel::Report {};
        let cfg = if steps == 0 { bevel::Settings { 0.1,1,110 } } else { bevel::Settings { 0.10,steps } };
        assert(bevel::apply(shape,r,cfg,[],slots) == "");
        let pose = Transform { v((i-1)*2.34,0.82,0),spin(v(0,1,0),0.54) };
        for mat,slot in [steel,enamel] {
            var piece = Mesh {};
            assert(bevel::part(piece,shape,r,slot) == "");
            instance(stage,add_mesh(stage,piece),pose,mat);
        }
    }
    var floor = Mesh {};
    plane(floor,42,42);
    instance(stage,add_mesh(stage,floor),Transform {},Material { albedo: v(0.12,0.14,0.17),roughness: 0.85 });
    let focus = v(0,0.83,0);
    stage.camera = Camera { eye: v(0,4.1,10),aim: focus,ortho_height: 2.45 };
    stage.environment = v(0.39,0.48,0.65);
    area_light(stage,v(-3.7,6.1,3.4),focus,v(0,1,0),2.2,5.7,v(265,248,203));
    area_light(stage,v(3.6,6,-3.3),focus,v(0,1,0),4,5,v(107,136,177));
    area_light(stage,v(4.5,2.7,5.7),focus,v(0,1,0),3.7,2.8,v(174,182,193));
    let cfg = Render { width: 864,height: 288,spp: 96,bounces: 1,jobs: 2 };
    var pixels: float3[>..] = [];
    render(stage,cfg,pixels);
    assert(save_frame("build/bevel.png",cfg,Grade { denoise: 0.59 },pixels) == "");
}
