// The native film and the in-browser controller both call this pose.
// The caller imports either shot or just gait_impact from the library.
namespace footfall;

const DOG: i64 = 0;
const CAT: i64 = 1;
const HORSE: i64 = 2;
const HZ: i64 = 60;
const LAST: i64 = 240;

fn breed(kind: i64) -> quad::Shape {
    if kind == CAT { quad::cat() } else if kind == HORSE { quad::horse() } else { quad::dog() }
}

fn fade(t: f32, a: f32, b: f32) -> f32 { ease(ramp(t,a,b),Ease.Smooth) }
fn pitch(angle: f32) -> floatq { spin(v(1,0,0),angle) }
fn yaw(angle: f32) -> floatq { spin(v(0,1,0),angle) }
fn roll(angle: f32) -> floatq { spin(v(0,0,1),angle) }

struct Take {
    report: gait::Report,
    hit: gait::Reaction,
    ears: floatq[2] = [floatq_identity;2],
    fringe: floatq = floatq_identity,
    mane: floatq[3] = [floatq_identity;3],
}

fn expression(take: Take&, kind: i64, t: f32) {
    let angle = TAU*take.report.cycle;
    for i in 2 {
        let side: f32 = 1-2*i;
        if kind == DOG {
            let bob = trig::sin(2*angle-0.79+0.31*side);
            let alert = fade(take.report.speed,5.1,0.9);
            let fold = mul(roll(side*(0.095+0.087*bob)),pitch(0.157+0.127*bob+0.22*alert));
            take.ears[i] = mul(yaw(-side*(0.032+0.319*alert)),fold);
        } else {
            let cock = 0.083*trig::sin(7*t+side)+0.26*fade(abs(t-1.11),0.29,0);
            take.ears[i] = mul(yaw((0.42+cock)*side),roll(-side*(0.293+0.042*trig::sin(angle))));
        }
    }
    if kind == CAT {
        let wind = fade(take.report.speed,0.57,3.21);
        let back = pitch(0.055-0.391*wind-0.074*trig::cos(angle-2.7));
        for &ear in take.ears { ear = mul(back,ear); }
    }
    take.fringe = pitch(0.025*trig::sin(2*angle-0.45));
    if kind == HORSE {
        // The forelock leads a travelling wave down the crest. The
        // longest locks trail farther when the neck is low at speed.
        let wind = fade(take.report.speed,1.0,12.0);
        for &turn,i in take.mane {
            let phase = angle-0.64*i;
            let bob = trig::sin(phase-0.81)+0.31*trig::sin(2*phase+0.35);
            let tilt: f32 = if i == 0 { -0.28 } else if i == 1 { -0.141 } else { -0.21 };
            let bend = -0.044+(0.09+tilt)*wind+(0.028+0.027*wind)*bob;
            turn = mul(pitch(bend),yaw(0.036*trig::cos(phase-0.74)));
        }
    }
}

// First establish the targets. Respond to a signed blow, then let the
// animal notice the camera and turn back to the trail. The look affects
// only the head and the tail, leaving the planted chains untouched.
fn perform(actor: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, kind: i64,
           mode: i64, t: f32, effort: gait::Effort, lead_left: bool = false) -> Take {
    let walk = gait::walk(shape);
    let trot = gait::trot(shape);
    let report = if mode == 3 {
        var profile = gait::gallop(shape,lead_left);
        // Flat toe edges measured in the bind pose, averaged over each
        // pair. Keep them here so the live solver needs no coat geometry.
        if shape.hoof { profile.toe = float2 { 0.05730,0.05168 }*shape.fore.height; }
        gait::run(actor,ids,shape,t,profile)
    } else if mode == 0 { gait::transition(actor,ids,shape,t,walk,trot,1.3,1.25) }
      else { gait::pose(actor,ids,shape,t,if mode == 1 { walk } else { trot }) };
    if report.message != "" { return Take { report,gait::Reaction { report.message } }; }
    let hit = gait::absorb(actor,ids,shape,report,t,effort);
    var take = Take { report,hit };
    if hit.message != "" { return take; }
    if mode == 3 {
        expression(take,kind,t);
        return take;
    }
    let look = fade(t,0.12,0.69)*fade(t,1.56,0.97);
    let extent = if kind == HORSE { 0.162 } else if kind == DOG { 0.391 } else { 0.329 };
    let glance = mul(yaw(-extent*look),roll(0.112*look));
    let head = actor.joints[ids.head].delta.rotation;
    actor.joints[ids.head].delta.rotation = mul(head,glance);
    if kind == DOG {
        for id,i in ids.tail {
            let wag = yaw(0.117*trig::sin(TAU*report.cycle*2-0.52*i));
            actor.joints[id].delta.rotation = mul(actor.joints[id].delta.rotation,wag);
        }
    }
    rig::evaluate(actor);
    expression(take,kind,t);
    take
}
