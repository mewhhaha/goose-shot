// A three-second walk in metres, retargeted to a red panda courier.
// Joint IDs also name the first nodes in the exported scene hierarchy.
namespace postmark;
import shot from "../src";

const HZ: i64 = 60;
const LAST: i64 = 180;
const STEP: f32 = 0.27;
const ANKLE: f32 = 0.07;
const CHEST: i32 = 1;
const HEAD: i32 = 2;
const JAW: i32 = 3;
const TAIL: i32 = 4;
const GRIP: i32 = 13;
const PAW: i32 = 16;

fn names() -> const u8[:][17] {
    ["Pelvis","Chest","Head","Jaw","Tail",
     "HipL","KneeL","FootL","HipR","KneeR","FootR",
     "ShoulderL","ElbowL","Grip","ShoulderR","ElbowR","Paw"]
}

struct Build { thigh: f32, shin: f32, width: f32 }
fn proportions(tall: f32) -> Build {
    Build { 0.18+0.146*tall,0.225+0.021*tall,0.099+0.025*tall }
}

fn skeleton(s: rig::Skeleton&, b: Build) {
    s.joints.clear();
    let pelvis = rig::joint(s,-1,v(0,ANKLE+0.87*(b.thigh+b.shin),-3*STEP));
    let chest = rig::joint(s,pelvis,float3_0);
    let head = rig::joint(s,chest,v(0,0.502,0.012));
    rig::joint(s,head,v(0,-0.109,0.175));
    rig::joint(s,pelvis,v(0,0.036,-0.11));
    for i in 2 {
        let hip = rig::joint(s,pelvis,v((2*i-1)*b.width,0,0));
        let knee = rig::joint(s,hip,v(0,-b.thigh,0));
        rig::joint(s,knee,v(0,-b.shin,0));
    }
    for i in 2 {
        let shoulder = rig::joint(s,chest,v((2*i-1)*0.185,0.239,0));
        let elbow = rig::joint(s,shoulder,v(0,-0.195,0));
        rig::joint(s,elbow,v(0,-0.204,0));
    }
}

fn x(a: f32) -> floatq { spin(v(1,0,0),a) }
fn y(a: f32) -> floatq { spin(v(0,1,0),a) }
fn z(a: f32) -> floatq { spin(v(0,0,1),a) }
fn turn(t: f32, q: floatq) -> Key<rig::Pose> { Key<rig::Pose> { t,rig::Pose { rotation:q } } }
fn shift(t: f32, p: float3, curve: Ease = Ease.Smooth) -> Key<rig::Pose> {
    Key<rig::Pose> { t,rig::Pose { translation:p },curve }
}

fn stride(c: action::Clip&) {
    assert(action::add(c,0,[shift(0,float3_0),shift(0.25,v(-0.02,0.022,0)),
        shift(0.5,float3_0),shift(0.75,v(0.02,0.022,0)),shift(1,float3_0)]) == "");
    assert(action::add(c,CHEST,[turn(0,y(-0.12)),turn(0.5,y(0.12)),turn(1,y(-0.12))]) == "");
    assert(action::add(c,TAIL,[turn(0,z(0.105)),turn(0.25,y(-0.15)),
        turn(0.5,z(-0.105)),turn(0.75,y(0.15)),turn(1,z(0.105))]) == "");
    for i in 2 {
        let arm = (11+3*i) as i32;
        let side: f32 = 2*i-1;
        let forward = mul(z(0.23*side),x(-0.36*side));
        let back = mul(z(0.23*side),x(0.36*side));
        assert(action::add(c,arm,[turn(0,forward),turn(0.5,back),turn(1,forward)]) == "");
        assert(action::add(c,arm+1,[turn(0,x(-0.14)),turn(0.5,x(-0.23)),turn(1,x(-0.14))]) == "");
    }
}

// Both arms belong to the same greeting. Masking out the left chain
// lets the courier carry mail or swing that arm naturally when empty.
fn greeting(c: action::Clip&) {
    for i in 2 {
        let arm = (11+3*i) as i32;
        let side: f32 = 2*i-1;
        let a = mul(x(0.18),z(1.69*side));
        let b = mul(x(0.24),z(1.81*side));
        assert(action::add(c,arm,[turn(0,a),turn(0.29,b),turn(0.58,a),
                                  turn(0.87,b),turn(1.16,a),turn(1.45,b)]) == "");
        let low = z(0.81*side);
        let high = z(1.17*side);
        assert(action::add(c,arm+1,[turn(0,low),turn(0.29,high),turn(0.58,low),
                                   turn(0.87,high),turn(1.16,low),turn(1.45,high)]) == "");
        let out0 = z(-0.23*side);
        let in0 = z(0.18*side);
        assert(action::add(c,arm+2,[turn(0,out0),turn(0.29,in0),turn(0.58,out0),
                                   turn(0.87,in0),turn(1.16,out0),turn(1.45,in0)]) == "");
    }
}

fn blend(s: rig::Skeleton&, t: f32, wave: f32) {
    var base = action::Clip {};
    stride(base);
    var motion = action::Pose {};
    assert(action::sample(motion,s,base,fract(t)) == "");
    var travel = action::Clip {};
    assert(action::add(travel,0,[shift(0,float3_0,Ease.Linear),shift(3,v(0,0,6*STEP))]) == "");
    assert(action::add(travel,HEAD,[turn(0,x(0)),turn(0.44,x(0.08)),turn(0.68,x(-0.12)),
        turn(1.05,x(-0.045)),turn(1.32,x(0.029)),turn(1.73,x(-0.085)),
        turn(2.12,x(0.06)),turn(2.44,x(-0.085)),turn(3,x(0))]) == "");
    assert(action::additive(motion,travel,t,0) == "");
    var hello = action::Clip {};
    greeting(hello);
    var mask: f32[17] = [0;17];
    for i in 14..17 { mask[i] = 1; }
    let gain = ease(ramp(t,0.29,0.68),Ease.Smooth)*(1-ease(ramp(t,2.1,2.54),Ease.Smooth));
    assert(action::overlay(motion,hello,t-0.68,wave*gain,mask) == "");
    motion.deltas[HEAD].rotation = mul(y(-0.155),motion.deltas[HEAD].rotation);
    assert(action::apply(s,motion) == "");
}

struct Foot {
    id: i32, start: f32, phase: f32, anchor: float3,
    swing: float3, pole: float3, lift: f32,
}

fn step(b: Build, t: f32, side: i64) -> Foot {
    let n = 2*floor(t-side*0.5)+side;
    let u = 2*t-n;
    let start = n*0.5;
    let stance = v((2*side-1)*b.width,ANKLE,(n-2.5)*STEP);
    let travel = clamp(u-1,0.0,1.0);
    let pulse = trig::sin(travel*3.14159265);
    let lift = pulse*pulse;
    let swing = stance+v((2*side-1)*0.018*lift,0.106*lift,2*STEP*ease(travel,Ease.Smooth));
    Foot { (7+3*side) as i32,start,u,stance,swing,stance+v(0,0.21,1.25),lift }
}

fn speak(line: viseme::Performance&) {
    var cues = viseme::Track {};
    let loaded = viseme::load(cues,"examples/rig/postmark.cues");
    if loaded.message != "" { fail(loaded.message); }
    let rules = [viseme::Rule { "M","press" },viseme::Rule { "A","open",1,0.23 },
                 viseme::Rule { "E","wide",1,0.095 },viseme::Rule { "O","round",1,0.17 },
                 viseme::Rule { "SIL" }];
    let bound = viseme::bind(line,cues,rules,["press","open","wide","round"]);
    if bound.message != "" { fail(bound.message); }
}

struct Take {
    shapes: f32[4] = [0;4],
    blink: f32 = 0,
    raw: float3[2] = [float3_0;2],
    residual: f32 = 0,
}

fn perform(actor: rig::Skeleton&, line: const viseme::Performance&, time: f32,
           tall: f32 = 0, wave: f32 = 1, mail: bool = true, talk: bool = true) -> Take {
    let t = clamp(time,0.0,3.0);
    let reference = Build { 0.23,0.23,0.106 };
    var source = rig::Skeleton {};
    skeleton(source,reference);
    blend(source,t,wave);
    for side in 2 {
        let foot = step(reference,t,side);
        assert(rig::reach(source,foot.id,foot.swing,foot.pole));
        rig::orient(source,foot.id,x(0.12*foot.lift));
    }

    let b = proportions(tall);
    skeleton(actor,b);
    let labels = names();
    var map = retarget::Mapping {};
    assert(retarget::build(map,source,labels,actor,labels).message == "");
    assert(retarget::apply(actor,source,map) == "");
    var take = Take {};
    for side in 2 {
        let foot = step(b,t,side);
        let raw = actor.joints[foot.id].world.translation;
        take.raw[side] = raw;
        if foot.phase < 1 {
            let contact = retarget::Contact { foot.id,foot.start,foot.start+0.5,foot.anchor,foot.pole };
            let result = retarget::plant(actor,contact,t);
            assert(result.status == retarget::Status.Planted);
            take.residual = max(take.residual,result.residual);
        } else {
            // Keep the new limb's freer swing near its apex. Return
            // smoothly to the authored world path at both stance edges.
            var goal = lerp(foot.swing,raw,0.6*foot.lift);
            goal.y = max(goal.y,foot.swing.y);
            assert(rig::reach(actor,foot.id,goal,foot.pole));
            rig::orient(actor,foot.id,x(0.12*foot.lift));
        }
    }

    if mail {
        let chest = actor.joints[CHEST].world;
        let goal = chest.translation+rotate(chest.rotation,v(-0.217,0.105,0.242));
        let pole = chest.translation+rotate(chest.rotation,v(-0.5,-0.12,0));
        assert(rig::reach(actor,GRIP,goal,pole));
        rig::orient(actor,GRIP,mul(chest.rotation,z(0.095)));
    }
    if talk {
        let timing = viseme::Timing { lead:0.012,transition:0.048,release:0.055 };
        assert(viseme::drive(actor,JAW,v(1,0,0),take.shapes,line,t,timing) == "");
    }
    let blink = min(abs(t-0.875),abs(t-2.035));
    take.blink = 1-ease(ramp(blink,0.009,0.072),Ease.Smooth);
    take
}
