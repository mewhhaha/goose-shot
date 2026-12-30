// Articulated sleeve. A horizontal ridge crosses the front UV seam and
// lies on the creased ring shared by the upper and lower arm.
namespace elbow;
import shot from "../src";

let sides = 12;
let ring = 5;
let center = ring*sides;
let height: f32 = 0.036;

fn profile() -> cage::Section[11] {
    [cage::Section { v(0,-1.62,0),0.29 },cage::Section { v(0,-1.49,0),0.32 },
     cage::Section { v(0,-1.25,0),0.329 },cage::Section { v(0,-0.69,0),0.413 },
     cage::Section { v(0,-0.22,0),0.407 },cage::Section { v(0,0,0),0.446 },
     cage::Section { v(0,0.22,0),0.405 },cage::Section { v(0,0.69,0),0.396 },
     cage::Section { v(0,1.18,0),0.415 },cage::Section { v(0,1.48,0),0.41 },
     cage::Section { v(0,1.62,0),0.394 }]
}

fn build(m: cage::Model&, stack: multires::Stack&) {
    let sections = profile();
    assert(cage::tube(m,sections,sides) == "");
    for &p in m.points { p = v(-p.z,p.y,p.x); }
    m.has_uv1 = true;
    m.has_colors = true;
    for &c in m.corners {
        c.uv1 = float2 { 1-c.uv.x,c.uv.y };
        c.color = float4 { 0.72+0.28*c.uv.y,0.86,1,1 };
    }
    assert(cage::seal(m) == "");
    crease(m,stack);
}

fn crease(m: const cage::Model&, stack: multires::Stack&) {
    var creases: subdivision::Crease[>..] = [];
    for i in sides {
        let pair = cage::Pair { center+i,center+(i+1)%sides };
        creases.push(subdivision::Crease { pair,3.2 });
    }
    let cfg = subdivision::Settings { level: 3,boundary: subdivision::Boundary.Pinned };
    assert(multires::begin(stack,m,cfg,creases) == "");
}

fn ridge(stack: multires::Stack&, m: const cage::Model&) {
    var fine = cage::Model {};
    assert(multires::evaluate(fine,m,stack,3) == "");
    var path: float3[>..] = [];
    for i in 41 {
        let angle: f32 = (i-20)*0.064;
        let r = fine.points[center].z;
        path.push(v(r*trig::sin(angle),0,r*trig::cos(angle)));
    }
    let brush = multires::Brush { 0.101,height };
    assert(multires::stroke(stack,m,3,brush,path) == "");
}

fn support(stack: multires::Stack&, m: const cage::Model&) {
    var sleeve = cage::Model {};
    assert(multires::evaluate(sleeve,m,stack,2) == "");
    let center0 = sleeve.points[center-sides];
    let path = [center0-v(0.19,0.12,0),center0,center0+v(0.19,-0.12,0)];
    assert(multires::stroke(stack,m,2,multires::Brush { 0.25,0.031 },path) == "");
}

// Move the coarser rings after recording level three.
fn reshape(m: cage::Model&) {
    for &p in m.points {
        let w = 1-min(1.0,abs(p.y)/0.82);
        p.x *= 1+0.14*w;
        p.z *= 1+0.11*w;
    }
    assert(cage::seal(m) == "");
}

// Circular centerline through the joint. Cross sections remain normal
// to the centerline, then the whole arm turns partly toward the camera.
fn bend(m: cage::Model&) {
    let start: f32 = -0.61;
    let end: f32 = 0.61;
    let theta: f32 = 1.17;
    let radius = (end-start)/theta;
    let turn = spin(v(0,1,0),-0.44);
    for &p in m.points {
        let t = clamp(p.y,start,end);
        let a = (t-start)/radius;
        let c = trig::cos(a);
        let s = trig::sin(a);
        let axis = v(radius*(1-c),start+radius*s,0)+v(s,c,0)*(p.y-t);
        p = rotate(turn,axis+v(c,-s,0)*p.x+v(0,0,p.z));
    }
    assert(cage::seal(m) == "");
}

fn game(target: Mesh&, out: normal_bake::Result&, m: const cage::Model&, stack: const multires::Stack&) {
    let cfg = normal_bake::Settings { width: 256,height: 512,outward: 0.12,inward: 0.12,padding: 2,uv_set: 1 };
    let issue = multires::bake(target,out,m,stack,3,1,cfg);
    if issue != "" { print(issue); }
    assert(issue == "");
    print("Baked ",out.stats.hits," hits and ",out.stats.missed," misses");
}
