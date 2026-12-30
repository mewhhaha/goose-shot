// An elbow bend followed by a palm turn about the radial-ulnar axis.
import shot from "../../src";

fn draw(s: Scene&, f: Frame) {
    var skeleton = rig::Skeleton {};
    var model = bone::Model {};
    let shape = arm::Shape { origin:v(0,0.42,0),upper:f.param("upper"),forearm:f.param("lower"),
                             left:f.param("left") > 0.5 };
    let ids,err = arm::build(skeleton,model,shape);
    if err.len > 0 { fail(err); }
    let flex = ease(ramp(f.time,0.0,0.9),Ease.Smooth)*(1-ease(ramp(f.time,2.1,3.0),Ease.Smooth));
    let turn = ease(ramp(f.time,0.9,1.8),Ease.Smooth)*(1-ease(ramp(f.time,2.1,2.8),Ease.Smooth));
    assert(arm::pose(skeleton,ids,1.57079633*flex,1.45*turn));
    let colors = [v(0.64,0.47,0.26),v(0.95,0.82,0.56),v(0.65,0.75,0.77),v(0.23,0.58,0.62)];
    for &b,i in model.bones {
        let surface = Material { albedo:colors[i],roughness:0.36,clearcoat:0.12 };
        assert(bone::draw(s,skeleton,b,surface));
    }
    // A palm plate and a thumb ridge make axial rotation visible.
    var palm = Mesh {};
    rounded_box(palm,v(0.086,0.024,0.071),0.011,4);
    let at_hand = rig::place(skeleton,ids.palm,at(v(0.046*ids.side,0,0)));
    instance(s,add_mesh(s,palm),at_hand,Material { albedo:v(0.29,0.59,0.61),roughness:0.27 });
    var thumb = Mesh {};
    rounded_box(thumb,v(0.042,0.021,0.022),0.01,4);
    let ridge = rig::place(skeleton,ids.palm,at(v(0.033*ids.side,0.009,0.04)));
    instance(s,add_mesh(s,thumb),ridge,Material { albedo:v(0.88,0.48,0.07),roughness:0.28 });
    if f.param("axes") > 0.5 { assert(bone::inspect(s,skeleton,model)); }
    var stage = Mesh {};
    cyclorama(stage,6,3,-1.2,0.61,3);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.027,0.087,0.104),roughness:0.7 });
    let center = lerp(0.5*(shape.upper+shape.forearm),0.45*shape.upper,flex);
    let focus = v(ids.side*center,0.44+flex*0.15,0);
    let eye = focus+v(0.24*ids.side,0.43,1.08);
    s.camera = Camera { eye:eye,aim:focus,fov:32,focus:distance(eye,focus) };
    area_light(s,focus+v(-0.4,0.63,0.5),focus,v(0,1,0),0.55,0.6,v(7.7,7.2,6.2));
    area_light(s,focus+v(0.3,0.42,-0.25),focus,v(0,1,0),0.35,0.5,v(4.6,6.2,7.1));
}

fn main() {
    film(Film { title:"Forearm axes",frames:91,fps:30,
                params:[Param { "left",0,0,1 },Param { "upper",0.31,0.24,0.37 },
                        Param { "lower",0.26,0.21,0.31 },Param { "axes",1,0,1 }] },draw);
}
