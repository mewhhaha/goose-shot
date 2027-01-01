// A timed vertical impulse on a shoulder girdle supported by four legs.
namespace gait;
import .gait;
import .body;

// Strength is a multiple of the reference torque. Brace and signed impact
// are fractions. Positive impact presses down. Mass in kg, time in seconds.
struct Effort {
    strength: f32 = 1,
    brace: f32 = 0.4,
    impact: f32 = 0,
    hit_time: f32 = 1.5,
    mass: f32 = 0, // zero estimates mass from the proportions
}

// Motor reports the free response. Angle includes the contact limit.
// Positive pitch lowers the chest. Contact residuals are in metres.
struct Reaction {
    message: const u8[:] = "",
    angle: f32 = 0, // radians
    activation: f32 = 0,
    saturated: bool = false,
    limited: bool = false,
    gain: f32 = 1, // fraction of the motor angle accepted by all four limbs
    residual: f32 = 0,
    feet: Foot[4] = [Foot {};4],
    motor: body::Sample = body::Sample {},
    mass: f32 = 0, // kg
    capacity: f32 = 0, // N m
    impulse: f32 = 0, // N s, down positive
    moment: f32 = 0, // N m s around +X
}

fn reaction(shape: quad::Shape, time: f32, e: Effort) -> Reaction {
    if !(time >= 0 && is_finite(time) && e.hit_time >= 0 && is_finite(e.hit_time) &&
         e.strength >= 0.2 && e.strength <= 2 && e.brace >= 0 && e.brace <= 1 &&
         abs(e.impact) <= 1 && e.mass >= 0 && is_finite(e.mass)) {
        return Reaction { "invalid quadruped effort or impact time" };
    }
    let h = shape.fore.height;
    let density: f32 = if shape.hoof { 160 } else if quad::feline(shape) { 200 } else { 120 };
    let mass = if e.mass > 0 { e.mass } else { density*h*h*h };
    // A reference tip speed proportional to sqrt(g*h) produces similar
    // reactions at different scales. Use a fixed horizontal lever, so a
    // later seek cannot change the impulse by moving the shoulder.
    let rate = sqrt(9.81/h);
    let impulse = 0.11*mass*sqrt(9.81*h)*e.impact;
    let hit = body::hit(0,v(1,0,0),v(0,0,shape.length*0.5),v(0,-impulse,0));
    let inertia = mass*(0.3*h)*(0.3*h);
    let capacity = 0.16*mass*9.81*h*e.strength*(1+0.35*e.brace);
    let frequency = (3.4+1.6*e.brace)*rate*sqrt(e.strength);
    let motor = body::Motor {
        strength:capacity,inertia:inertia,stiffness:inertia*frequency*frequency,
        damping:2*inertia*frequency*(0.65+0.4*e.brace),friction:0.05*inertia*rate,
        min_angle:-0.15,max_angle:0.22,
    };
    if !mesh_positive(mass) || !mesh_positive(capacity) || !is_finite(impulse) || !is_finite(hit.impulse) {
        return Reaction { "quadruped mass or impulse out of range" };
    }
    let rest = [Key<f32> { 0,0 }];
    let sample = if time < e.hit_time || e.impact == 0 { body::sample(motor,0,rest) }
                 else { body::sample(motor,min(time-e.hit_time,60),rest,[hit]) };
    if sample.message != "" { return Reaction { sample.message }; }
    Reaction { angle:sample.angle,activation:sample.activation,saturated:sample.saturated,
               limited:sample.stopped,motor:sample,mass:mass,capacity:capacity,
               impulse:impulse,moment:hit.impulse }
}

// Every attempt starts at the same gait pose, including when a leg
// reaches its stop. Replant all four original targets before committing.
fn replant(work: rig::Skeleton&, base: const rig::Skeleton&, ids: quad::Ids,
           shape: quad::Shape, baseline: const Reaction&, r: Reaction&, gain: f32) -> bool {
    work.joints.clear();
    work.joints.append(base.joints);
    let angle = gain*r.motor.angle;
    let axis = v(1,0,0);
    let scale: f32[4] = [1,0.22,-0.65,-0.27];
    for id,i in [ids.spine,ids.chest,ids.neck,ids.head] {
        let q = work.joints[id].delta.rotation;
        work.joints[id].delta.rotation = mul(q,spin(axis,scale[i]*angle));
    }
    for i in 2 {
        let root = ids.legs[i].root;
        let slide = -angle*shape.fore.height*(0.06+0.05*baseline.feet[i].load);
        work.joints[root].delta.translation += rotate(conjugate(work.joints[root].bind.rotation),v(0,slide,0));
    }
    r.residual = 0;
    for &foot,i in r.feet {
        let leg = swing_leg(shape,i,foot);
        let pin = quad::plant_coupled(work,ids,shape,i,foot.target,foot.rotation,leg.ratio);
        if pin.message != "" { r.message = pin.message; return false; }
        // Compare radii before the rounded world translations of the three
        // links accumulate. A reachable step far from the origin may have
        // a larger residual even with no change in available reach.
        let root = work.joints[ids.legs[i].root].world.translation;
        let radius = length(rig::pin_vector(foot.target-root));
        let y,z = quad::offset(leg,pin.flex);
        let miss = abs(radius-sqrt(y*y+z*z));
        if pin.limited || miss > baseline.feet[i].residual+1.5e-6*leg.height { return false; }
        // The pad below the wrist needs room as the leg sinks. A paw
        // already lying lower can lift but cannot be pressed any lower.
        if i < 2 && foot.planted && digitigrade(shape) {
            let up = rotate(foot.rotation,v(0,1,0));
            let wrist = ids.legs[i].ankle;
            let height = dot(up,base.joints[wrist].world.translation-foot.target);
            let rest = min(height,0.16*leg.distal);
            if dot(up,work.joints[wrist].world.translation-foot.target) < rest { return false; }
        }
        foot.residual = pin.residual;
        r.residual = max(r.residual,pin.residual);
    }
    r.angle = angle;
    r.gain = gain;
    true
}

// A three-link chain can put the same paw at the same target with
// different wrist bends. Check the actual bind-local hinges before
// even an idle hit. Local rotations avoid subtracting distant world
// coordinates. Either quaternion sign describes the same pose.
fn hinges_match(s: const rig::Skeleton&, limb: quad::Limb, leg: quad::Leg, fore: bool) -> bool {
    if !quad::valid_coupling(leg,leg.ratio) { return false; }
    for id in [limb.bend,limb.ankle,limb.foot] {
        if s.joints[id].delta.translation != float3_0 { return false; }
    }
    let knee = s.joints[limb.bend];
    let heel = s.joints[limb.ankle];
    let bend = rig::combine(knee.bind,knee.delta).rotation;
    let ankle = rig::combine(heel.bind,heel.delta).rotation;
    let flex = 2*trig::atan2(abs(bend.x),abs(bend.w));
    let lo,hi = quad::flex_limits(leg,leg.ratio);
    if !(flex >= lo-2e-6 && flex <= hi+2e-6) { return false; }
    let sign: f32 = if fore { 1 } else { -1 };
    let a = quad::pitch(-sign*flex);
    let b = quad::pitch(sign*flex*leg.ratio);
    min(length(bend-a),length(bend+a)) <= 2e-6 && min(length(ankle-b),length(ankle+b)) <= 2e-6
}

// Apply once after a fresh pose or transition at this time. Keep planted
// contacts fixed and return the motor effort, accepted angle and IK errors.
fn absorb(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, pose: Report,
          time: f32, effort: Effort = Effort {}) -> Reaction {
    if pose.message != "" || pose.limited || ids != (quad::Ids {}) ||
       !quad::valid_shape(shape) || !quad::matches(s,shape) {
        return Reaction { "absorb requires a reachable quadruped gait" };
    }
    var r = reaction(shape,time,effort);
    if r.message != "" { return r; }
    var base = rig::Skeleton {};
    if !body::guard_pose(base,s) { return Reaction { "invalid quadruped pose" }; }
    r.feet = pose.feet;
    for &f,i in r.feet {
        let joint = base.joints[ids.legs[i].foot].world;
        let leg = if i < 2 { shape.fore } else { shape.hind };
        f.residual = distance(joint.translation,f.target);
        if f.limited || !(f.load >= 0 && f.load <= 1 && f.fold >= 0 && f.fold <= 1 &&
           f.cushion >= 0 && f.cushion <= 1 && f.toe >= 0 && is_finite(f.toe)) ||
           (f.planted && f.fold != 0) ||
           (!shape.hoof && f.toe != 0) || !mesh_finite(f.ground) ||
           !(f.phase >= 0 && f.phase < 1 && f.residual <= 1e-5*leg.height) ||
           !(min(length(joint.rotation-f.rotation),length(joint.rotation+f.rotation)) <= 1e-5) {
            return Reaction { "gait targets do not match this pose" };
        }
        if !hinges_match(base,ids.legs[i],swing_leg(shape,i,f),i < 2) {
            return Reaction { "gait coupling does not match this pose" };
        }
        if shape.hoof && f.planted {
            // A stale toe length can leave the ankle and its rotation
            // unchanged while reporting a different point of support.
            let target = f.ground+rotate(f.rotation,v(0,leg.sole,-f.toe));
            // Adding the toe offset and subtracting it again on a flat
            // hoof may round by one float step far down the trail.
            let tolerance = max(1e-5*leg.height,1.2e-7*abs(f.ground.z));
            if !(distance(f.target,target) <= tolerance) {
                return Reaction { "hoof contact does not match this pose" };
            }
        }
        r.residual = max(r.residual,f.residual);
    }
    if r.angle == 0 { return r; }
    var work = rig::Skeleton {};
    let baseline = r;
    if !replant(work,base,ids,shape,baseline,r,1) {
        if r.message != "" { return Reaction { r.message }; }
        r.limited = true;
        var lo: f32 = 0;
        var hi: f32 = 1;
        for iteration in 14 {
            let gain = (lo+hi)*0.5;
            if replant(work,base,ids,shape,baseline,r,gain) { lo = gain; }
            else if r.message != "" { return Reaction { r.message }; }
            else { hi = gain; }
        }
        if lo == 0 {
            r.angle = 0;
            r.gain = 0;
            r.residual = baseline.residual;
            r.feet = baseline.feet;
            return r;
        }
        if !replant(work,base,ids,shape,baseline,r,lo) {
            return Reaction { "failed to seat quadruped after impact" };
        }
    }
    for j,i in work.joints { s.joints[i] = j; }
    r
}
