// Angular clearance for spherical probes rigidly attached to a joint.
namespace body;
import .rig;

// World-space centre and radius in metres. A zero radius is a point.
struct Ball { center: float3, radius: f32 }
struct Clearance {
    message: const u8[:] = "",
    angle: f32 = 0,
    limited: bool = false,
}
struct Blocked { begin: f64, end: f64 }

fn valid_ball(b: Ball) -> bool {
    mesh_finite(b.center) && is_finite(b.radius) && b.radius >= 0
}

fn guard_point(p: float3) -> double3 { double3 { p.x,p.y,p.z } }

fn guard_finite(s: const rig::Skeleton&) -> bool {
    for &j in s.joints {
        if !mesh_finite(j.world.translation) || !mesh_positive(length_sq(j.world.rotation)) ||
           !mesh_positive(length_sq(j.real)) || !is_finite(length_sq(j.dual)) { return false; }
    }
    true
}

// Evaluate pending parent changes on a scratch copy. Even the cached
// world poses must survive a failed or unnecessary correction unchanged.
fn guard_pose(out: rig::Skeleton&, s: const rig::Skeleton&) -> bool {
    for &j,i in s.joints {
        if j.parent < -1 || j.parent >= i { return false; }
        for p in [j.bind,j.delta,j.inverse_bind] {
            if !mesh_finite(p.translation) || !mesh_positive(length_sq(p.rotation)) { return false; }
        }
        out.joints.push(j);
    }
    rig::evaluate(out);
    guard_finite(out)
}

// Find the smallest nonnegative turn around a world axis to avoid a
// spherical obstacle. Touching is allowed. If max_turn radians cannot
// clear every probe, limited=true and the skeleton stays unchanged.
fn avoid(s: rig::Skeleton&, joint: i32, axis: float3, max_turn: f32,
         probes: const Ball[:], obstacle: Ball) -> Clearance {
    if joint < 0 || joint >= s.joints.len || !mesh_finite(axis) || axis == float3_0 ||
       !is_finite(max_turn) || max_turn < 0 {
        return Clearance { "invalid obstacle joint, world axis or turn limit" };
    }
    if probes.len == 0 || !valid_ball(obstacle) { return Clearance { "expected probes and a valid obstacle" }; }
    for p in probes {
        if !valid_ball(p) { return Clearance { "invalid obstacle probe" }; }
    }
    var posed = rig::Skeleton {};
    if !guard_pose(posed,s) { return Clearance { "invalid obstacle skeleton" }; }
    let at_joint = posed.joints[joint].world;
    let pivot = guard_point(at_joint.translation);
    let n = normalize(guard_point(axis));
    let center = guard_point(obstacle.center);
    let b = cross(n,center-pivot);
    let rb = length(b);
    let blocked = Clearance { limited:true };
    var clear = true;
    for p in probes {
        let point = guard_point(p.center);
        let r = (p.radius as f64)+obstacle.radius;
        // Keep contact stable when the next call recomputes probes using
        // float joint transforms. Never absorb more than 1e-5 of a radius.
        let scale = max(max(length(point),length(center)),max(length(pivot),r));
        if length(point-center)+min(3e-7*scale,1e-5*r) < r { clear = false; break; }
    }
    if clear { return Clearance {}; }
    if max_turn == 0 { return blocked; }
    var arcs: Blocked[>..] = [];
    for p in probes {
        let point = guard_point(p.center);
        let a = cross(n,point-pivot);
        let ra = length(a);
        let r = (p.radius as f64)+obstacle.radius;
        let z = dot(n,point-center);
        // Project both centres to the plane perpendicular to the axis.
        // Over a rotation the squared distance ranges from near2 to far2.
        let near2 = z*z+(ra-rb)*(ra-rb);
        let far2 = z*z+(ra+rb)*(ra+rb);
        if r*r <= near2*(1+1e-14) { continue; }
        if r*r > far2*(1+1e-14) { return blocked; }
        let phase = trig::atan2(dot(n,cross(a,b)),dot(a,b));
        let width = 2*trig::atan2(sqrt(r*r-near2),sqrt(max(0.0,far2-r*r)));
        // Open intervals include the interior of a contact only. With
        // phase in [-pi,pi] these two copies span a full revolution.
        arcs.push(Blocked { phase-width,phase+width });
        arcs.push(Blocked { phase-width+TAU,phase+width+TAU });
    }
    stable_sort(arcs[..]) { a,b => a.begin < b.begin }
    var turn: f64 = 0;
    for arc in arcs {
        // Endpoints belong to the allowed set, including an isolated
        // tangent where two independently computed arcs meet.
        if arc.begin >= turn-1e-14*turn { break; }
        turn = max(turn,arc.end);
    }
    let angle = turn as f32;
    if angle <= 0 || angle > max_turn || turn >= TAU { return blocked; }
    let spin_axis = v(n.x as f32,n.y as f32,n.z as f32);
    let world = mul(spin(spin_axis,angle),at_joint.rotation);
    rig::orient(posed,joint,world);
    if !guard_finite(posed) { return Clearance { "obstacle correction exceeds the pose range" }; }
    for &j,i in s.joints { j = posed.joints[i]; }
    Clearance { angle:angle }
}
