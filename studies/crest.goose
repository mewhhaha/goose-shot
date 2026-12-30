// Northbound. A shield with two disconnected front charts, a thin
// reverse face and an independently repaintable swallowtail goose.
namespace crest;
import shot from "../src";

fn height(x: f32, y: f32) -> f32 { 0.235*(1-x*x-y*y) }

fn shell(dst: Mesh&, divisions: i64 = 20) {
    // Map a square to a disc, reusing positions but splitting the center
    // column. The right-hand island reverses U. The underside has its own
    // two charts and faces away from the decal even within its depth.
    let stride = divisions+1;
    for face in 2 {
        for half in 2 {
            let start = dst.positions.len;
            for row in 0..(2*divisions+1) {
                let t: f32 = row/(2.0*divisions);
                let b = 2*t-1;
                for column in 0..stride {
                    let s: f32 = column/(1.0*divisions);
                    let a = s+half-1;
                    let x = a*sqrt(1-b*b*0.5);
                    let y = b*sqrt(1-a*a*0.5);
                    let z = height(x,y)-0.055*face;
                    let n = unit(v(0.47*x,0.47*y,1));
                    let u = (if half == 0 { 0.012+0.226*s } else { 0.488-0.226*s })+0.5*face;
                    mesh_vertex(dst,v(x,y,z),if face == 0 { n } else { -n },float2 { u,0.036+0.928*t });
                }
                if row == 0 { continue; }
                let end = start+row*stride;
                if face == 0 { mesh_strip(dst,end-stride,end,divisions); }
                else { mesh_strip(dst,end,end-stride,divisions); }
            }
        }
    }
}

fn inside(x: f32, y: f32, polygon: const float2[:]) -> bool {
    var odd = false;
    var a = polygon[polygon.len-1];
    for b in polygon {
        if (a.y > y) != (b.y > y) && x < (b.x-a.x)*(y-a.y)/(b.y-a.y)+a.x { odd = !odd; }
        a = b;
    }
    odd
}

fn xy(x: f32, y: f32) -> float2 { float2 { x,y } }

fn artwork(x: f32, y: f32) -> float3 {
    let gold = v(1.0,0.49,0.082);
    let cream = v(1.0,0.905,0.695);
    let dark = v(0.004,0.025,0.048);
    let coral = v(0.91,0.092,0.029);
    let r = sqrt(x*x+y*y);
    if abs(r-0.934) < 0.009 || abs(r-0.899) < 0.004 { return gold; }
    if r > 0.86 { return float3_0; }
    // Sun with an unpainted keyline. A gap separates it from the beak.
    let sun = length(xy(x-0.205,y-0.275));
    var color = if sun < 0.409 { coral } else if abs(sun-0.446) < 0.009 { gold } else { float3_0 };
    if y < -0.5 {
        let w = abs(x);
        if w < 0.4 && abs(y+0.666-w*0.34) < 0.014 { return gold; }
        if w < 0.245 && abs(y+0.729-w*0.34) < 0.008 { return gold; }
    }
    for p in [xy(-0.49,0.49),xy(-0.675,0.29),xy(0.65,-0.244),xy(0,0.777)] {
        if abs(x-p.x)+abs(y-p.y)*0.63 < 0.036 { return cream; }
    }
    // A single silhouette carries the head, arcing neck, wings and tail.
    if inside(x,y,[xy(-0.765,-0.208),xy(-0.407,-0.233),xy(-0.614,-0.112),xy(-0.34,-0.147),
        xy(-0.69,0.051),xy(-0.359,-0.010),xy(-0.591,0.219),xy(-0.287,0.071),
        xy(-0.373,0.459),xy(-0.123,0.264),xy(-0.060,0.177),xy(0.014,0.051),
        xy(0.047,-0.113),xy(0.12,-0.087),xy(0.167,-0.002),xy(0.198,0.181),
        xy(0.237,0.294),xy(0.29,0.357),xy(0.365,0.39),xy(0.443,0.391),
        xy(0.512,0.357),xy(0.54,0.316),xy(0.531,0.232),xy(0.445,0.214),
        xy(0.403,0.172),xy(0.39,0.108),xy(0.416,-0.08),xy(0.406,-0.188),
        xy(0.359,-0.298),xy(0.244,-0.408),xy(0.114,-0.461),xy(-0.062,-0.476),
        xy(-0.213,-0.443),xy(-0.427,-0.358),xy(-0.583,-0.336)] ) {
        color = cream;
        if inside(x,y,[xy(-0.279,0.317),xy(-0.105,0.151),xy(0.005,-0.101),xy(-0.181,0.115)]) ||
           inside(x,y,[xy(-0.46,0.122),xy(-0.18,0.028),xy(-0.003,-0.161),xy(-0.234,-0.03)]) ||
           inside(x,y,[xy(-0.48,-0.023),xy(-0.176,-0.106),xy(0.015,-0.216),xy(-0.25,-0.114)]) ||
           inside(x,y,[xy(-0.437,-0.202),xy(-0.095,-0.213),xy(0.147,-0.166),xy(0.021,-0.271),xy(-0.206,-0.282)]) ||
           inside(x,y,[xy(0.254,0.143),xy(0.278,-0.065),xy(0.227,-0.186),xy(0.293,-0.117),xy(0.315,0.023)]) {
            return dark;
        }
        if length(xy(x-0.426,y-0.322)) < 0.024 { return dark; }
    }
    if inside(x,y,[xy(0.523,0.318),xy(0.76,0.237),xy(0.659,0.212),xy(0.513,0.23)]) { return gold; }
    color
}

fn emblem(s: Scene&, side: i64) -> decal::Projector {
    var colors: float3[>..] = [];
    var mask: float3[>..] = [];
    for j in side {
        for i in side {
            let x: f32 = (2*i+1.0)/side-1;
            let y: f32 = 1-(2*j+1.0)/side;
            let c = artwork(x,y);
            colors.push(if c == float3_0 { v(1,0.49,0.082) } else { c });
            mask.push(if c == float3_0 { float3_0 } else { float3_1 });
        }
    }
    let image,e = texture_linear(s,side,side,colors);
    let alpha,a = texture_linear(s,side,side,mask);
    assert(e == "" && a == "");
    decal::Projector { receiver:0,id:11,center:v(0,0,0.235),size:xy(1.64,1.64),behind:0.23,
        mask:alpha,paint:decal::Paint { color_map:image,color_mix:1,roughness:0.39,roughness_mix:1,metallic:0.23,metallic_mix:1 } }
}

fn fingerprint(s: Scene&) -> decal::Projector {
    var pixels: float3[>..] = [];
    let side = 160;
    for j in side {
        for i in side {
            let x: f32 = (2*i+1.0)/side-1;
            let y: f32 = 1-(2*j+1.0)/side;
            let v0 = y+0.18*x*x;
            let r = sqrt(x*x+0.91*v0*v0);
            let d = sqrt(sq(x-0.19*y)+sq(min(0.0,v0+0.15)+0.04));
            let growth = trig::sin(51*(0.6*r+0.4*d+0.044*trig::sin(3*x+4*y)));
            let fade = clamp((1-r)*6,0.0,1.0);
            pixels.push(rgb(fade*(0.11+0.89*clamp(0.55+1.26*growth,0.0,1.0))));
        }
    }
    let mask,e = texture_linear(s,side,side,pixels);
    assert(e == "");
    let x: f32 = 0.702;
    let y: f32 = -0.462;
    decal::Projector { receiver:0,id:23,order:1,center:v(x,y,height(x,y)),outward:unit(v(0.47*x,0.47*y,1)),
        up:unit(v(0.55,0.83,0)),size:xy(0.188,0.32),behind:0.09,ahead:0.018,mask:mask,
        paint:decal::Paint { roughness:0.075,roughness_mix:1 } }
}

fn shield(s: Scene&, t: Transform, side: i64 = 384) {
    var mesh = Mesh {};
    shell(mesh);
    let enamel = Material { albedo:v(0.014,0.109,0.135),roughness:0.54,metallic:0.62 };
    instance(s,add_mesh(s,mesh),t,enamel);
    let badge = emblem(s,side);
    let print0 = fingerprint(s);
    assert(decal::place(s,badge) == "");
    assert(decal::place(s,print0) == "");
}

fn trim(s: Scene&, t: Transform) {
    let brass = add_material(s,Material { albedo:v(0.92,0.504,0.132),roughness:0.27,metallic:0.88 });
    let edge = add_material(s,Material { albedo:v(0.216,0.089,0.029),roughness:0.41,metallic:0.74 });
    let axis = normalize(mul(t.rotation,spin(v(1,0,0),1.57079633)));
    var lip = Mesh {};
    lathe_profile(lip,[xy(0.954,-0.049),xy(0.973,-0.073),xy(1.008,-0.069),xy(1.026,-0.043),
        xy(1.026,0.004),xy(1.01,0.032),xy(0.963,0.037),xy(0.954,0.012)],144,48,true);
    instance(s,add_mesh(s,lip),Transform { t.translation,axis },edge);
    for p in [v(1.011,0.018,0.023),v(0.955,0.012,0.034),v(0.789,0.006,0.091)] {
        var ring = Mesh {};
        torus(ring,p.x,p.y,144,10);
        instance(s,add_mesh(s,ring),Transform { t.translation+rotate(t.rotation,v(0,0,p.z)),axis },brass);
    }
    var rivet = Mesh {};
    sphere(rivet,0.016,0);
    let shape = add_mesh(s,rivet);
    for i in 32 {
        let a: f32 = TAU*i/32;
        let pos = v(0.983*trig::cos(a),0.983*trig::sin(a),0.036);
        instance(s,shape,Transform { t.translation+rotate(t.rotation,pos),t.rotation,v(1,1,0.62) },brass);
    }
}
