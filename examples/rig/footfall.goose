// Footfall. One interchangeable rig, three body plans.
import shot from "../../src";
import footfall_model from "../../studies";

var coat = Mesh {};
var binding = weights::Binding {};

fn draw(s: Scene&, f: Frame) {
    let kind = floor(f.param("animal")+0.5) as i64;
    let shape = footfall::breed(kind);
    let h = shape.fore.height;
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    if err != "" { fail(err); }
    if coat.positions.len == 0 { footfall::sculpt(coat,binding,actor,shape,ids,kind); }
    let mode = floor(f.param("gait")+0.5) as i64;
    if mode < 0 {
        // Stand still without any bones, as a model to try bind on.
        footfall::show(s,coat,binding,actor,shape);
        let still = footfall::Take { gait::Report {},gait::Reaction {} };
        footfall::portrait(s,kind,ids,h,0,still);
        let refused = evaluate_nodes(s);
        if refused != "" { fail(refused); }
        s.nodes.clear();
        s.node_text.clear();
        s.attachments.clear();
        s.palettes.clear();
        s.inverse_binds.clear();
        s.camera = Camera { eye:v(-4,0.9,0)*h,aim:v(0,0.9,0)*h,ortho_height:2.4*h,aspect:1.777778 };
        s.environment = v(0.5,0.6,0.7);
        return;
    }
    let effort = gait::Effort { strength:f.param("strength"),brace:f.param("brace"),
        impact:f.param("impact"),hit_time:f.param("hit_time") };
    let take = footfall::perform(actor,ids,shape,kind,mode,f.time,effort,f.param("lead_left") > 0.5);
    if take.hit.message != "" { fail(take.hit.message); }
    footfall::show(s,coat,binding,actor,shape);
    footfall::portrait(s,kind,ids,h,f.time,take);
    let follow = floor(f.param("follow_foot")+0.5) as i64;
    let angle = f.param("view");
    if f.param("stage") > 0.5 { footfall::meadow(s,h,angle,mode == 3,follow >= 0); }
    // The cat carries its tail above the hips through the whole stride.
    let lift = if kind == footfall::CAT { 1.106 } else if mode == 3 { 0.846 } else { 0.904 };
    var focus = v(0,lift,0)*h + v(0,0,take.report.travel);
    var rise: f32 = 0.672;
    var size: f32 = if kind == footfall::CAT { 2.59 } else if mode == 3 { 2.33 } else { 2.37 };
    // At ground level the gap under a pad is visible. Follow the
    // selected foot up into the swing and back to the same floor line.
    if follow >= 0 {
        let foot = actor.joints[ids.legs[follow].foot].world.translation;
        focus = v(foot.x,max(foot.y,0.10*h),foot.z-0.05*h);
        rise = 0.15;
        size = 0.40;
    }
    let eye = focus+v(-4*trig::cos(angle),rise,4*trig::sin(angle))*h;
    s.camera = Camera { eye:eye,aim:focus,ortho_height:h*size,aspect:1.777778 };
    s.environment = v(0.318,0.454,0.611);
    point_light(s,focus+v(-1.61,-0.6,-1.74)*h,v(2.39,2.42,3.07)*h*h);
    directional(s,v(0.735,-1,-0.649),3.3,v(3.42,2.95,2.36));
    directional(s,v(-0.74,-0.61,0.52),4,v(1.97,1.46,0.88));
    area_light(s,focus+v(-1.54,-0.433,1.57)*h,focus,v(0,1,0),2.61*h,0.72*h,v(9,11,15)*h*h);
}

fn main() {
    film(Film { title:"Footfall",frames:footfall::LAST+1,fps:footfall::HZ,
        render:Render { width:640,height:360,spp:8,jobs:2 },
        params:[Param { "animal",0,0,2 },Param { "gait",0,-1,3 },Param { "stage",1,0,1 },
                Param { "lead_left",0,0,1 },Param { "follow_foot",-1,-1,3 },
                Param { "view",0.44,-3.15,3.15 },Param { "strength",1,0.2,2 },
                Param { "brace",0.4,0,1 },Param { "impact",0,-1,1 },Param { "hit_time",1.5,0,4 }],
        grade:Grade { denoise:0.94,denoise_passes:2,denoise_range:0.27,vignette:0.17 } },draw);
}
