// Two cloth panels hanging from a brass hoop. Their texture islands stay
// independent when the two pairs of boundary paths close.
import shot from "../../src";

var fabric = garment::State {};
var high = garment::Detail {};

fn textile(s: Scene&) -> Material {
    var pixels: float3[>..] = [];
    let saffron = v(0.94,0.44,0.057);
    let cream = v(0.92,0.815,0.54);
    for j in 384 {
        let v0: f32 = (j+0.5)/384.0;
        for i in 384 {
            let u: f32 = (i+0.5)/384.0;
            let x = fract(2*u);
            let edge = min(x,1-x);
            let cuff = min(v0,1-v0);
            var base = if u < 0.5 { v(0.022,0.185,0.192) } else { v(0.57,0.068,0.029) };
            let stripe = abs(fract(15*v0)-0.5);
            if stripe < 0.055 { base *= 1.45; }
            if edge < 0.085 || cuff < 0.053 { base = saffron; }
            if abs(edge-0.11) < 0.008 && fract(v0*60) < 0.57 { base = cream; }
            if abs(cuff-0.075) < 0.004 { base = cream; }
            pixels.push(base);
        }
    }
    let id,err = texture_linear(s,384,384,pixels[..]);
    if err.len > 0 { fail(err); }
    Material { albedo:float3_1,texture:id,roughness:0.73 }
}

fn draw(s: Scene&, f: Frame) {
    let spec = garment::Sleeve { end:v(0.215,0.19,0.065),roll:v(0,0,1),gap:f.param("gap") };
    if fabric.tick < 0 {
        var rest = Mesh {};
        var pattern = garment::Pattern {};
        assert(garment::sleeve(rest,pattern,spec));
        assert(garment::sew(fabric,rest,pattern,garment::Settings {},true,1.0,0.23).status == garment::Status.Ok);
        var render = Mesh {};
        assert(garment::surface(render,fabric));
        subdivide(render,1);
        for &p,i in render.positions {
            let uv = render.uvs[i];
            let cuff = ease(ramp(abs(0.5-uv.y),0.424,0.448),Ease.Smooth);
            let ripple = trig::sin(119.4*uv.y)*0.0005;
            let fade = ramp(min(fract(2*uv.x),1-fract(2*uv.x)),0.06,0.19);
            p += render.normals[i]*((0.002*cuff+ripple)*fade);
        }
        assert(garment::bind_detail(high,fabric,render).status == garment::Status.Ok);
    }
    assert(garment::solve(fabric,f.time).status == garment::Status.Ok);
    var mesh = Mesh {};
    if f.param("detail") > 0.5 { assert(garment::drape(mesh,fabric,high).status == garment::Status.Ok); }
    else { assert(garment::surface(mesh,fabric)); }
    instance(s,add_mesh(s,mesh),Transform {},textile(s));
    var hoop = Mesh {};
    ring(hoop,spec.upper-0.006,spec.upper+0.007,0.014,0.003,64);
    let tilt = rig::swing(v(0,1,0),spec.top-spec.end,spec.roll);
    let brass = Material { albedo:v(0.92,0.54,0.14),metallic:0.82,roughness:0.23 };
    instance(s,add_mesh(s,hoop),Transform { spec.top,tilt },brass);
    var stage = Mesh {};
    cyclorama(stage,6,3,-1.2,0.61,3);
    instance(s,add_mesh(s,stage),Transform {},Material { albedo:v(0.024,0.051,0.065),roughness:0.74 });
    let focus = v(0.034,0.406,0.019);
    let eye = focus+v(0.28,0.36,1.23);
    s.camera = Camera { eye:eye,aim:focus,fov:32,focus:distance(eye,focus) };
    area_light(s,focus+v(-0.45,0.6,0.5),focus,v(0,1,0),0.48,0.62,v(8.7,8.2,7.3));
    area_light(s,focus+v(0.4,0.42,-0.25),focus,v(0,1,0),0.38,0.5,v(5.6,7.2,8.2));
}

fn main() {
    film(Film { title:"Tapered panels",frames:73,fps:30,grade:Grade { denoise:0.94 },
        params:[Param { "gap",0.033,0,0.055 },Param { "detail",1,0,1 }] },draw);
}
