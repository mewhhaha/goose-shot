// Pose a cat from its trunk and its four paws. Every joint follows from
// where the weight is and where the paws are.
namespace feline;
import .quad;

// One leg. The paw is its foot joint in the world. The last bone, from the
// wrist or the hock down to the paw, has its own angle: a cat stands on
// its toes and folds that bone further than its elbow or stifle.
struct Paw {
    at: float3 = float3_0,
    pitch: f32 = 0, // heel up is positive
    tilt: f32 = 0, // last bone from vertical, negative with the hock behind the paw
    splay: f32 = 0, // elbow or stifle away from the body
    planted: bool = false,
    force: f32 = 0, // pushed into the ground, in body weights
}

// Angles in radians, lengths in metres. The trunk centre is halfway
// between the shoulders and the hips.
struct Trunk {
    centre: float3 = float3_0,
    yaw: f32 = 0, pitch: f32 = 0, roll: f32 = 0, // nose down is positive
    bow: f32 = 0, // back rounded is positive
    bend: f32 = 0, // spine curved to the left is positive
    twist: f32 = 0, // roll of the shoulders against the hips
    glide: float3[2] = [float3_0;2], // shoulder blades over the ribs, as (0, up, forward)
    neck: f32 = 0.6, // rise of the neck over the horizon
    gaze: f32 = 0, // head from level, down is positive
    glance: f32 = 0, // head to the left
    tail: f32[4] = [0.15,-0.15,0,0.7], // rise of each tail link over the line of the back
}

struct Stance { trunk: Trunk = Trunk {}, paws: Paw[4] = [Paw {};4] } // ForeL ForeR HindL HindR

fn turn(yaw: f32, pitch: f32, roll: f32) -> floatq {
    mul(spin(v(0,1,0),yaw),mul(spin(v(1,0,0),pitch),spin(v(0,0,1),roll)))
}

fn mix(a: f32, b: f32, t: f32) -> f32 { a+(b-a)*t }
fn soft(x: f32) -> f32 { let t = clamp(x,0.0,1.0); t*t*(3-2*t) }
fn softer(x: f32) -> f32 { let t = clamp(x,0.0,1.0); t*t*t*(10+t*(6*t-15)) }

// A smooth closed curve through values spaced evenly around one cycle.
fn wave(values: const f32[:], phase: f32) -> f32 {
    let n = values.len;
    let x = (phase-floor(phase))*n;
    let i = min(floor(x) as i64,n-1);
    let t = x-i;
    let a = values[(i+n-1)%n];
    let b = values[i];
    let c = values[(i+1)%n];
    let d = values[(i+2)%n];
    b+0.5*t*(c-a+t*(2*a-5*b+4*c-d+t*(3*(b-c)+d-a)))
}

// Rotation of a link whose bone runs down its own -Y and bends around +X.
fn aim(dir: float3, hinge: float3) -> floatq {
    let y = -dir;
    let x = rig::perpendicular(dir,hinge);
    normalize(quat_cast([x,y,cross(x,y)]))
}

// From the hips to the shoulders for a level trunk.
fn back_line(shape: const quad::Shape&, bow: f32) -> float2 {
    let rise = 0.5*(shape.fore.height-shape.hind.height);
    let a = rotate(quad::pitch(-bow),v(0,rise+shape.arch,0.5*shape.length));
    let b = rotate(quad::pitch(bow),v(0,rise-shape.arch,0.5*shape.length));
    float2 { a.z+b.z,a.y+b.y }
}

// Pitch and centre height that hold the hips and shoulders at two heights.
fn hang(shape: const quad::Shape&, t: Trunk&, hips: f32, shoulders: f32) {
    let line = back_line(shape,t.bow);
    let size = length(line);
    t.pitch = trig::atan2(line.y,line.x)-trig::asin((shoulders-hips)/size);
    t.centre.y = 0.5*(hips+shoulders);
}

// Pose the trunk, then bend the legs to paws already placed in the world.
// Returns how far the worst planted paw is from its place, in metres.
fn set(actor: rig::Skeleton&, shape: const quad::Shape&, s: const Stance&) -> f32 {
    carry(actor,shape,s.trunk);
    stand(actor,shape,s)
}

struct Reach { hinge: float3, upper: float3, lower: float3, distal: float3, short: f32 }

// Bend three links from root to paw. The last keeps its angle unless the
// paw is out of reach, then it gives way first.
fn leg_links(leg: const quad::Leg&, root: float3, paw: Paw, facing: floatq, side: f32, fore: bool) -> Reach {
    let sign: f32 = if fore { 1 } else { -1 };
    let hinge = rotate(facing,v(1,0,0));
    let most = 0.992*(leg.upper+leg.lower);
    // Flesh stops an elbow or a stifle at about 48 degrees, or 36 under load.
    let loaded = paw.planted || paw.force > 0;
    let least = sqrt(leg.upper*leg.upper+leg.lower*leg.lower-2*leg.upper*leg.lower*(if loaded { 0.81 } else { 0.67 }));
    var ankle = float3_0;
    var tilt = paw.tilt;
    for step in 4 {
        // up from the paw, back when the tilt is negative
        let up = rotate(facing,v(0,trig::cos(tilt),trig::sin(tilt)));
        ankle = paw.at+up*leg.distal;
        let d = length(ankle-root);
        if d >= least && d <= most { break; }
        // A tucked paw gives way to the folded leg above it.
        if d < least && !loaded { ankle = root+unit(ankle-root)*least; break; }
        // Turn the last bone until the other two can close the gap.
        let away = root-paw.at;
        let local = rotate(conjugate(facing),away);
        let toward = trig::atan2(local.z,local.y);
        let far = length(float2 { local.y,local.z });
        let goal = if d > most { most } else { least };
        let c = (far*far+leg.distal*leg.distal+local.x*local.x-goal*goal)/(2*far*leg.distal);
        let open = trig::acos(c);
        let a = toward+open;
        let b = toward-open;
        tilt = if abs(a-tilt) < abs(b-tilt) { a } else { b };
    }
    let up = rotate(facing,v(0,trig::cos(tilt),trig::sin(tilt)));
    let gap = ankle-root;
    let d = length(gap);
    let r = clamp(d,abs(leg.upper-leg.lower)+1e-5,leg.upper+leg.lower-1e-5);
    let dir = unit(gap);
    // The elbow points back and the stifle forward, both a little outward.
    // Turning around the same hinge at any reach, they never change sides.
    let flat = rig::perpendicular(dir,cross(hinge,dir)*sign);
    let pole = rotate(spin(dir,side*sign*paw.splay),flat);
    let x = 0.5*(r+(leg.upper-leg.lower)*(leg.upper+leg.lower)/r);
    let y = sqrt(max(0.0,leg.upper*leg.upper-x*x));
    let bend = dir*x+pole*y;
    let axis = cross(pole,dir)*(-sign);
    let miss = length(gap)-r;
    Reach { if dot(axis,hinge) < 0 { -axis } else { axis },unit(bend),unit(dir*r-bend),-up,abs(miss) }
}

// Set the spine, head, tail and shoulder blades. The legs follow with
// stand().
fn carry(actor: rig::Skeleton&, shape: const quad::Shape&, t: const Trunk&) {
    let ids = quad::Ids {};
    let base = turn(t.yaw,t.pitch,t.roll);
    let hips = mul(base,turn(-t.bend,-t.bow,-0.5*t.twist));
    let loin = mul(base,turn(t.bend,t.bow,0));
    let ribs = mul(base,turn(1.4*t.bend,0.5*t.bow,0.5*t.twist));
    let rise = 0.5*(shape.fore.height-shape.hind.height);
    let line = rotate(hips,v(0,rise+shape.arch,0.5*shape.length))+rotate(loin,v(0,rise-shape.arch,0.5*shape.length));
    for i in 25 { actor.joints[i].delta = rig::Pose {}; }
    actor.joints[ids.pelvis].delta = rig::Pose { t.centre-line*0.5-actor.joints[ids.pelvis].bind.translation,hips };
    actor.joints[ids.spine].delta.rotation = mul(conjugate(hips),loin);
    actor.joints[ids.chest].delta.rotation = mul(conjugate(loin),ribs);
    let neck = turn(t.yaw+0.5*t.bend+0.4*t.glance,trig::atan2(shape.head.y,shape.head.z)-t.neck,0.3*t.roll);
    actor.joints[ids.neck].delta.rotation = mul(conjugate(ribs),neck);
    actor.joints[ids.head].delta.rotation = mul(conjugate(neck),turn(t.yaw+t.glance,t.gaze,0));
    var before: f32 = 0;
    for id,i in ids.tail {
        let link = shape.tail[min(i+1,3)];
        let bend = t.tail[i]-trig::atan2(link.y,-link.z);
        actor.joints[id].delta.rotation = quad::pitch(bend-before);
        before = bend;
    }
    for i in 2 {
        let root = ids.legs[i].root;
        actor.joints[root].delta.translation = rotate(conjugate(actor.joints[root].bind.rotation),t.glide[i]);
    }
    rig::evaluate(actor);
}

// Bend the legs to the paws. Returns how far the worst planted paw is
// from its place, in metres.
fn stand(actor: rig::Skeleton&, shape: const quad::Shape&, s: const Stance&) -> f32 {
    let ids = quad::Ids {};
    let t = s.trunk;
    var worst: f32 = 0;
    let facing = spin(v(0,1,0),t.yaw);
    for limb,i in ids.legs {
        let paw = s.paws[i];
        let fore = i < 2;
        let leg = if fore { shape.fore } else { shape.hind };
        let side: f32 = if i%2 == 0 { 1 } else { -1 };
        let r = leg_links(leg,actor.joints[limb.root].world.translation,paw,facing,side,fore);
        rig::orient(actor,limb.root,aim(r.upper,r.hinge));
        rig::orient(actor,limb.bend,aim(r.lower,r.hinge));
        rig::orient(actor,limb.ankle,aim(r.distal,rotate(facing,v(1,0,0))));
        rig::orient(actor,limb.foot,turn(t.yaw,paw.pitch,0));
        if paw.planted { worst = max(worst,distance(actor.joints[limb.foot].world.translation,paw.at)); }
    }
    worst
}

// Side-view joint angles of one leg in degrees, as anatomists give them:
// 180 is straight. (hip or shoulder against the trunk, stifle or elbow,
// hock or wrist)
fn angles(actor: const rig::Skeleton&, i: i64) -> float3 {
    let ids = quad::Ids {};
    let limb = ids.legs[i];
    let at = [actor.joints[limb.root].world.translation,actor.joints[limb.bend].world.translation,
              actor.joints[limb.ankle].world.translation,actor.joints[limb.foot].world.translation];
    let back = actor.joints[ids.pelvis].world.translation-actor.joints[ids.chest].world.translation;
    let trunk = if i < 2 { back } else { -back };
    let first = trig::acos(dot(unit(trunk),unit(at[1]-at[0])));
    let second = trig::acos(dot(unit(at[0]-at[1]),unit(at[2]-at[1])));
    let third = trig::acos(dot(unit(at[1]-at[2]),unit(at[3]-at[2])));
    v(first,second,third)*57.29578
}
