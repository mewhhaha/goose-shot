// Reusable bipeds, two-bone goals and torque-limited hinge motors.
namespace body;
import .rig;
import .body_guard;

// Metres, facing +Z with +Y up. Pelvis is absolute. Chest and tail are
// relative to pelvis, head and right shoulder to chest, jaw to head.
// Hip width is the distance from the midline to one hip.
struct Shape {
    pelvis: float3 = float3 { 0,0.42235,0 },
    chest: float3 = float3_0,
    head: float3 = float3 { 0,0.502,0.012 },
    jaw: float3 = float3 { 0,-0.109,0.175 },
    tail: float3 = float3 { 0,0.036,-0.11 },
    width: f32 = 0.099,
    thigh: f32 = 0.18,
    shin: f32 = 0.225,
    shoulder: float3 = float3 { 0.185,0.239,0 },
    upper: f32 = 0.195,
    forearm: f32 = 0.204,
    arm_spread: f32 = 0, // radians out from -Y in the bind pose
    has_jaw: bool = true,
    has_tail: bool = true,
}

// Approximate adult proportions from standing height. The origin is on
// the floor between the heels. Edit the resulting shape before building.
fn adult(height: f32 = 1.75, origin: float3 = float3_0) -> Shape {
    Shape {
        pelvis:origin+v(0,0.53,0)*height, chest:v(0,0.155,0)*height,
        head:v(0,0.195,0)*height, jaw:v(0,0.012,0.036)*height,
        width:0.055*height, thigh:0.25*height, shin:0.24*height,
        shoulder:v(0.115,0.13,0)*height, upper:0.18*height, forearm:0.15*height,
        has_jaw:false, has_tail:false,
    }
}

// Named indices into a rig::Skeleton. Omitted joints have index -1.
struct Ids {
    pelvis: i32 = -1, chest: i32 = -1, head: i32 = -1, jaw: i32 = -1, tail: i32 = -1,
    hip_l: i32 = -1, knee_l: i32 = -1, foot_l: i32 = -1,
    hip_r: i32 = -1, knee_r: i32 = -1, foot_r: i32 = -1,
    shoulder_l: i32 = -1, elbow_l: i32 = -1, grip: i32 = -1,
    shoulder_r: i32 = -1, elbow_r: i32 = -1, paw: i32 = -1,
}

// Default order matches the Postmark courier, including its hand labels.
fn names() -> const u8[:][17] {
    ["Pelvis","Chest","Head","Jaw","Tail",
     "HipL","KneeL","FootL","HipR","KneeR","FootR",
     "ShoulderL","ElbowL","Grip","ShoulderR","ElbowR","Paw"]
}

// Joint labels for retargeting and export, skipping omitted sockets.
fn labels(shape: Shape) -> const u8[:][>..] {
    var result: const u8[:][>..] = [];
    for label,i in names() {
        if i == 3 && !shape.has_jaw || i == 4 && !shape.has_tail { continue; }
        result.push(label);
    }
    result
}

// Build a measured biped or replace an existing rig on success only.
fn build(out: rig::Skeleton&, shape: Shape = Shape {}) -> Ids, const u8[:] {
    for p in [shape.pelvis,shape.chest,shape.head,shape.jaw,shape.tail,shape.shoulder] {
        if !is_finite(length_sq(p)) { return Ids {},"invalid biped offset"; }
    }
    for size in [shape.width,shape.thigh,shape.shin,shape.shoulder.x,shape.upper,shape.forearm] {
        if size <= 0 || !mesh_positive(size*size) { return Ids {},"invalid biped length or width"; }
    }
    if !(shape.arm_spread >= 0 && shape.arm_spread <= 1.57079633) {
        return Ids {},"arm spread must be between zero and a quarter turn";
    }
    var s = rig::Skeleton {};
    var ids = Ids {};
    ids.pelvis = rig::joint(s,-1,shape.pelvis);
    ids.chest = rig::joint(s,ids.pelvis,shape.chest);
    ids.head = rig::joint(s,ids.chest,shape.head);
    if shape.has_jaw { ids.jaw = rig::joint(s,ids.head,shape.jaw); }
    if shape.has_tail { ids.tail = rig::joint(s,ids.pelvis,shape.tail); }
    ids.hip_l = rig::joint(s,ids.pelvis,v(-shape.width,0,0));
    ids.knee_l = rig::joint(s,ids.hip_l,v(0,-shape.thigh,0));
    ids.foot_l = rig::joint(s,ids.knee_l,v(0,-shape.shin,0));
    ids.hip_r = rig::joint(s,ids.pelvis,v(shape.width,0,0));
    ids.knee_r = rig::joint(s,ids.hip_r,v(0,-shape.thigh,0));
    ids.foot_r = rig::joint(s,ids.knee_r,v(0,-shape.shin,0));
    let a = shape.shoulder;
    let spread = spin(v(0,0,1),shape.arm_spread);
    ids.shoulder_l = rig::joint(s,ids.chest,v(-a.x,a.y,a.z),conjugate(spread));
    ids.elbow_l = rig::joint(s,ids.shoulder_l,v(0,-shape.upper,0));
    ids.grip = rig::joint(s,ids.elbow_l,v(0,-shape.forearm,0));
    ids.shoulder_r = rig::joint(s,ids.chest,a,spread);
    ids.elbow_r = rig::joint(s,ids.shoulder_r,v(0,-shape.upper,0));
    ids.paw = rig::joint(s,ids.elbow_r,v(0,-shape.forearm,0));
    for j in s.joints {
        let p = j.world.translation;
        if !is_finite(length_sq(p)) || j.parent >= 0 && j.bind.translation != float3_0 &&
           p == s.joints[j.parent].world.translation {
            return Ids {},"biped offset lost at this scale";
        }
    }
    out.joints.clear();
    out.joints.append(s.joints);
    return ids,"";
}

// Flexion from a straight limb, in radians. A forward knee rotates on
// local +X. Use reverse for a backward elbow on -X.
struct Flex { min_angle: f32 = 0, max_angle: f32 = 2.55, reverse: bool = false }
struct Reach {
    message: const u8[:] = "",
    residual: f32 = 0, // actual endpoint error in metres
    flex: f32 = 0,
    limited: bool = false,
}

// Place a hand or foot at a world-space point and pin its orientation.
// The elbow or knee faces the pole. Return the nearest feasible pose for
// unreachable goals. Invalid input leaves joint deltas unchanged.
fn reach(s: rig::Skeleton&, tip: i32, goal: float3, pole: float3,
         orientation: floatq = floatq_identity, limits: Flex = Flex {}) -> Reach {
    if tip < 0 || tip >= s.joints.len || !mesh_finite(goal) || !mesh_finite(pole) ||
       !mesh_positive(length_sq(orientation)) {
        return Reach { "invalid limb endpoint or orientation" };
    }
    if !(limits.min_angle >= 0 && limits.min_angle <= limits.max_angle && limits.max_angle <= 3.1415927) {
        return Reach { "invalid flexion limits" };
    }
    let mid = s.joints[tip].parent;
    if mid < 0 || mid >= tip { return Reach { "missing limb hinge" }; }
    let base = s.joints[mid].parent;
    if base < 0 || base >= mid { return Reach { "missing limb root" }; }
    for id in [mid,tip] {
        let link = s.joints[id];
        let p = link.bind.translation;
        if p.x != 0 || p.z != 0 || p.y >= 0 || !mesh_positive(p.y*p.y) ||
           link.delta.translation != float3_0 || link.bind.rotation != floatq_identity {
            return Reach { "expected two fixed-length biped links along local -Y" };
        }
    }
    rig::evaluate(s);
    let pivot = s.joints[base].world.translation;
    let move = goal-pivot;
    let hint = pole-pivot;
    let distance_sq = length_sq(double3 { move.x,move.y,move.z });
    if !is_finite(distance_sq as f32) || !is_finite(length_sq(hint)) {
        return Reach { "limb goal or pole out of range" };
    }
    let down = v(0,-1,0);
    let dir = mesh_unit(move,down);
    let bend = rig::perpendicular(dir,mesh_unit(hint,float3_0));
    let normal = normalize(cross(bend,dir));
    let u = -s.joints[mid].bind.translation.y as f64;
    let l = -s.joints[tip].bind.translation.y as f64;
    // The half-angle formula avoids acos near a straight or folded limb.
    let d2 = distance_sq;
    let y = sqrt(max(0.0,(u+l)*(u+l)-d2));
    let x = sqrt(max(0.0,d2-(u-l)*(u-l)));
    let angle = clamp((2*trig::atan2(y,x)) as f32,limits.min_angle,limits.max_angle);
    let a = min(PI,angle as f64);
    let along = u+l*trig::cos(a);
    let across = if a == PI { 0.0 } else { l*trig::sin(a) };
    let radius = sqrt(along*along+across*across);
    var aim = bend;
    if radius > 0 { aim = dir*((along/radius) as f32) + bend*((across/radius) as f32); }
    // Set both the bend plane and the link direction from scratch. Reusing
    // a previous swing would accumulate twist when seeking in reverse.
    let axis = if limits.reverse { v(-1,0,0) } else { v(1,0,0) };
    let plane = rig::swing(axis,normal,dir);
    let reference = rotate(plane,down);
    let turn = trig::atan2(dot(normal,cross(reference,aim)),dot(reference,aim));
    s.joints[mid].delta.rotation = spin(axis,angle);
    rig::orient(s,base,mul(spin(normal,turn),plane));
    rig::orient(s,tip,orientation);
    let error = distance(s.joints[tip].world.translation,goal);
    Reach { "",error,angle,error > 1e-5*(u+l) }
}

// Muscle driving one local hinge. Strength caps both flexor and extensor
// torque in N m. Load is a point mass at a fixed radius from the joint.
struct Motor {
    strength: f32 = 2.4,
    inertia: f32 = 0.018, // kg m^2 before the point load
    stiffness: f32 = 16, // N m / rad
    damping: f32 = 0.72, // active N m s / rad
    friction: f32 = 0.04, // passive N m s / rad
    load: f32 = 0, // kg
    lever: f32 = 0.18, // m
    gravity: f32 = 9.81, // m / s^2
    offset: f32 = 0, // angle from downward vertical at bind
    min_angle: f32 = -3.14159265,
    max_angle: f32 = 3.14159265,
}

// Signed angular impulse about the hinge, in N m s, at an exact second.
struct Impact { time: f32, impulse: f32 }

// Project a linear impulse (N s) at a point relative to the hinge (m).
// Supply axis, arm and impulse in the same frame.
fn hit(time: f32, axis: float3, arm: float3, impulse: float3) -> Impact {
    if !mesh_positive(length_sq(axis)) { return Impact { time,NAN }; }
    Impact { time,dot(normalize(axis),cross(arm,impulse)) }
}

// Diagnostics at a seek. Activation is commanded effort as a fraction of
// available strength. Use it to drive muscle bulge or a corrective morph.
struct Sample {
    message: const u8[:] = "",
    angle: f32 = 0,
    velocity: f32 = 0, // rad/s
    target: f32 = 0,
    torque: f32 = 0, // signed muscle torque
    activation: f32 = 0,
    saturated: bool = false,
    stopped: bool = false,
    inertia: f32 = 0, // includes the load
    gravity_torque: f32 = 0,
}

fn validate(m: Motor, time: f32, keys: const Key<f32>[:], impacts: const Impact[:]) -> const u8[:] {
    if !(time >= 0 && time <= 60) { return "motor seek must be between zero and sixty seconds"; }
    if !mesh_positive(m.inertia) || !is_finite(m.offset) || abs(m.offset) > 6.283186 ||
       !(m.min_angle >= -3.141593 && m.min_angle <= m.max_angle && m.max_angle <= 3.141593) {
        return "invalid motor inertia, offset or stops";
    }
    for k in [m.strength,m.stiffness,m.damping,m.friction,m.load,m.lever,m.gravity] {
        if !is_finite(k) || k < 0 { return "invalid motor coefficient or load"; }
    }
    if keys.len < 1 || keys.len > 1024 || impacts.len > 256 {
        return "expected 1 to 1024 motor targets and at most 256 impacts";
    }
    var last: f32 = -1;
    for key in keys {
        if !(key.time >= 0 && key.time <= 60 && key.time > last) || !(abs(key.value) <= 6.283186) {
            return "motor targets need angles within one turn and increasing times in [0,60]";
        }
        last = key.time;
    }
    last = -1;
    for hit in impacts {
        if !(hit.time >= 0 && hit.time <= 60 && hit.time >= last) || !is_finite(hit.impulse) {
            return "motor impacts need finite impulses and ordered times in [0,60]";
        }
        last = hit.time;
    }
    ""
}

// Seek the hinge from rest at the first key. Integrate on a fixed 240 Hz
// grid, splitting at targets, impacts and the requested time. No cached
// frame or host clock is involved.
fn sample(m: Motor, time: f32, keys: const Key<f32>[:], impacts: const Impact[:] = []) -> Sample {
    let error = validate(m,time,keys,impacts);
    if error != "" { return Sample { error }; }
    let moment = (m.load as f64)*m.lever;
    let inertia = m.inertia+moment*m.lever;
    let gravity = moment*m.gravity;
    // The muscle is implicit. Gravity is explicit, so limit its fastest
    // small-angle frequency to half a radian of phase per time step.
    if !mesh_positive(inertia as f32) || !is_finite(gravity as f32) || gravity > 120*120*inertia {
        return Sample { "load outside the motor integration range" };
    }
    let low = m.min_angle as f64;
    let high = m.max_angle as f64;
    let cap = m.strength as f64;
    var angle = clamp(keys[0].value as f64,low,high);
    var speed: f64 = 0;
    var now: f32 = 0;
    var tick: i64 = 1;
    var key: i64 = 0;
    var event: i64 = 0;
    while true {
        // Sum coincident hits before applying a stop so their order
        // cannot change the reaction at a locked or resting joint.
        var impulse: f64 = 0;
        while event < impacts.len && impacts[event].time == now {
            impulse += impacts[event].impulse;
            event += 1;
        }
        speed += impulse/inertia;
        if angle <= low && speed < 0 || angle >= high && speed > 0 { speed = 0; }
        if !is_finite(speed as f32) { return Sample { "motor velocity out of range" }; }
        if now == time { break; }
        let edge = (tick as f32)/240;
        var next = min(edge,time);
        if event < impacts.len { next = min(next,impacts[event].time); }
        if key+1 < keys.len && keys[key+1].time == now { key += 1; }
        if key+1 < keys.len { next = min(next,keys[key+1].time); }
        if next == edge { tick += 1; }
        let dt = (next as f64)-now;
        let goal = track(now,keys[key..min(key+2,keys.len)]);
        // Solve I*dv = dt*(gravity + muscle) with the spring and damper
        // evaluated at the end of the step, then enforce the torque cap.
        // Passive drag continues to dissipate energy even when the
        // muscle has no spare torque to brake an overloaded limb.
        let effective = inertia+dt*m.friction;
        let free = (speed*inertia-dt*gravity*trig::sin(angle+m.offset))/effective;
        let drag = m.damping+dt*m.stiffness;
        let effort = (m.stiffness*(goal-angle)-drag*free)/(1+drag*dt/effective);
        speed = free+clamp(effort,-cap,cap)*dt/effective;
        angle = clamp(angle+dt*speed,low,high);
        now = next;
    }
    let goal = track(time,keys);
    let effort = m.stiffness*(goal-angle)-m.damping*speed;
    let torque = clamp(effort,-cap,cap);
    let activation = if cap > 0 { abs(torque)/cap } else { 0.0 };
    return Sample {
        angle:angle as f32, velocity:speed as f32, target:goal,
        torque:torque as f32, activation:activation as f32,
        saturated:abs(effort) > cap, stopped:angle == low || angle == high,
        inertia:inertia as f32, gravity_torque:(-gravity*trig::sin(angle+m.offset)) as f32,
    };
}

// Apply one local hinge relative to bind. Re-evaluate the chain so later
// reaches and rigid attachments see this sample immediately.
fn drive(s: rig::Skeleton&, joint: i32, axis: float3, m: Motor, time: f32,
         keys: const Key<f32>[:], impacts: const Impact[:] = []) -> Sample {
    if joint < 0 || joint >= s.joints.len || !mesh_positive(length_sq(axis)) {
        return Sample { "invalid motor joint or axis" };
    }
    let result = sample(m,time,keys,impacts);
    if result.message == "" {
        s.joints[joint].delta.rotation = spin(normalize(axis),result.angle);
        rig::evaluate(s);
    }
    result
}
