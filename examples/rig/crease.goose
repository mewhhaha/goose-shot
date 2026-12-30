// Posed skin study. Blue marks follow UVs on the detailed surface.
import shot from "../../src";

fn paint(s: Scene&) -> Material {
    var pixels: float3[>..] = [];
    let blue = v(0.012,0.12,0.21);
    let gold = v(0.94,0.47,0.071);
    for j in 512 {
        let t: f32 = (j+0.5)/512.0;
        for i in 512 {
            let u: f32 = (i+0.5)/512.0;
            var color = v(0.73,0.205,0.085);
            let d = abs(t-arm::elbow_v(arm::Layout {}));
            if abs(d-0.085) < 0.0039 || abs(d-0.105) < 0.0025 { color = gold; }
            if abs(u-0.25) < 0.003 && t > 0.12 && t < 0.84 { color = gold; }
            for center in [float2 { 0.25,0.735 },float2 { 0.29,0.153 }] {
                let x = (u-center.x)*0.4;
                let y = t-center.y;
                let r = x*x+y*y;
                color = lerp(color,gold,ramp(r,0.00073,0.00063));
                color = lerp(color,blue,ramp(r,0.00053,0.00043));
                color = lerp(color,v(0.92,0.81,0.45),ramp(r,0.000057,0.000024));
            }
            pixels.push(color);
        }
    }
    let id,err = texture_linear(s,512,512,pixels[..]);
    if err.len > 0 { fail(err); }
    Material { albedo:float3_1,texture:id,roughness:0.43,clearcoat:0.1 }
}

fn support(mesh: Mesh&, s: rig::Skeleton&, model: const bone::Model&, ids: arm::Rig,
           layout: arm::Layout, lift: f32, turn: f32) {
    var biceps = muscle::Binding {};
    var triceps = muscle::Binding {};
    assert(muscle::upper(biceps,s,model,ids).status == muscle::Status.Ok);
    assert(muscle::upper(triceps,s,model,ids,true).status == muscle::Status.Ok);
    assert(arm::pose(s,ids,lift*1.57079633,turn*1.4));
    var front = muscle::Sample {};
    var back = muscle::Sample {};
    assert(muscle::sample(front,biceps,s,model,0.72*lift).status == muscle::Status.Ok);
    assert(muscle::sample(back,triceps,s,model).status == muscle::Status.Ok);
    assert(arm::limb(mesh,s,model,ids,front,back,layout));
}

fn draw(scene: Scene&, f: Frame) {
    var skeleton = rig::Skeleton {};
    var model = bone::Model {};
    let ids,err = arm::build(skeleton,model,arm::Shape { origin:v(0,0.24,0) });
    if err.len > 0 { fail(err); }
    let layout = arm::Layout {};
    var rest = Mesh {};
    support(rest,skeleton,model,ids,layout,0,0);
    var layer = fat::State {};
    assert(arm::padding(layer,rest,layout).status == fat::Status.Ok);
    var tissue = Mesh {};
    assert(fat::surface(tissue,layer));
    var binding = skin::Binding {};
    assert(arm::cover(binding,tissue,1,0.0035,f.param("slide")).status == skin::Status.Ok);
    let lift = ease(ramp(f.time,0,1.1),Ease.Smooth)*(1-ease(ramp(f.time,2.7,3.8),Ease.Smooth));
    let turn = ease(ramp(f.time,1.4,2.3),Ease.Smooth)*(1-ease(ramp(f.time,2.65,3.55),Ease.Smooth));
    var current = Mesh {};
    support(current,skeleton,model,ids,layout,lift,turn);
    assert(fat::reset(layer,current).status == fat::Status.Ok);
    assert(fat::surface(tissue,layer));
    var crease: skin::Change[>..] = [];
    var twist: skin::Change[>..] = [];
    assert(arm::crease(crease,binding,layout));
    assert(arm::crease(twist,binding,layout,true));
    let drivers = [skin::Driver { ids.elbow,v(0,0,1) },skin::Driver { ids.radial,ids.turn_axis,0.1,1.4 }];
    let targets = [skin::Target { "bend",drivers[..1],crease[..],f.param("crease") },
                   skin::Target { "turn",drivers[..],twist[..],f.param("crease") }];
    var visible = Mesh {};
    assert(skin::deform(visible,binding,tissue,skeleton,targets).status == skin::Status.Ok);
    instance(scene,add_mesh(scene,visible),Transform {},paint(scene));
    let ink = Material { albedo:v(0.016,0.086,0.126),roughness:0.28 };
    let brass = Material { albedo:v(0.97,0.49,0.06),metallic:0.56,roughness:0.27 };
    var socket = Mesh {};
    uv_sphere(socket,0.045,32,16);
    instance(scene,add_mesh(scene,socket),rig::place(skeleton,ids.humerus),ink);
    var palm = Mesh {};
    rounded_box(palm,v(0.096,0.042,0.075),0.018,6);
    let plate = rig::place(skeleton,ids.palm,at(v(0.036,0,0)));
    instance(scene,add_mesh(scene,palm),plate,ink);
    var thumb = Mesh {};
    rounded_box(thumb,v(0.045,0.022,0.024),0.01,5);
    let ridge = rig::place(skeleton,ids.palm,at(v(0.026,0.014,0.04)));
    instance(scene,add_mesh(scene,thumb),ridge,brass);
    var stage = Mesh {};
    cyclorama(stage,6,3,-1.2,0.61,3);
    instance(scene,add_mesh(scene,stage),Transform {},Material { albedo:v(0.022,0.044,0.065),roughness:0.7 });
    let zoom = f.param("close");
    let arc = 0.046*trig::sin(3.14159265*lift);
    let middle = v(0.308-0.158*lift+arc,0.255+0.112*lift+arc,0);
    let focus = lerp(middle,v(0.293,0.262,0),zoom);
    let eye = focus+v(0.12-0.61*zoom,0.215+0.19*zoom,1.06);
    let field = (32-5.8*lift)*(1-0.68*zoom);
    scene.camera = Camera { eye:eye,aim:focus,fov:field,focus:distance(eye,focus) };
    area_light(scene,focus+v(-0.4,0.63,0.5),focus,v(0,1,0),0.55,0.6,v(7.7,7.2,6.2));
    area_light(scene,focus+v(0.3,0.42,-0.25),focus,v(0,1,0),0.35,0.5,v(4.6,6.2,7.1));
}

fn main() {
    film(Film { title:"Elbow crease and palm turn",frames:121,fps:30,grade:Grade { denoise:0.94 },
        params:[Param { "slide",0.93,0,1 },Param { "crease",1,0,1 },Param { "close",0,0,1 }] },draw);
}
