// Footfall. One interchangeable rig, three body plans.
import shot from "../../src";
import footfall_model from "../../studies";

var coat = Mesh {};
var binding = weights::Binding {};
var pixels: float3[>..] = [];

fn draw(s: Scene&, f: Frame) {
    let kind = floor(f.param("animal")+0.5) as i64;
    let shape = footfall::breed(kind);
    let h = shape.fore.height;
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    if err != "" { fail(err); }
    let image = footfall::prepare(s,coat,binding,pixels,actor,shape,ids,kind);
    let mode = floor(f.param("gait")+0.5) as i64;
    if mode < 0 {
        // Stand still without any bones, as a model to try bind on.
        footfall::show(s,coat,binding,actor,shape,image);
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
    let stage = f.param("stage") > 0.5;
    footfall::show(s,coat,binding,actor,shape,image,stage);
    footfall::portrait(s,kind,ids,h,f.time,take);
    let follow = floor(f.param("follow_foot")+0.5) as i64;
    let angle = f.param("view");
    if stage { footfall::meadow(s,h,angle,mode == 3,follow >= 0,take.report.travel); }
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
    s.environment = v(0.37,0.48,0.64);
    directional(s,v(-0.71,-0.91,0.61),3,v(4.47,3.61,2.35));
    directional(s,v(0.81,-0.61,-0.63),9,v(1.81,2.08,2.5));
    area_light(s,focus+v(-1.82,-0.12,1.38)*h,focus,v(0,1,0),2.35*h,1.8*h,v(4.3,4.7,5.1)*h*h);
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
