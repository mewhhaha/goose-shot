// Breakwater. One clock drives the imported Blender dolly, a flexing
// lifebuoy and an eight-point impact on the wave solver.
namespace breakwater;
import shot from "../src";

const RIG = "examples/game/breakwater.glb";
const HIT: f32 = 0.5;
const RADIUS: f32 = 0.314;
const TUBE: f32 = 0.113;
const BURST: i64 = 18;
const FRAMES: i64 = 49;
const FPS: i64 = 24;
const SEED: u64 = 711;

fn dolly(s: Scene&, seconds: f32, path: const u8[:] = RIG) {
    let err = load_scene_at(s,path,0,seconds);
    if err != "" { fail(err); }
    let camera = find_node(s,"Dolly");
    if camera < 0 { fail("missing Blender Dolly camera"); }
    let issue = cutscene::activate(s,camera,true);
    if issue != "" { fail(issue); }
    s.environment = v(0.102,0.158,0.232);
}

struct Pose {
    center: float3, rotation: floatq,
    width: f32, height: f32, fold: f32, oval: f32,
}

fn pose(time: f32) -> Pose {
    let t = min(HIT,time);
    let age = max(time-HIT,0.0);
    let air = 1-t/HIT;
    let drag = trig::exp2(-4.3*age);
    let spring = trig::sin(20*age)*trig::exp2(-8*age);
    let sway = trig::sin(13*age)*trig::exp2(-3.2*age);
    let x = -0.75*(HIT-t)+0.252*(1-drag);
    let y = 0.047+0.07*drag-0.108*spring+0.31*(HIT-t)+4.905*(HIT*HIT-t*t);
    let tilt = spin(v(1,0,0),0.83*air+0.21*sway);
    let roll = spin(v(0,0,1),-0.32*air-0.125*sway);
    let turn = spin(v(0,1,0),0.31+1.6*t+0.52*(1-drag));
    return Pose { v(x,y,0),mul(roll,mul(tilt,turn)),
                  1+0.43*spring,1-0.68*spring,0.078*sway,0.16*sway };
}

enum Part { Tube, Band, Line }

// The cross section flattens on contact and a travelling bend runs
// around the ring. The four ties and handline follow the same frame.
fn point(p: Pose, part: Part, a: f32, b: f32, edge: f32) -> float3 {
    let arch = 0.5-0.5*trig::cos(4*a);
    let rope = part == Part.Line;
    let tube = if rope { 0.013 } else if part == Part.Band { TUBE+edge } else { TUBE };
    let lift = if rope { (TUBE+0.009)*p.width+0.07*arch } else { 0.0 };
    let r = RADIUS+lift+tube*p.width*trig::cos(b);
    let y = tube*p.height*trig::sin(b)+p.fold*trig::sin(2*a+0.42)-(if rope { 0.042*arch } else { 0.0 });
    let local = v((1+p.oval)*r*trig::cos(a),y,(1-p.oval)*r*trig::sin(a));
    p.center+rotate(p.rotation,local)
}

fn strip(m: Mesh&, p: Pose, part: Part, start: f32, length0: f32, steps: i64, sides: i64) {
    let d: f32 = 0.0007;
    for i in steps+1 {
        let u = (i as f32)/steps;
        let a = if i == steps && part != Part.Band { start } else { start+u*length0 };
        let row = m.positions.len;
        let edge: f32 = if i == 0 || i == steps { -0.003 } else { 0.0045 };
        for j in sides+1 {
            let w = (j as f32)/sides;
            let b: f32 = if j == sides { 0 } else { TAU*w };
            let around = point(p,part,a+d,b,edge)-point(p,part,a-d,b,edge);
            let across = point(p,part,a,b+d,edge)-point(p,part,a,b-d,edge);
            mesh_vertex(m,point(p,part,a,b,edge),unit(cross(across,around)),float2 { u,w });
        }
        if i > 0 { mesh_strip(m,row-sides-1,row,sides); }
    }
}

fn buoy(tube: Mesh&, canvas: Mesh&, seconds: f32) {
    let p = pose(seconds);
    strip(tube,p,Part.Tube,0,TAU,80,20);
    for i in 4 {
        let a: f32 = i*TAU/4;
        strip(canvas,p,Part.Band,a-0.245,0.49,10,20);
    }
    strip(canvas,p,Part.Line,0,TAU,96,8);
}

fn pool() -> water::Pool {
    var p = water::Pool { width:3.78,depth:3.78,columns:85,rows:85,mean_depth:0.14,damping:1.75,hz:120 };
    for i in 8 {
        let a: f32 = i*TAU/8;
        let xz = float2 { trig::cos(a)*RADIUS,trig::sin(a)*RADIUS };
        p.drops.push(water::Drop { HIT,xz,0.18,-1.34 });
    }
    p
}

fn waves(sheet: Mesh&, ocean: water::State&, mist: water::Whitewater&, seconds: f32, seed: u64 = SEED, enabled: bool = true) {
    let p = pool();
    let c = water::Splash { enabled:enabled,seed:seed,burst:BURST,budget:8*BURST,
                            launch:1.76,radius:0.013,lifetime:0.91,decay:1.55 };
    let report = water::splash_surface(sheet,mist,ocean,p,c,seconds);
    assert(report.status == water::SplashStatus.Ok && report.clipped == 0);
    // Two shallow wind ripples dress the mesh. Extend the outermost
    // strips beyond the gate without increasing the simulation grid.
    for &q,i in sheet.positions {
        let a = 19*q.x+25*q.z-5*seconds;
        let b = 31*q.z-23*q.x+8*seconds;
        let n = sheet.normals[i];
        q.y += 0.0031*trig::sin(a)+0.0019*trig::sin(b);
        let da = 0.0031*trig::cos(a);
        let db = 0.0019*trig::cos(b);
        sheet.normals[i] = unit(n-v(19*da-23*db,0,25*da+31*db)*n.y);
        let fade = ramp(max(abs(q.x),abs(q.z)),1.54,1.84);
        q.y *= 1-fade;
        sheet.normals[i] = unit(lerp(sheet.normals[i],v(0,1,0),fade));
        if i%p.columns == 0 || i%p.columns == p.columns-1 { q.x *= 20; }
        if i/p.columns == 0 || i/p.columns == p.rows-1 { q.z *= 20; }
    }
}

fn paint(s: Scene&, name: const u8[:], m: Material) -> i32 {
    let id = add_material(s,m);
    assert(name_material(s,id,name) == "");
    id
}

fn attach(s: Scene&, m: const Mesh&, label: const u8[:], look: i32) -> i64 {
    let id = s.instances.len;
    instance(s,add_mesh(s,m),Transform {},look);
    add_node(s,-1,Transform {},label,id);
    id
}

fn surfaces(s: Scene&, tube: const Mesh&, canvas: const Mesh&, sheet: const Mesh&, foam: bool = true) {
    let lacquer = paint(s,"Tangerine",Material { albedo:v(0.96,0.061,0.009),roughness:0.305,clearcoat:0.39 });
    let ivory = paint(s,"Canvas",Material { albedo:v(0.95,0.84,0.61),roughness:0.52 });
    let blue = paint(s,"Harbor",Material { albedo:v(0.007,0.114,0.159),roughness:0.24,
                                       metallic:0.24,clearcoat:0.17,ior:1.333 });
    attach(s,tube,"Lifebuoy",lacquer);
    attach(s,canvas,"Lifebuoy",ivory);
    let sea = attach(s,sheet,"Sea",blue);
    if foam {
        let layer = paint(s,"Foam",Material { albedo:v(0.66,0.89,0.95),roughness:0.72 });
        assert(wear::bind(s,sea,layer,wear::Mask { vertex:true,channel:ScalarChannel.Alpha }) == "");
    }
}

fn droplet(d: water::Droplet) -> Transform {
    let turn = rig::swing(v(0,1,0),unit(d.velocity),v(1,0,0));
    Transform { d.position,turn,v(0.89,1.18+0.23*length(d.velocity),0.89)*d.radius }
}

// All droplets contribute to one Cryptomatte group. For a transform
// clip keep one slot per stable solver ID and park inactive slots below
// the pool. Ordinary renders only need the current airborne droplets.
fn spray(s: Scene&, mist: const water::Whitewater&, fixed: bool = false) {
    let live .= mist.droplets;
    if live.len == 0 && !fixed { return; }
    let glint = paint(s,"Mist",Material { albedo:v(0.26,0.73,0.93),clearcoat:0.63,
        roughness:0.155,coat_roughness:0.124,metallic:0.12,ior:1.33,emission:v(0.044,0.165,0.22) });
    var bead = Mesh {};
    sphere(bead,1,1);
    let mesh = add_mesh(s,bead);
    let root = add_node(s,-1,Transform {},"Spray");
    let base = s.instances.len;
    if fixed {
        let p = pool();
        for hit in p.drops {
            let parked = Transform { translation:v(hit.center.x,-0.36,hit.center.y),scale:rgb(0.007) };
            for i in BURST {
                instance(s,mesh,parked,glint);
                add_node(s,root,parked,"",s.instances.len-1);
            }
        }
    }
    for d in live {
        let placement = droplet(d);
        if fixed {
            let slot = d.source*BURST+d.id%4096;
            s.instances[base+slot].transform = placement;
            s.nodes[root+1+slot].local = placement;
        } else {
            instance(s,mesh,placement,glint);
            add_node(s,root,placement,"",s.instances.len-1);
        }
    }
}

fn draw(s: Scene&, ocean: water::State&, mist: water::Whitewater&, seconds: f32, seed: u64 = SEED, enabled: bool = true) {
    dolly(s,seconds);
    var tube = Mesh {};
    var canvas = Mesh {};
    var sheet = Mesh {};
    buoy(tube,canvas,seconds);
    waves(sheet,ocean,mist,seconds,seed,enabled);
    surfaces(s,tube,canvas,sheet,enabled);
    if enabled { spray(s,mist); }
}
