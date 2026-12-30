// An anchor is a local coordinate frame. The hinge turns about +Z.
// Rotating frame B about A's +Z increases the reported angle.
namespace rigid;
import .world;

const HALF_TURN: f32 = 3.14159265359;
enum Kind { Ball, Hinge, Fixed }
struct Anchor { offset: float3 = float3_0, frame: floatq = floatq_identity }
struct Joint {
    kind: Kind,
    a: i64,
    b: i64,
    local_a: Anchor = Anchor {},
    local_b: Anchor = Anchor {},
    lower: f32 = -HALF_TURN,
    upper: f32 = HALF_TURN,
    damping: f32 = 0, // inverse seconds on free angular axes
    collide: bool = false,
}
struct Error {
    gap: f32 = 0,     // separation of the two anchor points
    axis: f32 = 0,    // locked rotation error in radians
    angle: f32 = 0,   // hinge displacement
    limit: f32 = 0,   // absolute angle outside the stop interval
}

fn valid_anchor(a: Anchor) -> bool {
    is_finite(length_sq(a.offset)) && abs(length_sq(a.frame)-1) < 0.00001
}

fn valid_joint(j: const Joint&, count: i64) -> bool {
    j.a >= 0 && j.a < count && j.b >= 0 && j.b < count && j.a != j.b &&
    valid_anchor(j.local_a) && valid_anchor(j.local_b) &&
    j.lower >= -HALF_TURN && j.upper <= HALF_TURN && j.lower <= j.upper &&
    (j.kind == Kind.Hinge || (j.lower == -HALF_TURN && j.upper == HALF_TURN)) &&
    is_finite(j.damping) && j.damping >= 0 && (j.kind != Kind.Fixed || j.damping == 0)
}

fn rotation_vector(var q: floatq) -> float3 {
    if q.w < 0 { q = -q; }
    let xyz = v(q.x,q.y,q.z);
    let s = length(xyz);
    if s < 1e-7 { return xyz*2; }
    xyz*(2*trig::atan2(s,q.w)/s)
}

// Factor the relative orientation into swing and twist. Measure twist
// on the branch centred on the stop interval, even across a half turn.
fn alignment(j: const Joint&, qa: floatq, qb: floatq) -> float3, f32 {
    if j.kind == Kind.Ball { return float3_0,0; }
    var q = normalize(mul(conjugate(qa),qb));
    if j.kind == Kind.Fixed { return rotation_vector(q),0; }
    if q.w < 0 { q = -q; }
    let raw = floatq { 0,0,q.z,q.w };
    if length_sq(raw) < 1e-14 { return rotation_vector(q),0; }
    let swing = mul(q,conjugate(normalize(raw)));
    var twist = 2*trig::atan2(q.z,q.w);
    let middle = (j.lower+j.upper)*0.5;
    if twist-middle > HALF_TURN { twist -= 2*HALF_TURN; }
    if twist-middle < -HALF_TURN { twist += 2*HALF_TURN; }
    return rotation_vector(swing),twist;
}
