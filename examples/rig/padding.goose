// Two thickness maps on the same posed bone and muscle support.
import shot from "../../src";

var lean = fat::State {};
var full = fat::State {};
const HZ: i64 = 60;
const ROWS: i64 = 20;
const SIDES: i64 = 24;

fn tension(t: f32) -> f32 {
    ease(ramp(t,1.42,1.9),Ease.Smooth)*(1-ease(ramp(t,2.3,2.48),Ease.Smooth))
}

fn clearance(t: f32, strap: f32) -> f32 { 0.024-0.019*tension(t)*strap }

fn pose(skeleton: rig::Skeleton&, ids: arm::Rig, t: f32) -> f32 {
    let move = ease(ramp(t,0.12,1.1),Ease.Smooth)*(1-ramp(t,2.65,3.3));
    let twist = ease(ramp(t,1.2,2.5),Ease.Smooth);
    assert(arm::pose(skeleton,ids,move*1.24,twist*move*1.31));
    move
}

fn prepare(s: fat::State&, rest: const Mesh&, thickness: f32) {
    var paint: fat::Paint[>..] = [];
    for uv in rest.uvs {
        let middle = ease(ramp(min(uv.y,1-uv.y),0.015,0.31),Ease.Smooth);
        paint.push(fat::Paint { 0,1,middle });
    }
    let firm = fat::Region { thickness:0.002,attachment:1 };
    let soft = fat::Region { thickness:thickness,attachment:0.22,compression:0.73,damping:16 };
    assert(fat::bind(s,rest,[firm,soft],paint[..],fat::Settings { hz:HZ }).status == fat::Status.Ok);
}

fn advance_pair(skeleton: rig::Skeleton&, model: const bone::Model&, ids: arm::Rig, f: Frame, goal: i64) {
    var biceps = muscle::Binding {};
    var triceps = muscle::Binding {};
    assert(muscle::upper(biceps,skeleton,model,ids).status == muscle::Status.Ok);
    assert(muscle::upper(triceps,skeleton,model,ids,true).status == muscle::Status.Ok);
    let start = if goal < lean.tick { 0 } else { lean.tick+1 };
    for tick in start..goal+1 {
        let time: f32 = tick*1.0/HZ;
        let level = pose(skeleton,ids,time);
        var front = muscle::Sample {};
        var back = muscle::Sample {};
        assert(muscle::sample(front,biceps,skeleton,model,level*f.param("effort")).status == muscle::Status.Ok);
        assert(muscle::sample(back,triceps,skeleton,model).status == muscle::Status.Ok);
        var support = Mesh {};
        assert(arm::envelope(support,skeleton,model,ids,front,back,ROWS,SIDES));
        if tick == 0 {
            prepare(lean,support,0.006);
            prepare(full,support,0.016);
            continue;
        }
        var x: f32[>..] = [];
        for uv in support.uvs { x.push(uv.y); }
        var limits: f32[>..] = [];
        let depth = clearance(time,f.param("strap"));
        assert(fat::strap(limits,x[..],0.5,0.05,0.14,depth,0.024));
        assert(fat::step(lean,support,limits[..]).status == fat::Status.Ok);
        assert(fat::step(full,support,limits[..]).status == fat::Status.Ok);
    }
}

fn character(scene: Scene&, f: Frame, layer: const fat::State&, at0: float3,
             skeleton: const rig::Skeleton&, model: const bone::Model&) {
    let x = at(at0);
    for &b in model.bones {
        var shape = Mesh {};
        assert(bone::surface(shape,b));
        var place = rig::place(skeleton,b.joint);
        place.translation += at0;
        instance(scene,add_mesh(scene,shape),place,Material { albedo:v(0.94,0.81,0.56),roughness:0.38 });
    }
    var mesh = Mesh {};
    assert(fat::surface(mesh,layer));
    if f.param("map") > 0.5 { assert(fat::inspect(scene,layer,0.016,x)); }
    else { instance(scene,add_mesh(scene,mesh),x,Material { albedo:v(0.82,0.42,0.075),roughness:0.42 }); }
    if f.param("strap") > 0 {
        let depth = clearance(layer.tick*1.0/HZ,f.param("strap"));
        var points: float3[>..] = [];
        for row in 9..12 {
            for j in SIDES {
                let i = row*(SIDES+1)+j;
                let n = normalize(layer.normals[i]);
                let free = max(0.0,depth-layer.current[i].depth);
                points.push(mesh.positions[i]+n*(free+0.0007));
            }
        }
        var band = Mesh {};
        loft(band,points[..],SIDES,LoftOptions {});
        instance(scene,add_mesh(scene,band),x,Material { albedo:v(0.024,0.044,0.061),roughness:0.49 });
    }
}

fn draw(s: Scene&, f: Frame) {
    var skeleton = rig::Skeleton {};
    var model = bone::Model {};
    let ids,err = arm::build(skeleton,model);
    if err.len > 0 { fail(err); }
    let goal = floor(f.time*HZ+0.5) as i64;
    advance_pair(skeleton,model,ids,f,goal);
    let tilt = pose(skeleton,ids,goal*1.0/HZ);
    character(s,f,lean,v(0,0.226,0),skeleton,model);
    character(s,f,full,v(0,0.565,0),skeleton,model);
    var stage = Mesh {};
    cyclorama(stage,6,3,-1.2,0.61,3);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.033,0.056,0.082),roughness:0.68 });
    let focus = v(0.245-tilt*0.084,0.405+tilt*0.095,0);
    let eye = focus+v(0.31,0.41,1.25);
    s.camera = Camera { eye:eye,aim:focus,fov:33,focus:distance(eye,focus) };
    area_light(s,focus+v(-0.4,0.63,0.5),focus,v(0,1,0),0.55,0.6,v(7.7,7.2,6.2));
    area_light(s,focus+v(0.3,0.42,-0.25),focus,v(0,1,0),0.35,0.5,v(4.6,6.2,7.1));
}

fn main() {
    film(Film { title:"Upper arm maps",frames:121,fps:30,grade:Grade { denoise:0.94 },
        params:[Param { "map",1,0,1 },Param { "effort",1,0,1 },Param { "strap",1,0,1 }] },draw);
}
