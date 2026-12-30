// Lay a plaid scarf over its other half. The bottom half is held flat.
import shot from "../../src";
import fold from "../../studies";

var cloth = garment::State {};
var contacts = garment::Contacts {};

fn stripe(u: f32) -> float3 {
    let a = abs(fract(u)-0.5);
    if a < 0.022 { return v(0.94,0.68,0.26); }
    if a < 0.157 { return v(0.049,0.041,0.085); }
    if a < 0.184 || abs(a-0.31) < 0.011 { return v(0.99,0.841,0.58); }
    if a < 0.265 { return v(0.24,0.035,0.031); }
    v(0.63,0.085,0.042)
}

fn plaid(s: Scene&) -> Material {
    var pixels: float3[>..] = [];
    for j in 768 {
        let v0: f32 = (j+0.5)/768.0;
        let along = stripe(9.0*v0+0.5);
        for i in 256 {
            let u: f32 = (i+0.5)/256.0;
            let across = stripe(3*u+0.5);
            let bias: f32 = if (i+j)%3 == 0 { 0.38 } else { 0.56 };
            var base = lerp(along,across,bias);
            if min(u,1-u) < 0.022 { base = v(0.98,0.57,0.18); }
            if min(v0,1-v0) < 0.014 { base = v(0.062,0.04,0.037); }
            pixels.push(base);
        }
    }
    let id,err = texture_linear(s,256,768,pixels[..]);
    if err.len > 0 { fail(err); }
    Material { albedo:float3_1,texture:id,roughness:0.93 }
}

fn trim(s: Scene&, mesh: const Mesh&, width: i64) {
    var yarn = Mesh {};
    let stride = width+1;
    for edge in [0,width] {
        var path: float3[>..] = [];
        for i in mesh.positions.len/stride { path.push(mesh.positions[i*stride+edge]); }
        sweep(yarn,path[..],0.00155,6,true);
    }
    for end in 2 {
        let base: i64 = if end == 0 { 0 } else { mesh.positions.len-stride };
        let row: i64 = if end == 0 { stride } else { -stride };
        for j in 44 {
            let u: f32 = (j+0.5)*width/44.0;
            let i = base+floor(u) as i64;
            let a = lerp(mesh.positions[i],mesh.positions[i+1],fract(u));
            let b = lerp(mesh.positions[i+row],mesh.positions[i+row+1],fract(u));
            let axis = normalize(a-b);
            let len: f32 = 0.021+0.002*trig::cos((j as f32)*32.5);
            var path: float3[..6] = [];
            for k in 6 {
                let t: f32 = k/5.0;
                var p = a+axis*(len*t)+v(0,-0.006*t*t,0.0018*trig::sin((j as f32)*3.1+t*5.2)*t);
                p.y = max(p.y,-0.002);
                path.push(p);
            }
            sweep(yarn,path[..],0.00123,6,true);
        }
    }
    instance(s,add_mesh(s,yarn),Transform {},Material { albedo:v(0.91,0.67,0.376),roughness:0.87 });
}

fn draw(s: Scene&, f: Frame) {
    let width: i64 = 10;
    if cloth.tick < 0 { fold::cut(cloth,contacts,32,width); }
    assert(fold::pose(cloth,contacts,width,f.time));
    var scarf = Mesh {};
    assert(garment::surface(scarf,cloth));
    instance(s,add_mesh(s,scarf),Transform {},plaid(s));
    trim(s,scarf,width);

    var table = Mesh {};
    cyclorama(table,4,2,-0.79,0.33,2);
    instance(s,add_mesh(s,table),at(v(0,-0.004,0)),Material { albedo:v(0.028,0.076,0.079),roughness:0.85 });
    let t = ease(ramp(f.time,0.14,0.94),Ease.Smooth);
    let focus = v(-0.175*t,0.147*trig::sin(PI*t)+0.01,0);
    let eye = focus+v(0.33,0.65,1.05)*(1-0.35*t+0.07*trig::sin(PI*t));
    s.camera = Camera { eye:eye,aim:focus,fov:25,focus:distance(eye,focus) };
    area_light(s,v(-0.44,0.72,0.46),focus,v(0,1,0),0.52,0.45,v(8.9,8.4,7.36));
    area_light(s,v(0.32,0.49,-0.38),focus,v(0,1,0),0.32,0.39,v(5.2,5.83,6.32));
    s.environment = v(0.069,0.081,0.092);
}

fn main() {
    film(Film { title:"Scarf fold",frames:40,fps:30,grade:Grade { denoise:0.94 } },draw);
}
