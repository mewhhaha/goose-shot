// A play bow for the Footfall dog (animal=0) or cat (animal=1). The motion
// lives in playbow.json. Edit the poses and run the film again. Distances
// in the sheet are in shoulder heights, so it fits both animals.
import shot from "../../src";
import footfall_model from "../../studies";

const SHEET = "examples/rig/playbow.json";
var sheet = poses::Sheet {};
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
    let take = footfall::Take { gait::Report {},gait::Reaction {} };
    sheet.scale = h;
    let r = poses::apply_quad(actor,ids,shape,sheet,f.time);
    if r.message != "" { fail(r.message); }
    if r.residual > 0.01*h {
        fail(str(quad::labels(shape)[r.joint]," misses its goal by ",r.residual," m at frame ",f.number));
    }
    footfall::show(s,coat,binding,actor,shape,image);
    footfall::portrait(s,kind,ids,h,f.time,take);
    if f.param("stage") > 0.5 {
        var wall = Mesh {};
        cyclorama(wall,14*h,6*h,-4*h,1.4*h,7*h);
        instance(s,add_mesh(s,wall),Transform { rotation:spin(v(0,1,0),-PI/2) },Material { albedo:v(0.42,0.52,0.5),roughness:0.9 });
    }
    // The cat carries its tail upright, even before the bow.
    let lift = if kind == footfall::CAT { 1.0 } else { 0.68 };
    let focus = v(0,lift,0.1)*h;
    let turn = f.param("view");
    let eye = focus+v(-6*trig::cos(turn),1,6*trig::sin(turn))*h;
    s.camera = Camera { eye:eye,aim:focus,ortho_height:h*2.35,aspect:1.5 };
    s.environment = v(0.49,0.57,0.67);
    directional(s,v(-0.49,-0.71,0.68),12,v(1.47,1.30,1.17));
    area_light(s,focus+v(-2.4,3.2,2.2)*h,focus,v(0,1,0),2.2*h,2.2*h,v(54,49,42)*h*h);
    area_light(s,focus+v(2.6,2.2,-1.8)*h,focus,v(0,1,0),2*h,2*h,v(22,28,34)*h*h);
}

fn main() {
    poses::open(sheet,SHEET,quad::labels(quad::dog()));
    film(Film { title:"Play bow",frames:101,fps:30,
        render:Render { width:540,height:360,spp:8,jobs:2 },
        grade:Grade { denoise:0.80,denoise_passes:2,denoise_range:0.22 },
        params:[Param { "animal",0,0,1 },Param { "stage",1,0,1 },
                Param { "view",0.4,-3.15,3.15 }] },draw);
}
