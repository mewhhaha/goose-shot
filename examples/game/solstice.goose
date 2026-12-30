// An etched pane in front of a printed alpine sunset. Both interfaces
// use the same planar coordinates so the frosted regions line up.
import shot from "../../src";

fn mountain(x: f32, seed: u32) -> f32 {
    let a = texture::cloud(v(2.4*x,0.2,0),seed)-0.5;
    let b = texture::cloud(v(x*12,0.25,2.1),seed)-0.5;
    0.36*a+0.12*b
}

fn print_tile(s: Scene&) -> i32 {
    var art: float3[>..] = [];
    let w = 1024;
    let h = 512;
    var hills: float3[>..] = [];
    for i in w {
        let x: f32 = 4.2*((i+0.5)/w-0.5);
        let back = 0.41-0.49*min(abs(x-1.21),abs(x+0.83))+mountain(x,38);
        let mid = 0.23-0.38*min(abs(x-0.77),abs(x+1.23))+mountain(x,72);
        let shore = 0.17-0.46*min(abs(x-1.49),abs(x+1.13))+mountain(x,134);
        hills.push(v(back,mid,shore));
    }
    for j in h {
        let y: f32 = 2.1*(0.5-(j+0.5)/h);
        let wave = texture::noise(v(0,j*0.25,0),3);
        for i in w {
            let x: f32 = 4.2*((i+0.5)/w-0.5);
            let d = x*x+sq(y-0.255);
            let k = hills[i];
            var ink = lerp(v(1.0,0.268,0.069),v(0.083,0.042,0.224),clamp(y+0.04,0.0,1.0));
            if d < sq(0.268) { ink = v(1,0.78,0.33); }
            if y < k.x { ink = v(0.365,0.085,0.146); }
            if y < k.y { ink = v(0.118,0.046,0.135); }
            if y < k.z { ink = v(0.015,0.028,0.079); }
            if y < -0.162 {
                let t = -y-0.162;
                let stroke = texture::noise(v(9*x+wave,250*t,2),58);
                ink = lerp(v(0.218,0.082,0.145),v(0.011,0.039,0.086),min(1.0,2.1*t))*(0.6+0.64*stroke);
                let shine = abs(x+0.26*(wave-0.5)) < 0.09+0.22*(stroke-0.5);
                if shine && wave > t*0.78 { ink = v(0.95,0.393,0.112)*(0.97-0.35*t); }
            }
            if y < 0.25*abs(x)-0.8+0.26*k.z { ink = v(0.008,0.012,0.035); }
            art.push(ink);
        }
    }
    let id,err = texture_linear(s,w,h,art);
    assert(err == "");
    id
}

fn etch(s: Scene&) -> i32 {
    var pixels: float3[>..] = [];
    let w = 640;
    let h = 448;
    for j in h {
        for i in w {
            let x: f32 = abs(((i+0.5)/w-0.5) as f32)*2;
            let y: f32 = abs(((j+0.5)/h-0.5) as f32)*1.4;
            let r = sqrt(x*x+y*y);
            let edge = min(1-x,0.7-y);
            let ray = abs(fract(18*trig::atan2(y,x)/PI+0.5)-0.5);
            let line = (r > 0.548 && r < 0.566) || (r > 0.597 && ray < 0.058 && edge > 0.089)
                     || abs(edge-0.065) < 0.008;
            let clear = r < 0.512 || line;
            pixels.push(v(1,if clear { 0 } else { 1 },0));
        }
    }
    let id,err = texture_linear(s,w,h,pixels);
    assert(err == "");
    id
}

fn draw(s: Scene&, f: Frame) {
    var screen = Mesh {};
    rectangle(screen,float3_0,v(4.2,0,0),v(0,2.1,0));
    let mural = print_tile(s);
    instance(s,add_mesh(s,screen),at(v(0,0,-0.83)),Material {
        albedo:float3_0,emission:rgb(1.59),ior:1,emission_texture:mural });
    var pane = Mesh {};
    box(pane,v(2,1.4,0.058));
    for p,i in pane.positions { pane.uvs[i] = float2 { p.x/2+0.5,0.5-p.y/1.4 }; }
    let mask = etch(s);
    instance(s,add_mesh(s,pane),Transform {},Material {
        albedo:v(0.96,0.99,1),roughness:f.param("frost"),ior:1.48,transmission:1,
        metallic_roughness_texture:mask,rough_transmission:f.param("ideal") < 0.5 });
    let gold = add_material(s,Material { albedo:v(0.97,0.57,0.215),roughness:0.23,metallic:0.93 });
    var bar = Mesh {};
    rounded_box(bar,v(2.064,0.038,0.082),0.012,3);
    let frame = add_mesh(s,bar);
    var bolt = Mesh {};
    sphere(bolt,0.023,1);
    let screw = add_mesh(s,bolt);
    for side in [-1,1] {
        instance(s,frame,at(v(0,0.708*side,0)),gold);
        instance(s,frame,Transform { translation:v(1.011*side,0,0),
            rotation:spin(v(0,0,1),PI/2),scale:v(0.686,1,1) },gold);
        for other in [-1,1] {
            instance(s,screw,at(v(1.011*side,0.707*other,0.042)),gold);
        }
    }
    s.environment = v(0.042,0.075,0.154);
    s.camera = Camera { eye:v(0,0,4),aim:float3_0,ortho_height:1.76 };
    area_light(s,v(-1.6,2.3,1.9),float3_0,v(0,1,0),0.5,1.6,v(31,28,21));
    area_light(s,v(2.6,-0.6,2.2),float3_0,v(0,1,0),0.7,1.1,v(27,30,39));
}

fn main() {
    film(Film { title:"Solstice",frames:1,fps:24,render:Render { width:512,height:288,spp:16,bounces:4 },
        params:[Param { "frost",0.51,0,1 },Param { "ideal",0,0,1 }] },draw);
}
