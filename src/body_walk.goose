// A steady two-legged walk on feet that roll from heel to toe.
namespace body;
import .body;

// The underside of a foot, measured from its ankle in metres.
struct Sole { height: f32, toe: f32, heel: f32 }

// Distances in metres, angles in radians, period in seconds.
struct Walk {
    stride: f32, // from one landing of a foot to its next
    period: f32,
    duty: f32, // share of the cycle on the ground
    lift: f32, // clearance below the swinging foot
    sole: Sole,
    drop: f32 = 0, // how far the hips sink so both feet can reach
    land: f32 = 0.30, // toes up on landing
    push: f32 = 0.75, // heel up when leaving
    arms: f32 = 0.42, // swing of the upper arm to each side
    spread: f32 = 0.14, // upper arm away from the body
}

struct Step {
    phase: f32 = 0, // starts at touchdown
    planted: bool = false,
    flat: bool = false, // whole sole down, so the ankle stays put as well
    target: float3 = float3_0, // ankle
    rotation: floatq = floatq_identity,
    residual: f32 = 0,
    limited: bool = false,
}

struct Stride {
    message: const u8[:] = "",
    travel: f32 = 0,
    speed: f32 = 0,
    feet: Step[2] = [Step {};2], // left, right
    residual: f32 = 0,
    limited: bool = false,
}

const FLAT_FROM: f32 = 0.16; // shares of stance
const FLAT_TO: f32 = 0.56;

// Foot pitch in stance and its change per cycle. Positive lifts the heel.
fn foot_roll(w: const Walk&, u: f32) -> f32, f32 {
    let x = u/w.duty;
    if x < FLAT_FROM {
        let t = x/FLAT_FROM;
        return -w.land*(1-t*t*(3-2*t)),w.land*6*t*(1-t)/(FLAT_FROM*w.duty);
    }
    if x <= FLAT_TO { return 0,0; }
    let t = (x-FLAT_TO)/(1-FLAT_TO);
    return w.push*t*t,2*w.push*t/((1-FLAT_TO)*w.duty);
}

// Where the ankle goes, as (y,z) from its flat position, when the foot
// pitches around the edge of its heel or around its ball.
fn foot_lever(sole: const Sole&, pitch: f32) -> float2 {
    let arm = if pitch < 0 { -sole.heel } else { 0.7*sole.toe };
    let c = trig::cos(pitch);
    let s = trig::sin(pitch);
    float2 { sole.height*(c-1)+arm*s,sole.height*s+arm*(1-c) }
}

fn hermite(a: f32, da: f32, b: f32, db: f32, t: f32) -> f32 {
    let q = t*t;
    let c = q*t;
    a*(2*c-3*q+1)+da*(c-2*q+t)+b*(3*q-2*c)+db*(c-q)
}

// Ankle as (pitch, height above its flat position, distance ahead of the
// hips) at one phase.
fn foot_path(w: const Walk&, u: f32) -> float3 {
    let ahead = w.stride*(0.5*w.duty-u);
    if u < w.duty {
        let pitch,rate = foot_roll(w,u);
        let move = foot_lever(w.sole,pitch);
        return v(pitch,move.x,ahead+move.y);
    }
    let span = 1-w.duty;
    let t = (u-w.duty)/span;
    let off,rate = foot_roll(w,w.duty);
    let a = foot_lever(w.sole,off);
    let b = foot_lever(w.sole,-w.land);
    let ball = 0.7*w.sole.toe;
    let pull = (w.sole.height*trig::cos(off)+ball*trig::sin(off))*rate*span;
    // Positions on the ground, from the place the foot is leaving.
    let z = hermite(a.y,pull,w.stride+b.y,0,t);
    let pitch = hermite(off,rate*span,-w.land,0,t);
    // Follow the lowest edge of the sole, rounding the change from ball
    // to heel in the middle of the swing.
    let s = trig::sin(pitch);
    let bump = 4*t*(1-t);
    let round = 0.3*bump;
    let edge = 0.5*(ball-w.sole.heel)*s+0.5*(ball+w.sole.heel)*sqrt(s*s+round*round);
    v(pitch,w.sole.height*(trig::cos(pitch)-1)+edge+w.lift*bump*bump,ahead+z)
}

fn turn3(yaw: f32, pitch: f32, roll: f32) -> floatq {
    mul(spin(v(0,1,0),yaw),mul(spin(v(1,0,0),pitch),spin(v(0,0,1),roll)))
}

// Pelvis relative to its standing place, before travel.
fn hips(shape: const Shape&, w: const Walk&, cycle: f32) -> float3, floatq {
    let leg = shape.thigh+shape.shin;
    let turn: f32 = 6.2831853;
    // Longer steps vault higher over the standing leg.
    let vault = 0.0175*w.stride*w.stride/leg;
    let side = trig::cos(turn*(cycle-0.5*w.duty)); // over the left foot
    let y = -vault*trig::cos(2*turn*(cycle-0.02))-w.drop;
    return v(-0.3*shape.width*side,y,0),turn3(0.10*trig::cos(turn*cycle),0.03,-0.05*side);
}

fn track_of(shape: const Shape&, side: i64) -> f32 { (if side == 0 { -0.8 } else { 0.8 })*shape.width }

// How far the hips must sink for legs that are never quite straight.
fn needed_drop(shape: const Shape&, w: const Walk&) -> f32 {
    let leg = shape.thigh+shape.shin;
    let reach = 0.993*leg;
    var drop: f32 = 0;
    for k in 96 {
        let cycle: f32 = k/96.0;
        let at,q = hips(shape,w,cycle);
        for side in 2 {
            let phase = cycle+0.5*side;
            let foot = foot_path(w,phase-floor(phase));
            let hip = at+rotate(q,v(if side == 0 { -shape.width } else { shape.width },0,0));
            let x = hip.x-track_of(shape,side);
            let flat = x*x+foot.z*foot.z;
            if flat >= reach*reach { return 1e30; }
            drop = max(drop,hip.y+w.drop+leg-foot.y-sqrt(reach*reach-flat));
        }
    }
    drop
}

// Proportions of an adult walk, scaled by leg length. The stride shortens
// until the hips no longer have to sink far to reach both feet.
fn walk(shape: Shape, sole: Sole) -> Walk {
    let leg = shape.thigh+shape.shin;
    var w = Walk { 1.5*leg,1.06*sqrt(leg/0.86),0.62,0.03*leg,sole };
    w.spread = min(w.spread,shape.arm_spread);
    for k in 40 {
        w.drop = needed_drop(shape,w);
        if w.drop <= 0.05*leg { break; }
        w.stride *= 0.97;
    }
    w
}

fn valid_walk(w: const Walk&) -> bool {
    for x in [w.stride,w.period,w.lift,w.sole.height,w.sole.toe,w.sole.heel] {
        if !(x > 0 && is_finite(x)) { return false; }
    }
    for x in [w.land,w.push,w.arms,w.spread] { if !(x >= 0 && x <= 1.5) { return false; } }
    w.duty > 0.5 && w.duty < 0.9 && w.drop >= 0 && is_finite(w.drop)
}

// Seek to any second. The biped travels along +Z from where it was built,
// with its soles on the plane sole.height below its bind ankles.
fn pose(s: rig::Skeleton&, ids: Ids, shape: Shape, time: f32, w: Walk) -> Stride {
    if !(time >= 0 && is_finite(time)) || !valid_walk(w) { return Stride { "invalid walk or time" }; }
    let count = 15+(if shape.has_jaw { 1 } else { 0 })+(if shape.has_tail { 1 } else { 0 });
    if s.joints.len < count || ids.paw != count-1 || ids.pelvis != 0 { return Stride { "walk needs the biped it was built for" }; }
    let clock = (time as f64)/w.period;
    if clock > 65536 { return Stride { "walk seek out of range" }; }
    let cycle = (clock-floor(clock)) as f32;
    var out = Stride { travel:(clock*w.stride) as f32,speed:w.stride/w.period };
    var work = rig::Skeleton {};
    if !guard_pose(work,s) { return Stride { "invalid biped pose" }; }
    for i in count { work.joints[i].delta = rig::Pose {}; }

    let at,pelvis = hips(shape,w,cycle);
    let travel = v(0,0,out.travel);
    work.joints[ids.pelvis].delta = rig::Pose { at+travel,pelvis };
    let turn: f32 = 6.2831853;
    let swing = trig::cos(turn*(cycle-0.02)); // left leg ahead, left arm behind
    let side = trig::cos(turn*(cycle-0.5*w.duty));
    let chest = turn3(-0.09*swing,0.045+0.012*trig::cos(2*turn*(cycle-0.1)),0.022*side);
    work.joints[ids.chest].delta.rotation = mul(conjugate(pelvis),chest);
    rig::evaluate(work);
    rig::orient(work,ids.head,turn3(-0.02*swing,0.012*trig::cos(2*turn*(cycle-0.16)),0.006*side));
    for hand in 2 {
        let sign: f32 = if hand == 0 { -1 } else { 1 };
        let shoulder = if hand == 0 { ids.shoulder_l } else { ids.shoulder_r };
        let elbow = if hand == 0 { ids.elbow_l } else { ids.elbow_r };
        let back = -sign*swing;
        let late = -sign*trig::cos(turn*(cycle-0.07));
        rig::orient(work,shoulder,mul(chest,mul(spin(v(0,0,1),sign*w.spread),spin(v(1,0,0),w.arms*back-0.04))));
        work.joints[elbow].delta.rotation = spin(v(1,0,0),-w.arms*(0.75-0.5*late));
    }
    rig::evaluate(work);
    if shape.has_tail { work.joints[ids.tail].delta.rotation = turn3(-0.1*trig::cos(turn*(cycle-0.15)),0,0); }

    let bind = shape.pelvis;
    let stand = shape.thigh+shape.shin;
    for &foot,i in out.feet {
        let tip = if i == 0 { ids.foot_l } else { ids.foot_r };
        let phase = cycle+0.5*i;
        foot.phase = phase-floor(phase);
        foot.planted = foot.phase < w.duty;
        foot.flat = foot.phase >= FLAT_FROM*w.duty && foot.phase <= FLAT_TO*w.duty;
        let path = foot_path(w,foot.phase);
        foot.target = v(bind.x+track_of(shape,i),bind.y-stand+path.y,bind.z+out.travel+path.z);
        foot.rotation = spin(v(1,0,0),path.x);
        let hip = work.joints[work.joints[work.joints[tip].parent].parent].world.translation;
        let r = reach(work,tip,foot.target,0.5*(hip+foot.target)+v(0,0,4*stand),foot.rotation);
        if r.message != "" { return Stride { r.message }; }
        foot.residual = r.residual;
        foot.limited = r.limited;
        out.residual = max(out.residual,r.residual);
        out.limited = out.limited || r.limited;
    }
    for j,i in work.joints { s.joints[i] = j; }
    out
}
