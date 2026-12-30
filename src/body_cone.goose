// Limit an already animated or retargeted ball joint in its bind frame.
namespace body;
import .rig;

// The local axis points down a measured biped's limb by default.
// Angles in radians. A full half-turn in either direction is unrestricted.
struct Cone {
    axis: float3 = float3 { 0,-1,0 },
    max_swing: f32 = 3.14159265,
    min_twist: f32 = -3.14159265,
    max_twist: f32 = 3.14159265,
}

// Applied angles and limit flags. A nonempty message reports failure.
struct ConeResult {
    message: const u8[:] = "",
    swing: f32 = 0, // applied angular distance from the bind axis
    twist: f32 = 0, // applied right-handed turn around the local axis
    limited: bool = false,
    swing_limited: bool = false,
    twist_limited: bool = false,
    singular: bool = false, // opposite axes have no unique twist
}

// Fix the sign at a half turn by the largest vector component. Tiny
// roundoff in a nominally zero component must not reverse the bend.
fn cone_negative(p: double3) -> bool {
    if abs(p.x) >= abs(p.y) && abs(p.x) >= abs(p.z) { return p.x < 0; }
    if abs(p.y) >= abs(p.z) { p.y < 0 } else { p.z < 0 }
}

// Choose the same sign on input and output. A locked half-turn twist
// on an oblique axis can round just below zero in the final product.
fn cone_canonical(q: floatq) -> floatq {
    let flip = q.w < 0 || q.w == 0 && cone_negative(double3 { q.x,q.y,q.z });
    if flip { -q } else { q }
}

fn cone_rotation(axis: double3, angle: f64) -> doubleq {
    let v0 = axis*trig::sin(angle*0.5);
    doubleq { v0.x,v0.y,v0.z,trig::cos(angle*0.5) }
}

fn cone_distance(a: f64, b: f64) -> f64 {
    let d = abs(a-b);
    min(d,2*PI-d)
}

fn cone_pose(p: rig::Pose) -> bool {
    mesh_finite(p.translation) && abs(length_sq(p.rotation)-1) <= 0.0001
}

// Evaluate once in scratch space. A bad later joint or overflowing world
// position must leave every local delta and cached pose unchanged.
fn cone_apply(s: rig::Skeleton&, joint: i32, q: floatq) -> bool {
    var posed = rig::Skeleton {};
    posed.joints.append(s.joints);
    posed.joints[joint].delta.rotation = q;
    for &j,i in posed.joints {
        if j.parent < -1 || j.parent >= i || !cone_pose(j.bind) ||
           !cone_pose(j.inverse_bind) || !cone_pose(j.delta) { return false; }
    }
    rig::evaluate(posed);
    for &j in posed.joints {
        let d = j.dual;
        if !cone_pose(j.world) || !mesh_positive(length_sq(j.real)) ||
           !mesh_finite(v(d.x,d.y,d.z)) || !is_finite(d.w) { return false; }
    }
    for &j,i in posed.joints { s.joints[i] = j; }
    true
}

// Cap swing and signed twist independently after animation or retargeting.
// On success refresh the rig's world poses and preserve every translation.
// Invalid input returns a message without changing the skeleton.
fn constrain(s: rig::Skeleton&, joint: i32, limits: Cone) -> ConeResult {
    if joint < 0 || joint >= s.joints.len { return ConeResult { "invalid cone joint" }; }
    let half: f32 = 3.14159265;
    if !(limits.max_swing >= 0 && limits.max_swing <= half &&
         limits.min_twist >= -half && limits.min_twist <= limits.max_twist && limits.max_twist <= half) {
        return ConeResult { "invalid swing cone or twist interval" };
    }
    let a = limits.axis;
    let u = double3 { a.x,a.y,a.z };
    let original = cone_canonical(s.joints[joint].delta.rotation);
    let raw = doubleq { original.x,original.y,original.z,original.w };
    if !mesh_finite(a) || length_sq(u) == 0 { return ConeResult { "invalid cone axis" }; }
    let norm = length_sq(raw);
    if !is_finite(norm) || norm <= 0 { return ConeResult { "invalid cone rotation" }; }
    let axis = normalize(u);
    // If normalization changes the stored float, measure that rotation
    // on the first pass too. Near a half turn one ulp can change twist.
    let unit = raw/sqrt(norm);
    let stored = if abs(norm-1) <= 2.5e-7 { raw }
                 else { doubleq { unit.x as f32,unit.y as f32,unit.z as f32,unit.w as f32 } };
    let q = normalize(stored);

    // q = swing * twist. Projecting the vector part onto the axis gives
    // the twist scaled by cos(swing/2). Double precision preserves the
    // bend direction near a half turn and handles arbitrary axis scales.
    let p = double3 { q.x,q.y,q.z };
    let along = dot(p,axis);
    let radius = sqrt(q.w*q.w+along*along);
    let singular = radius <= 2.5e-7;
    let lo = clamp(limits.min_twist as f64,-PI,PI);
    let hi = clamp(limits.max_twist as f64,-PI,PI);
    let swing = 2*trig::atan2(length(p-axis*along),radius);
    // At opposite axes, choose the permitted twist closest to zero and
    // factor it out of the half turn to preserve the original orientation.
    let twist = if singular { clamp(0.0,lo,hi) }
                else if q.w <= abs(along)*6e-8 { PI }
                else { 2*trig::atan2(along,q.w) };
    let bounded = if twist >= lo && twist <= hi { twist }
                  else if cone_distance(twist,lo) <= cone_distance(twist,hi) { lo }
                  else { hi };
    let angle = min(swing,limits.max_swing as f64);
    // A clamped quaternion rounded to float32 may sit a few ulps outside
    // its boundary. Don't drift when applying the same constraint again.
    let swing_limited = swing-angle > 2.5e-7;
    // With nearly opposite axes, cancellation in dot(p,axis) can turn
    // half an ulp on an oblique axis into a large apparent twist. Scale
    // the comparison by cos(swing/2) and include the dot rounding bound.
    let scale = abs(p.x*axis.x)+abs(p.y*axis.y)+abs(p.z*axis.z);
    let twist_limited = cone_distance(twist,bounded)*radius > 2.5e-7*radius+1.25e-7*scale;
    let limited = swing_limited || twist_limited;
    var result = stored;
    if limited {
        let bend = mul(q,conjugate(cone_rotation(axis,twist)));
        let v0 = double3 { bend.x,bend.y,bend.z };
        var dir = v0-axis*dot(v0,axis);
        if singular && cone_negative(dir) { dir = -dir; }
        let turn = if length_sq(dir) == 0 { doubleq_identity }
                   else { cone_rotation(normalize(dir),angle) };
        result = mul(turn,cone_rotation(axis,bounded));
    }
    let rotation = floatq { result.x as f32,result.y as f32,result.z as f32,result.w as f32 };
    if !cone_apply(s,joint,cone_canonical(rotation)) { return ConeResult { "invalid skeleton or cone pose out of range" }; }
    ConeResult { "",angle as f32,bounded as f32,limited,swing_limited,twist_limited,singular }
}
