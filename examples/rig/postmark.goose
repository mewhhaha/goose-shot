// Postmark. One baked character hierarchy with a removable letter.
import shot from "../../src";
import postmark_model from "../../studies";

var line = viseme::Performance {};

fn stage(s: Scene&) {
    var studio = Mesh {};
    cyclorama(studio,10,5,-3.1,0.91,8);
    instance(s,add_mesh(s,studio),at(v(0,-0.032,0)),Material { albedo:v(0.113,0.332,0.412),roughness:0.73 });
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
    let wave = f.param("wave");
    let effort = postmark::Effort { f.param("strength"),f.param("brace"),f.param("load"),
                                    f.param("impact"),f.param("hit_time") };
    let take = postmark::perform(actor,line,f.time,tall,wave,mail,f.param("talk") > 0.5,effort);
    postmark::character(s,actor,postmark::proportions(tall),take,mail);
    if f.param("stage") > 0.5 { stage(s); }
    let follow = actor.joints[0].world.translation.z;
    let focus = v(0,0.62+0.085*tall,follow);
    // A half-wave extends sideways farther than either endpoint.
    // Frame the entire take once, so a sudden blow never moves the lens.
    let sideways = 2.5*wave*(1-wave);
    let extra = max(ramp(effort.load,0,0.12),ramp(abs(effort.impact),0,0.4));
    let room = if wave > 0 { max(sideways,extra) } else { 0.0 };
    let aim = focus+v(0.037*room,0,0);
    let eye = aim+v(-1.28,0.52,3.8);
    let height = 1.55+0.15*tall+(0.24-0.09*tall)*room;
    s.camera = Camera { eye:eye,aim:aim,ortho_height:height,aspect:0.9 };
    // A broad low bounce gives the dark trousers and sleeve folds an edge.
    area_light(s,focus+v(-1.6,-0.48,1.3),focus,v(0,1,0),1.37,0.8,v(3.2,4.35,6.1));
    s.environment = v(0.21,0.28,0.39);
    area_light(s,focus+v(-1.45,1.94,1.89),focus,v(0,1,0),1.85,1.83,v(50,41,34));
    area_light(s,focus+v(1.67,1.12,-1.23),focus,v(0,1,0),1.31,1.57,v(38,30,22));
    area_light(s,focus+v(1.21,0.31,1.52),focus,v(0,1,0),1.51,1.1,v(10,13,17));
}

fn main() {
    postmark::speak(line);
    film(Film { title:"Postmark",frames:postmark::LAST+1,fps:postmark::HZ,
        render:Render { width:432,height:480,spp:8,jobs:2 },
        params:[Param { "tall",0,0,1 },Param { "wave",1,0,1 },Param { "mail",1,0,1 },
                Param { "talk",1,0,1 },Param { "stage",1,0,1 },
                Param { "strength",1,0.2,2 },Param { "brace",0.4,0,1 },Param { "load",0,0,0.5 },
                Param { "impact",0,-1,1 },Param { "hit_time",1.28,0,3 }],
        grade:Grade { denoise:0.88,vignette:0.19 } },draw);
}
