import shot from "../src";
import .clay_form;

fn display(s: Scene&, session: const clay::Session&, x: f32, angle: f32) {
    var m = Mesh {};
    let plan,err = clay::remesh(m,session);
    print(session.cursor," strokes, ",m.positions.len," vertices ",err);
    assert(err == "");
    let xf = Transform { translation: v(x,0,0),rotation: spin(v(0,1,0),angle) };
    instance(s,add_mesh(s,m),xf,Material { albedo: v(0.622,0.245,0.141),roughness: 0.68 });
}

fn main() {
    var clay_head = clay::Session {};
    portrait::sculpt(clay_head,0.0234375);
    var s = Scene {};
    display(s,clay_head,1.91,-0.84);
    display(s,clay_head,0,0);
    while clay_head.cursor > 5 { assert(clay::undo(clay_head)); }
    display(s,clay_head,-1.98,0.46);
    var floor = Mesh {};
    plane(floor,160,160);
    instance(s,add_mesh(s,floor),at(v(0,-0.8,0)),Material { albedo: v(0.135,0.202,0.23),roughness: 0.79 });
    let target = v(0,0.012,0.11);
    s.camera = Camera { eye: v(0,1.61,9),aim: target,ortho_height: 2.43 };
    s.environment = v(0.19,0.26,0.33);
    area_light(s,v(-3,4.5,4),target,v(0,1,0),2.2,2.8,v(104,95,85));
    area_light(s,v(3.2,4.9,-1.7),target,v(0,1,0),2.2,2.5,v(51,72,97));
    area_light(s,v(3.1,2.8,3),target,v(0,1,0),3,3,v(31,35,39));
    area_light(s,v(0,0.09,4.7),v(0,-0.2,0),v(0,1,0),5,2,v(39,44,55));
    let cfg = Render { width: 900,height: 344,spp: 32,bounces: 1,jobs: 2 };
    var color: float3[>..] = [];
    render(s,cfg,color);
    assert(save_frame("build/clay.png",cfg,Grade { denoise: 0.6 },color) == "");
}
