// Bend, hold, contract and turn. The rig drives both muscle paths.
import shot from "../../src";

// Short flared insertions connect the attachment landmarks to the
// visible bone shafts. The animation path ends at the authored marks.
fn feet(scene: Scene&, skeleton: const rig::Skeleton&, model: const bone::Model&,
        binding: const muscle::Binding&, pose: const muscle::Sample&, mat: Material) {
    var collars = Mesh {};
    let radius = binding.profile.tendon;
    for index in [0,binding.marks.len-1] {
        let p = pose.controls[index];
        let joint = model.landmarks[binding.marks[index]].bone;
        let c = bone::capsule(skeleton,model.bones[joint]);
        let q = bone::closest(c,p);
        let neck = [SweepPoint { p,radius },SweepPoint { lerp(p,q,0.12),radius*1.04 },
                    SweepPoint { q,radius*1.9 }];
        sweep(collars,neck,16,true);
    }
    instance(scene,add_mesh(scene,collars),Transform {},mat);
}

fn draw(s: Scene&, f: Frame) {
    var skeleton = rig::Skeleton {};
    var model = bone::Model {};
    let ids,err = arm::build(skeleton,model,arm::Shape { origin:v(0,0.42,0) });
    if err.len > 0 { fail(err); }
    let flex = ease(ramp(f.time,0,1),Ease.Smooth)*(1-ease(ramp(f.time,3,4),Ease.Smooth));
    let turn = ease(ramp(f.time,1.8,2.6),Ease.Smooth)*(1-ease(ramp(f.time,2.7,3.8),Ease.Smooth));
    assert(arm::pose(skeleton,ids,1.57079633*flex,1.45*turn));
    let show = f.param("paths") > 0.5;
    let colors = [v(0.64,0.47,0.26),v(0.9,0.77,0.54),v(0.69,0.65,0.5),v(0.93,0.81,0.62)];
    for &b,i in model.bones {
        let surface = Material { albedo:colors[i],roughness:0.35,clearcoat:0.12 };
        assert(bone::draw(s,skeleton,b,surface));
    }
    let tendon = Material { albedo:v(0.76,0.85,0.78),roughness:0.28,clearcoat:0.19 };
    for back in [false,true] {
        var binding = muscle::Binding {};
        assert(muscle::upper(binding,skeleton,model,ids,back).status == muscle::Status.Ok);
        let effort = f.param("effort");
        let lift = [muscle::Command { 1.25,effort },muscle::Command { 2.64,0 }];
        let lower = [muscle::Command { 3,0.46*effort },muscle::Command { 3.78,0 }];
        var pose = muscle::Sample {};
        let keys = if back { lower[..] } else { lift[..] };
        let report = muscle::animate(pose,binding,skeleton,model,f.time,keys);
        if show || report.status != muscle::Status.Ok {
            assert(muscle::inspect(s,pose,0.0022));
        } else {
            let tint = if back { v(0.47,0.062,0.041) } else { v(0.76,0.09,0.054) };
            let stripes = pattern_texture(s,Pattern {
                kind:PatternKind.Checker,a:tint,b:tint*0.68,scale:v(32,0,1)
            });
            let muscle0 = Material { texture:stripes,albedo:float3_1,roughness:0.39,clearcoat:0.11 };
            assert(muscle::draw(s,pose,muscle0,tendon,32));
            feet(s,skeleton,model,binding,pose,tendon);
        }
    }
    var palm = Mesh {};
    rounded_box(palm,v(0.086,0.024,0.071),0.011,4);
    let at_hand = rig::place(skeleton,ids.palm,at(v(0.046,0,0)));
    instance(s,add_mesh(s,palm),at_hand,Material { albedo:v(0.19,0.41,0.41),roughness:0.27 });
    var thumb = Mesh {};
    rounded_box(thumb,v(0.042,0.021,0.022),0.01,4);
    let ridge = rig::place(skeleton,ids.palm,at(v(0.033,0.009,0.04)));
    instance(s,add_mesh(s,thumb),ridge,Material { albedo:v(0.92,0.48,0.07),roughness:0.28 });
    var stage = Mesh {};
    cyclorama(stage,6,3,-1.2,0.61,3);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.027,0.087,0.104),roughness:0.7 });
    let close = f.param("close");
    let focus = lerp(v(0.315-0.186*flex,0.43+0.138*flex,0),v(0.147,0.432,0),close);
    let eye = focus+v(0.14,0.35,1.02);
    s.camera = Camera { eye:eye,aim:focus,fov:(33-5*flex)*(1-0.56*close),focus:distance(eye,focus) };
    area_light(s,focus+v(-0.4,0.63,0.5),focus,v(0,1,0),0.55,0.6,v(7.7,7.2,6.2));
    area_light(s,focus+v(0.3,0.42,-0.25),focus,v(0,1,0),0.35,0.5,v(4.6,6.2,7.1));
}

fn main() {
    film(Film { title:"Flexion and effort",frames:121,fps:30,grade:Grade { denoise:0.94 },
                params:[Param { "paths",0,0,1 },Param { "effort",1,0,1 },Param { "close",0,0,1 }] },draw);
}
