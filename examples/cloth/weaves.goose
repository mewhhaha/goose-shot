// One gesture and one cut. All three sleeves have the same stripe grid.
import shot from "../../src";
import swatch from "../../studies";

var light = garment::State {};
var jeans = garment::State {};
var rib = garment::State {};
var a = garment::Driver {};
var b = garment::Driver {};
var c = garment::Driver {};
var first = garment::Motion {};
var second = garment::Motion {};
var third = garment::Motion {};

fn print_grid(s: Scene&, color: float3) -> Material {
    let gold = v(0.94,0.59,0.095);
    let cotton = v(0.97,0.826,0.625);
    var pixels: float3[>..] = [];
    for j in 384 {
        let w: f32 = (j+0.5)/384.0;
        let edge = min(w,1-w);
        for i in 384 {
            let u = (fract((i+0.5)/192.0)-0.05)/0.90;
            let grid = abs(fract(18*w)-0.5);
            let line = abs(fract(10*u)-0.5);
            var base = color;
            if grid < 0.045 || line < 0.035 { base = lerp(color,cotton,0.32); }
            if abs(edge-0.16) < 0.014 { base = cotton; }
            if edge < 0.103 { base = if line < 0.08 { cotton } else { color*0.52 }; }
            if edge < 0.042 || u < 0.017 || u > 0.983 { base = gold; }
            pixels.push(base);
        }
    }
    let id,err = texture_linear(s,384,384,pixels[..]);
    if err.len > 0 { fail(err); }
    Material { albedo:float3_1,texture:id,roughness:0.76 }
}

fn display(s: Scene&, f: Frame, state: garment::State&, d: garment::Driver&, m: garment::Motion&,
           fabric: garment::Weave, offset: float3, color: float3) {
    if state.tick < 0 {
        var pattern = garment::Pattern {};
        swatch::dress(state,d,m,pattern,fabric);
    }
    let result = garment::seek(state,d,m,f.time);
    assert(result.status == garment::Status.Ok);
    var sleeve = Mesh {};
    assert(garment::surface(sleeve,state));
    instance(s,add_mesh(s,sleeve),at(offset),print_grid(s,color));
    var r = rig::Skeleton {};
    assert(garment::pose(r,m,f.time));
    let brass = Material { albedo:v(0.91,0.52,0.157),roughness:0.25,metallic:0.91 };
    let dark = Material { albedo:v(0.058,0.08,0.091),roughness:0.31,metallic:0.65 };
    var collar = Mesh {};
    ring(collar,0.033,0.072,0.024,0.004,64);
    let collar_id = add_mesh(s,collar);
    var plug = Mesh {};
    cylinder(plug,0.034,0.16,48,true);
    let plug_id = add_mesh(s,plug);
    for id in [0,2] {
        let sign: f32 = if id == 0 { 1.0 } else { -1.0 };
        var fixture = rig::place(r,id as i32,at(v(0,0.007*sign,0)));
        fixture.translation += offset;
        instance(s,collar_id,fixture,brass);
        var pin = rig::place(r,id as i32,at(v(0,-0.05*sign,0)));
        pin.translation += offset;
        instance(s,plug_id,pin,dark);
    }
}

fn draw(s: Scene&, f: Frame) {
    let pick = floor(f.param("fabric")+0.5) as i64;
    let x = if pick == 0 { v(0.655,0,0) } else { float3_0 };
    if pick == 0 || pick == 1 { display(s,f,light,a,first,garment::woven(),-x,v(0.042,0.313,0.285)); }
    if pick == 0 || pick == 2 { display(s,f,jeans,b,second,garment::denim(),float3_0,v(0.021,0.063,0.18)); }
    if pick == 0 || pick == 3 { display(s,f,rib,c,third,garment::knit(),x,v(0.686,0.105,0.036)); }
    var stage = Mesh {};
    cyclorama(stage,6,3,-1.7,0.64,3);
    instance(s,add_mesh(s,stage),at(v(0,-0.014,0)),Material { albedo:v(0.081,0.103,0.123),roughness:0.86 });
    let lift = ease(ramp(f.time,0.16,0.54),Ease.Smooth)*(1-ease(ramp(f.time,1.13,1.50),Ease.Smooth));
    let focus = v(0.018+0.112*lift,0.447+0.117*lift,-0.035);
    let extent: f32 = f.height*1.83/f.width;
    let zoom: f32 = if pick == 0 { max(0.82,extent) } else { max(0.73,extent*0.32) };
    let eye = focus+v(-0.15,0.32,2.1)*zoom;
    s.camera = Camera { eye:eye,aim:focus,fov:30,focus:distance(eye,focus) };
    area_light(s,v(-0.56,1.34,0.81),focus,v(0,1,0),1.85,0.78,v(7.5,7.3,6.6));
    area_light(s,v(0.57,1.24,-0.69),focus,v(0,1,0),1.65,0.54,v(6.7,7.5,8.2));
    area_light(s,v(0.33,0.45,1.12),focus,v(0,1,0),2.1,0.64,v(4.5,4.1,3.8));
    s.environment = v(0.098,0.117,0.13);
}

fn main() {
    film(Film { title:"Fabric swatches",frames:61,fps:30,grade:Grade { denoise:0.93 },
        params:[Param { "fabric",0,0,3 }] },draw);
}
