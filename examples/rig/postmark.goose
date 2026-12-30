// Postmark. One baked character hierarchy with a removable letter.
import shot from "../../src";
import postmark_model from "../../studies";

var line = viseme::Performance {};

fn stage(s: Scene&) {
    var studio = Mesh {};
    cyclorama(studio,10,5,-3.1,0.91,8);
    instance(s,add_mesh(s,studio),at(v(0,-0.032,0)),Material { albedo:v(0.137,0.354,0.433),roughness:0.73 });
    var slab = Mesh {};
    rounded_box(slab,v(1.13,0.063,0.263),0.015,3);
    let tile = add_mesh(s,slab);
    let sand = add_material(s,Material { albedo:v(0.744,0.528,0.329),roughness:0.66 });
    let clay = add_material(s,Material { albedo:v(0.687,0.451,0.253),roughness:0.66 });
    var stud = Mesh {};
    cylinder(stud,0.012,0.003,12,true);
    let fastener = add_mesh(s,stud);
    let bronze = add_material(s,Material { albedo:v(0.42,0.217,0.085),metallic:0.59,roughness:0.41 });
    for i in 22 {
        let z: f32 = (i-10.5)*postmark::STEP;
        instance(s,tile,at(v(0,-0.0315,z)),if i%3 == 2 { clay } else { sand });
        for side in [-1,1] { instance(s,fastener,at(v(0.513*side,0,z)),bronze); }
    }
}

fn draw(s: Scene&, f: Frame) {
    var actor = rig::Skeleton {};
    let tall = f.param("tall");
    let mail = f.param("mail") > 0.5;
    let take = postmark::perform(actor,line,f.time,tall,f.param("wave"),mail,f.param("talk") > 0.5);
    postmark::character(s,actor,postmark::proportions(tall),take,mail);
    if f.param("stage") > 0.5 { stage(s); }
    let follow = actor.joints[0].world.translation.z;
    let focus = v(0,0.61+0.079*tall,follow);
    let eye = focus+v(-1.28,0.52,3.8);
    s.camera = Camera { eye:eye,aim:focus,ortho_height:1.55+0.15*tall,aspect:0.9 };
    s.environment = v(0.21,0.28,0.39);
    area_light(s,focus+v(-1.45,1.94,1.89),focus,v(0,1,0),1.85,1.83,v(47,39,33));
    area_light(s,focus+v(1.67,1.12,-1.23),focus,v(0,1,0),1.31,1.57,v(32,26,19));
    area_light(s,focus+v(1.21,0.31,1.52),focus,v(0,1,0),1.51,1.1,v(8,10,14));
}

fn main() {
    postmark::speak(line);
    film(Film { title:"Postmark",frames:postmark::LAST+1,fps:postmark::HZ,
        render:Render { width:432,height:480,spp:8,jobs:2 },
        params:[Param { "tall",0,0,1 },Param { "wave",1,0,1 },Param { "mail",1,0,1 },
                Param { "talk",1,0,1 },Param { "stage",1,0,1 }],
        grade:Grade { denoise:0.72 } },draw);
}
