// One complete arm in model space. The film, benchmark and independent
// player probes use the same fixed-tick study. Units are metres and seconds.
namespace gesture;
import shot from "../src";
import os;

const HZ: i64 = 60;
const STOP: i64 = 96;
const LAST: i64 = 120;

var skeleton = rig::Skeleton {};
var model = bone::Model {};
var ids = arm::Rig {};
var front = muscle::Binding {};
var back = muscle::Binding {};
var flexor = muscle::Sample {};
var extensor = muscle::Sample {};
var support = Mesh {};
var layer0 = fat::State {};
var padded = Mesh {};
var binding = skin::Binding {};
var crease: skin::Change[>..] = [];
var twist: skin::Change[>..] = [];
var visible = Mesh {};
var cloth = garment::State {};
var driver = garment::Driver {};
var jacket = Mesh {};

var layout = arm::Layout {};
var low = false;
var tick: i64 = -1;
var skin_report = skin::Report {};
var cloth_report = garment::Report {};
var elapsed: f64[6] = [0;6];

struct Pose { shoulder: f32, bend: f32, turn: f32, effort: f32 }

fn movement(frame: f32) -> Pose {
    let up = ease(ramp(frame,3,18),Ease.Smooth);
    let roll = ease(ramp(frame,18,27),Ease.Smooth);
    let t = ramp(frame,36,48);
    // Accelerate out of the hold. A deliberately sharp stop lets us
    // separate a rig discontinuity from secondary tissue and cloth motion.
    let drop = t*t*(1.9-0.9*t);
    let bend = up*(1-drop);
    Pose { 0.108*up-0.56*drop,1.49*bend,1.28*roll*(1-drop),0.74*bend }
}

fn rig_at(pose: Pose) {
    skeleton.joints[ids.shoulder].delta.rotation = spin(v(0,0,1),pose.shoulder);
    assert(arm::pose(skeleton,ids,pose.bend,pose.turn));
}

fn clear(mesh: Mesh&) {
    mesh.positions.clear();
    mesh.normals.clear();
    mesh.uvs.clear();
    mesh.uvs1.clear();
    mesh.colors.clear();
    mesh.faces.clear();
}

fn contract(pose: Pose) {
    let a = muscle::sample(flexor,front,skeleton,model,pose.effort);
    let b = muscle::sample(extensor,back,skeleton,model,0.12*(1-pose.effort));
    assert(a.status == muscle::Status.Ok && b.status == muscle::Status.Ok);
    clear(support);
    assert(arm::limb(support,skeleton,model,ids,flexor,extensor,layout));
}

fn wrap(initial: bool) {
    let r = if initial { arm::padding(layer0,support,layout,0.008,fat::Settings { hz:HZ }) }
            else { fat::step(layer0,support) };
    if r.status != fat::Status.Ok { print("padding failed at tick ",tick+1," vertex ",r.vertex," face ",r.face); }
    assert(r.status == fat::Status.Ok && fat::surface(padded,layer0));
}

fn shape(initial: bool) {
    if initial {
        let levels: i64 = if low { 0 } else { 1 };
        let report = arm::cover(binding,padded,levels,0.0035,0.88,0.002,skin::Settings { clearance:0.0007 });
        assert(report.status == skin::Status.Ok);
        assert(arm::crease(crease,binding,layout));
        assert(arm::crease(twist,binding,layout,true));
    }
    let hinges = [skin::Driver { ids.elbow,v(0,0,1),0,1.49 },skin::Driver { ids.radial,ids.turn_axis,0.1,1.28 }];
    let targets = [skin::Target { "bend",hinges[..1],crease[..] },skin::Target { "turn",hinges[..],twist[..] }];
    skin_report = skin::deform(visible,binding,padded,skeleton,targets);
    if skin_report.status != skin::Status.Ok {
        print("skin failed at tick ",tick+1," vertex ",skin_report.vertex," face ",skin_report.face);
    }
    assert(skin_report.status == skin::Status.Ok);
}

fn tack(tree: const Tree&, faces: const Facet[:], vertex: i32, weight: f32) {
    let p = cloth.particles[cloth.indices[vertex]].rest;
    let near = weights::nearest(visible,tree,faces,1,rig::pin_vector(p));
    assert(near.face >= 0);
    let w = near.bary;
    let pin = rig::SurfacePin { near.face,v(w.x as f32,w.y as f32,w.z as f32) };
    assert(garment::pin(driver,cloth,vertex,visible,pin,weight));
}

fn cut() {
    var rest = Mesh {};
    var pattern = garment::Pattern {};
    let origin = ids.shape.origin;
    let rows: i64 = if low { 14 } else { 20 };
    let columns: i64 = if low { 8 } else { 11 };
    let spec = garment::Sleeve { top:origin+v(0.035,0,0),end:origin+v(0.544,0,0),
        roll:v(0,1,0),upper:0.092,cuff:0.055,gap:0,rows:rows,columns:columns };
    assert(garment::sleeve(rest,pattern,spec));
    for &p,i in rest.positions {
        let row = (i/(columns+1))%(rows+1);
        let radial = normalize((p-origin)*v(0,1,1));
        let turn = ease(ramp(p.x,0.115,0.205),Ease.Smooth)*(1-ease(ramp(p.x,0.401,0.49),Ease.Smooth));
        let fold: f32 = if row%2 == 0 { 0.023 } else { -0.002 };
        p += radial*(fold*turn*(0.5-0.5*radial.y));
    }
    recompute_normals(rest);
    let params = garment::Settings { hz:HZ,iterations:22,
        fabric:garment::Fabric { density:0.195,stretch:0.94,bend:0.063,damping:8.2 } };
    assert(garment::sew(cloth,rest,pattern,params,false,1,0).status == garment::Status.Ok);
    driver.attachments.clear();
    driver.colliders.clear();
    driver.clearance = 0.005;
    driver.strain_threshold = 0.04;
    // Both moving rings follow triangles on the final corrected skin.
    var tree = Tree {};
    layer::build(tree,visible.positions[..],visible.faces[..]);
    var faces: Facet[>..] = [];
    for f,i in visible.faces { faces.push(Facet { f,0,i as i32,float3_0 }); }
    for id in pattern.top { tack(tree,faces[..],id,0.57); }
    for id in pattern.hem { tack(tree,faces[..],id,1); }
    driver.colliders.push(garment::Collider { ids.humerus,v(0.062,0.006,0),v(0.176,0.006,0),0.07,0.28 });
    driver.colliders.push(garment::Collider { ids.humerus,v(0.19,0,0),v(0.30,0,0),0.044,0.24 });
    driver.colliders.push(garment::Collider { ids.elbow,v(-0.005,0,0),v(0.1,0,0),0.043,0.28 });
    driver.colliders.push(garment::Collider { ids.elbow,v(0.1,0,0),v(0.165,0,0),0.04,0.25 });
    driver.colliders.push(garment::Collider { ids.palm,v(-0.065,0,0),float3_0,0.031,0.18 });
}

fn dress(initial: bool) {
    if initial { cut(); }
    cloth_report = garment::drive(cloth,driver,skeleton,visible,initial);
    assert(cloth_report.status == garment::Status.Ok && garment::surface(jacket,cloth));
}

fn build(reduced: bool) {
    let start = clock_ns();
    low = reduced;
    layout = if low { arm::Layout { 9,6,8,14 } } else { arm::Layout {} };
    let rig0,err = arm::build(skeleton,model,arm::Shape { origin:v(0,0.425,0) });
    assert(err.len == 0);
    ids = rig0;
    assert(muscle::upper(front,skeleton,model,ids).status == muscle::Status.Ok);
    assert(muscle::upper(back,skeleton,model,ids,true).status == muscle::Status.Ok);
    let pose = movement(0);
    rig_at(pose);
    contract(pose);
    wrap(true);
    shape(true);
    dress(true);
    tick = 0;
    elapsed = [0;6];
    elapsed[5] = (clock_ns()-start)*1e-6;
}

fn advance() {
    let start = clock_ns();
    let pose = movement((tick+1)*30.0/HZ);
    rig_at(pose);
    let a = clock_ns();
    contract(pose);
    let b = clock_ns();
    wrap(false);
    let c = clock_ns();
    shape(false);
    let d = clock_ns();
    dress(false);
    let end = clock_ns();
    elapsed[0] += (a-start)*1e-6;
    elapsed[1] += (b-a)*1e-6;
    elapsed[2] += (c-b)*1e-6;
    elapsed[3] += (d-c)*1e-6;
    elapsed[4] += (end-d)*1e-6;
    tick++;
}

fn seek(goal: i64, reduced: bool = false) -> bool {
    if goal < 0 || goal > LAST { return false; }
    if tick < 0 || tick > goal || low != reduced { build(reduced); }
    while tick < goal { advance(); }
    true
}
