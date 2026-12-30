// The courier's choreography. Lengths in metres, angles in radians.
namespace postmark;
// Package roots supply rig, body, action, retarget, viseme and options.
// The web solver needs only those modules. The film imports all of shot.

const HZ: i64 = 60;
const LAST: i64 = 180;
const STEP: f32 = 0.27;
const ANKLE: f32 = 0.07;
const SPREAD: f32 = 0.96;
const CHEST: i32 = 1;
const HEAD: i32 = 2;
const JAW: i32 = 3;
const TAIL: i32 = 4;
const GRIP: i32 = 13;
const PAW: i32 = 16;

struct Build { thigh: f32, shin: f32, width: f32 }
fn proportions(tall: f32) -> Build {
    Build { 0.18+0.146*tall,0.225+0.021*tall,0.099+0.025*tall }
}

fn skeleton(s: rig::Skeleton&, b: Build) {
    let ids,err = body::build(s,body::Shape {
        // Leave room for the highest part of the stride and a soft
        // bend in the supporting knee, even on the longer legs.
        pelvis:v(0,ANKLE+0.975*(b.thigh+b.shin)-0.027,-3*STEP),
        thigh:b.thigh,shin:b.shin,width:b.width,arm_spread:SPREAD
    });
    assert(err.len == 0 && ids.paw == PAW);
}

fn x(a: f32) -> floatq { spin(v(1,0,0),a) }
fn y(a: f32) -> floatq { spin(v(0,1,0),a) }
fn z(a: f32) -> floatq { spin(v(0,0,1),a) }
fn turn(t: f32, q: floatq) -> Key<rig::Pose> { Key<rig::Pose> { t,rig::Pose { rotation:q } } }
fn key(t: f32, a: f32) -> Key<f32> { Key<f32> { t,a } }
fn smooth(t: f32, start: f32, end: f32) -> f32 { ease(ramp(t,start,end),Ease.Smooth) }

// Shoulder and elbow motors have independent targets. The wrist follows
// the reversal of the forearm with a delay instead of matching its beat.
struct Effort {
    strength: f32 = 1,
    brace: f32 = 0.4,
    load: f32 = 0,
    impact: f32 = 0,
    hit_time: f32 = 1.28,
}
struct Stroke {
    shoulder: f32, elbow: f32, wrist: f32, activation: f32,
    shoulder_torque: f32, elbow_torque: f32,
    gain: f32 = 0,
}

fn salute(t: f32, e: Effort) -> Stroke {
    let tension = 0.65+0.9*e.brace;
    let damping = 0.65+0.27*e.brace;
    let shoulder = body::Motor {
        inertia:0.019,strength:3.2*e.strength,stiffness:18*tension,damping:damping,
        load:0.045+e.load,lever:0.34,min_angle:0.17,max_angle:1.95
    };
    let elbow = body::Motor {
        inertia:0.0045,strength:1.25*e.strength,stiffness:6.5*tension,damping:damping*0.33,
        load:0.025+e.load,lever:0.18,offset:1.55,min_angle:0.08,max_angle:1.59
    };
    // A downward blow at the paw. Levers represent effective moment
    // arms projected onto each hinge, with a shorter arm at the elbow.
    let lift = body::sample(shoulder,t,
        [key(0,0.31),key(0.24,0.26),key(0.63,1.825),key(0.89,1.76),
         key(1.13,1.74),key(1.44,1.605),key(1.71,1.718),key(2.05,1.57),
         key(2.27,0.86),key(2.49,0.29),key(2.63,0.33)],
        [body::Impact {e.hit_time,-0.26*e.impact}]);
    let bend = body::sample(elbow,t,
        [key(0,0.14),key(0.26,0.53),key(0.48,1.06),key(0.72,1.14),
         key(0.988,0.95),key(1.25,1.21),key(1.525,0.86),key(1.82,1.285),
         key(2.035,1.12),key(2.215,1.26),key(2.51,0.24)],
        [body::Impact {e.hit_time,-0.15*e.impact}]);
    assert(lift.message == "" && bend.message == "");
    let wrist = track(t,[key(0,0),key(0.44,-0.23),key(0.67,-0.32),key(0.87,0.36),
        key(1.115,-0.32),key(1.37,0.295),key(1.67,-0.285),key(1.95,0.26),
        key(2.11,-0.065),key(2.365,0.27),key(2.59,0)]);
    Stroke { lift.angle,bend.angle,wrist,max(lift.activation,bend.activation),
             lift.torque,bend.torque }
}

// Project the same blow onto a torso hinge at the pelvis. The head
// counter-rolls to steady the gaze. Feet and the grip are solved later.
fn recoil(t: f32, e: Effort) -> f32 {
    if e.impact == 0 || t <= e.hit_time { return 0; }
    let core = body::Motor {
        inertia:0.082,strength:6.4*e.strength,stiffness:33*(0.66+0.85*e.brace),
        damping:1.55+e.brace,min_angle:-0.145,max_angle:0.145
    };
    let roll = body::sample(core,t,[key(0,0)],[body::Impact {e.hit_time,-0.35*e.impact}]);
    assert(roll.message == "");
    roll.angle
}

fn greeting(c: action::Clip&, stroke: Stroke) {
    for i in 2 {
        let arm = (11+3*i) as i32;
        let side: f32 = 2*i-1;
        let lift = mul(y(-side*0.18),mul(x(0.105),z(side*stroke.shoulder)));
        assert(action::add(c,arm,[turn(0,mul(z(-side*SPREAD),lift))]) == "");
        assert(action::add(c,arm+1,[turn(0,z(side*stroke.elbow))]) == "");
        let paw = mul(z(side*stroke.wrist),y(-side*0.19));
        assert(action::add(c,arm+2,[turn(0,paw)]) == "");
    }
}

// One second per gait cycle. The pelvis moves over the planted foot,
// drops as weight arrives, and turns opposite the upper body.
fn blend(s: rig::Skeleton&, t: f32, wave: f32, effort: Effort = Effort {}) -> Stroke {
    let phase = 6.283185307*fract(t);
    let load = trig::sin(phase);
    let lead = trig::cos(phase);
    let dip = trig::sin(2*phase);
    let rise = 0.5-0.5*trig::cos(2*phase);
    let base = rig::Pose {
        v(-0.044*load,0.022*rise-0.003*dip,2*STEP*t),
        mul(y(0.118*lead),z(-0.06*load))
    };
    var stride = action::Clip {};
    assert(action::add(stride,0,[Key<rig::Pose> { 0,base }]) == "");
    assert(action::add(stride,CHEST,[turn(0,mul(y(-0.235*lead),mul(z(0.094*load),x(0.032-0.014*dip))))]) == "");
    let tail = mul(y(-0.29*trig::cos(phase-0.49)),z(-0.125*trig::sin(phase-0.36)));
    assert(action::add(stride,TAIL,[turn(0,tail)]) == "");
    for i in 2 {
        let arm = (11+3*i) as i32;
        let side: f32 = 2*i-1;
        let down = mul(z(0.28*side),x(-0.32*side*trig::cos(phase-0.19)+0.085));
        let bend = -0.26-0.145*side*trig::cos(phase-0.43);
        assert(action::add(stride,arm,[turn(0,mul(z(-side*SPREAD),down))]) == "");
        assert(action::add(stride,arm+1,[turn(0,x(bend))]) == "");
        assert(action::add(stride,arm+2,[turn(0,x(0.07*side*trig::sin(phase-0.56)))]) == "");
    }
    var motion = action::Pose {};
    assert(action::sample(motion,s,stride,t) == "");
    // A glance before lifting the paw. Counter the walking rotation so
    // the courier can keep eye contact as the envelope swings.
    let eyes = track(t,[key(0,-0.04),key(0.17,-0.055),key(0.46,-0.28),key(1.03,-0.21),
        key(1.77,-0.245),key(2.21,-0.17),key(2.71,-0.04)]);
    let nod = track(t,[key(0,0),key(0.27,0.07),key(0.625,-0.099),key(0.91,-0.015),
        key(1.33,-0.051),key(1.74,0.016),key(1.93,-0.065),key(2.24,0.075),key(2.61,0)]);
    let tilt = track(t,[key(0,0),key(0.34,0.045),key(0.8,-0.097),key(1.47,-0.022),
        key(1.92,-0.067),key(2.47,0)]);
    motion.deltas[HEAD].rotation = mul(y(eyes+0.082*lead),mul(z(tilt-0.025*load),x(nod-0.022+0.016*dip)));
    var stroke = salute(t,effort);
    var hello = action::Clip {};
    greeting(hello,stroke);
    var mask: f32[17] = [0;17];
    for i in 14..17 { mask[i] = 1; }
    let gain = wave*smooth(t,0.105,0.445)*(1-smooth(t,2.21,2.62));
    assert(action::overlay(motion,hello,t,gain,mask) == "");
    let roll = gain*recoil(t,effort);
    motion.deltas[CHEST].rotation = mul(z(roll),motion.deltas[CHEST].rotation);
    motion.deltas[HEAD].rotation = mul(z(-0.45*roll),motion.deltas[HEAD].rotation);
    assert(action::apply(s,motion) == "");
    stroke.gain = gain;
    stroke
}

struct Foot {
    id: i32, anchor: float3, goal: float3, pole: float3, pitch: f32, lift: f32,
}

fn step(b: Build, t: f32, side: i64) -> Foot {
    let n = 2*floor(t-side*0.5)+side;
    let u = 2*t-n;
    let sign: f32 = 2*side-1;
    let stance = v(sign*b.width,ANKLE,(n-2.5)*STEP);
    // Both feet carry weight at each transfer. Clear the deck on the
    // trailing toe, then bring the heel forward to meet the next board.
    let travel = ramp(u,1.05,1.95);
    let pulse = trig::sin(travel*3.14159265);
    let lift = pulse*pulse;
    let push = 0.5-0.5*trig::cos(3.14159265*travel);
    let pitch = lift*(0.45-0.715*smooth(travel,0.14,0.72));
    let swing = stance+v(sign*0.015*lift,0.078*lift*(1.24-0.48*travel),2*STEP*push);
    let pole = stance+v(0.04*sign,0.17,1.28);
    Foot { (7+3*side) as i32,stance,swing,pole,pitch,lift }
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
    activation: f32 = 0,
    deflection: f32 = 0,
    stroke: Stroke = Stroke { 0,0,0,0,0,0 },
}

// A lifted paw can hit the cheek even with both motors inside their
// stops. Cover the wrist, palm and fingertips with overlapping spheres,
// and rotate the whole arm away from the head on the shoulder hinge.
fn protect_face(s: rig::Skeleton&) -> f32 {
    let head = s.joints[HEAD].world;
    let wrist = s.joints[PAW].world;
    let direction = rotate(wrist.rotation,v(0,-1,0));
    let probes = [
        body::Ball { wrist.translation,0.062 },
        body::Ball { wrist.translation+direction*0.046,0.077 },
        body::Ball { wrist.translation+direction*0.1,0.066 }
    ];
    let axis = rotate(s.joints[PAW-2].world.rotation,v(0,0,-1));
    let obstacle = body::Ball { head.translation,0.33 };
    let turn = body::avoid(s,PAW-2,axis,0.85,probes,obstacle);
    assert(turn.message == "" && !turn.limited);
    turn.angle
}

const STRIDE_BONES: i32 = 17;
const HELPERS: i32 = 4;
const TAIL_BONES: i32 = STRIDE_BONES+2*HELPERS;

fn helper_names() -> const u8[:][11] {
    ["KneeFoldL","ElbowFoldL","YokeL","FlexorL","KneeFoldR","ElbowFoldR","YokeR","FlexorR",
     "TailBase","TailArc","TailTip"]
}

fn brush_path() -> float3[6] {
    [float3_0,v(-0.057,-0.05,-0.113),v(-0.218,-0.079,-0.203),
     v(-0.365,-0.013,-0.212),v(-0.451,0.111,-0.181),v(-0.463,0.258,-0.127)]
}

// Followers sit on the bend centres. Rotating a whole cross section
// through half the joint angle avoids the usual collapsed LBS elbow.
fn follower(s: rig::Skeleton&, id: i32) {
    let joint = s.joints[id];
    let follower = rig::joint(s,joint.parent,joint.bind.translation);
    s.joints[follower].delta.rotation = nlerp(floatq_identity,joint.delta.rotation,0.5);
}

fn tailoring(s: rig::Skeleton&, t: f32, take: Take, mail: bool) {
    for i in 2 {
        let arm = (11+3*i) as i32;
        follower(s,(6+3*i) as i32);
        follower(s,arm+1);
        let shoulder = s.joints[arm];
        let anchor = rig::joint(s,CHEST,shoulder.bind.translation,shoulder.bind.rotation);
        s.joints[anchor].delta.rotation = nlerp(floatq_identity,shoulder.delta.rotation,0.5);
        let id = rig::joint(s,arm,v(0,-0.105,0));
        let active = if i == 1 { take.activation } else if mail { 0.42 } else { 0.08 };
        // The elbow's local flexion rotates the inside of the sleeve.
        let lower = rotate(s.joints[arm+1].delta.rotation,v(0,-1,0));
        let inside = mesh_unit(v(lower.x,0,lower.z),v(0,0,1));
        s.joints[id].delta.translation = inside*(0.012*active*min(1.0,2*length(v(lower.x,0,lower.z))));
    }
    let path = brush_path();
    var parent = TAIL;
    var start = path[0];
    for i in 3 {
        let anchor = path[2+i];
        let id = rig::joint(s,parent,anchor-start);
        let phase: f32 = 6.283185307*fract(t)-0.58*i;
        // The tip changes direction last. Delays are fixed in time, so
        // evaluating this pose does not require the preceding frame.
        s.joints[id].delta.rotation = mul(y(0.085*trig::sin(phase)),z(0.076*trig::cos(2*phase)));
        start = anchor;
        parent = id;
    }
    rig::update(s,STRIDE_BONES);
}

fn perform(actor: rig::Skeleton&, line: const viseme::Performance&, time: f32,
           tall: f32 = 0, wave: f32 = 1, mail: bool = true, talk: bool = true,
           effort: Effort = Effort {}) -> Take {
    let t = clamp(time,0.0,3.0);
    let reference = Build { 0.23,0.23,0.106 };
    var source = rig::Skeleton {};
    skeleton(source,reference);
    var take = Take {};
    take.stroke = blend(source,t,wave,effort);
    // Bracing keeps some tone even at low net torque.
    take.activation = min(1.0,take.stroke.activation+0.35*effort.brace)*take.stroke.gain;
    let knee = body::Flex { 0.04,2.38 };
    for side in 2 {
        let foot = step(reference,t,side);
        let result = body::reach(source,foot.id,foot.goal,foot.pole,x(foot.pitch),knee);
        assert(result.message == "" && !result.limited);
    }
    let b = proportions(tall);
    skeleton(actor,b);
    let labels = body::names();
    var map = retarget::Mapping {};
    assert(retarget::build(map,source,labels,actor,labels).message == "");
    assert(retarget::apply(actor,source,map) == "");
    // The spine swings around local up. The shoulder starts in an
    // A-pose, so its cone is measured from that tilted bind direction.
    let spine = body::Cone { axis:v(0,1,0),max_swing:0.19,min_twist:-0.25,max_twist:0.25 };
    let shoulder = body::Cone { max_swing:0.94,min_twist:-0.23,max_twist:0.23 };
    assert(body::constrain(actor,CHEST,spine).message == "");
    assert(body::constrain(actor,PAW-2,shoulder).message == "");
    take.deflection = protect_face(actor);
    for side in 2 {
        let foot = step(b,t,side);
        let raw = actor.joints[foot.id].world.translation;
        take.raw[side] = raw;
        var goal = lerp(foot.goal,raw,0.35*foot.lift);
        goal.y = max(goal.y,foot.goal.y);
        let result = body::reach(actor,foot.id,goal,foot.pole,x(foot.pitch),knee);
        assert(result.message == "" && !result.limited);
        take.residual = max(take.residual,result.residual);
    }
    if mail {
        let chest = actor.joints[CHEST].world;
        let goal = chest.translation+rotate(chest.rotation,v(-0.217,0.105,0.242));
        let pole = chest.translation+rotate(chest.rotation,v(-0.5,-0.12,0));
        let result = body::reach(actor,GRIP,goal,pole,mul(chest.rotation,z(0.095)),body::Flex { 0.05,2.4,true });
        assert(result.message == "" && !result.limited);
    }
    if talk {
        let timing = viseme::Timing { lead:0.012,transition:0.048,release:0.055 };
        assert(viseme::drive(actor,JAW,v(1,0,0),take.shapes,line,t,timing) == "");
    }
    let blink = min(abs(t-0.875),abs(t-2.035));
    take.blink = 1-smooth(blink,0.009,0.072);
    tailoring(actor,t,take,mail);
    take
}
