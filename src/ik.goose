// Positional inverse kinematics. Stored chain order is tip-to-root so a
// reverse sweep can move the endpoint without reevaluating every descendant.
namespace ik;
import .rig;

// The delta is swing * twist. All angles are radians relative to bind.
// A zero cone is a hinge. Set min_twist == max_twist to lock that angle.
struct Limit {
    joint: i32,
    axis: float3,
    min_twist: f32 = -3.14159265,
    max_twist: f32 = 3.14159265,
    swing: f32 = 0.0,
}

enum Status { Invalid, Reached, Constrained }
struct Result {
    status: Status = Status.Invalid,
    residual: f32 = 0.0,
    iterations: i64 = 0,
}

struct Link {
    id: i32,
    offset: float3,      // this joint to its child in this joint's coordinates
    size: f32,
    remaining: f32,      // maximum reach of all following links
    inner: f32,          // minimum reach of all following links
    limit: Limit = Limit { -1, float3_0 },
    frame: rig::Pose = rig::Pose {},
    turn: floatq = floatq_identity,
    best: floatq = floatq_identity,
}

// Choose the nearer endpoint on the circle, including the wrap at +/-pi.
fn twist(l: Limit, angle: f32) -> floatq {
    if angle >= l.min_twist && angle <= l.max_twist { return spin(l.axis,angle); }
    let left = trig::cos(angle - l.min_twist);
    let right = trig::cos(angle - l.max_twist);
    spin(l.axis, if left >= right { l.min_twist } else { l.max_twist })
}

fn project_turn(l: Limit, var q: floatq) -> floatq {
    if l.joint < 0 { return q; }
    if q.w < 0.0 { q = -q; }
    let along = dot(v(q.x,q.y,q.z),l.axis);
    let a = l.axis * along;
    let raw = floatq { a.x,a.y,a.z,q.w };
    // At a half turn perpendicular to the joint axis, twist is arbitrary.
    let singular = length_sq(raw) < 1e-14;
    let angle = if singular { 0.0 } else { 2.0*trig::atan2(along,q.w) };
    let bounded = twist(l,angle);
    if l.swing == 0.0 { return bounded; }
    let swing = if singular { q } else { mul(q,conjugate(normalize(raw))) };
    let axis = v(swing.x,swing.y,swing.z);
    let magnitude = length(axis);
    if magnitude > 0.0 && 2.0*trig::atan2(magnitude,swing.w) > l.swing {
        return normalize(mul(spin(axis/magnitude,l.swing),bounded));
    }
    normalize(mul(swing,bounded))
}

// Aim each link into the chosen half-plane. The triangle inequality gives
// a feasible interval for the remaining radius. Seed from this bent pose
// even when a straight chain points exactly at an interior target.
fn seed(link: Link, goal: float3, bend: float3) -> floatq {
    let move = goal - link.frame.translation;
    let d = length(move);
    let dir = mesh_unit(move,bend);
    var aim = dir;
    let u = link.size;
    let rest = link.remaining;
    if d > 1e-7*u && d < u+rest && rest > 0.0 {
        let low = max(link.inner,abs(d-u));
        let high = min(rest,d+u);
        let r = if high >= rest { rest } else { (high + min(low,high))*0.5 };
        let x = clamp(0.5*(d+(u-r)*(u+r)/d),-u,u);
        let y = sqrt(max(0.0,(u-x)*(u+x)));
        aim = (dir*x + rig::perpendicular(dir,bend)*y) / u;
    }
    let local = conjugate(link.frame.rotation);
    project_turn(link.limit,rig::swing(link.offset,rotate(local,aim),rotate(local,cross(dir,bend))))
}

fn forward(s: const rig::Skeleton&, links: Link[:], base: rig::Pose,
           target: float3, bend: float3, initialize: bool) -> float3 {
    var p = base;
    for k in links.len {
        let i = links.len - 1 - k;
        let j = s.joints[links[i].id];
        links[i].frame = rig::Pose { p.translation, normalize(mul(p.rotation,j.bind.rotation)) };
        if initialize { links[i].turn = seed(links[i],target,bend); }
        p.rotation = normalize(mul(p.rotation,normalize(mul(j.bind.rotation,links[i].turn))));
        p.translation += rotate(p.rotation,links[i].offset);
    }
    p.translation
}

fn step(links: Link[:], var end: float3, target: float3, bend: float3) -> bool {
    var changed = false;
    for &link in links {
        let f = link.frame;
        let inv = conjugate(f.rotation);
        let a = rotate(inv,end-f.translation);
        let b = rotate(inv,target-f.translation);
        if length_sq(a) < 1e-18 || length_sq(b) < 1e-18 { continue; }
        let l = link.limit;
        let prev = link.turn;
        var turn = prev;
        if l.joint >= 0 && l.swing == 0.0 {
            // Solve directly on the hinge plane. Projecting an unconstrained
            // 3D correction onto twist loses the true minimum for a hinge.
            let axis = l.axis;
            let source = rotate(conjugate(prev),a);
            let u = source - axis*dot(axis,source);
            let v0 = b - axis*dot(axis,b);
            if length_sq(u) < 1e-18 || length_sq(v0) < 1e-18 { continue; }
            turn = twist(l,trig::atan2(dot(axis,cross(u,v0)),dot(u,v0)));
        } else {
            let correction = rig::swing(a,b,cross(mesh_unit(a,v(1,0,0)),rotate(inv,bend)));
            turn = project_turn(l,normalize(mul(correction,prev)));
        }
        let moved = rotate(mul(turn,conjugate(prev)),a);
        if length_sq(moved-b) < length_sq(a-b) {
            changed = true;
            link.turn = turn;
            end = f.translation + rotate(f.rotation,moved);
        }
    }
    changed
}

fn valid_limit(l: Limit) -> bool {
    mesh_positive(length_sq(l.axis)) && is_finite(l.min_twist) && is_finite(l.max_twist) &&
    is_finite(l.swing) && l.min_twist >= -3.14159275 && l.max_twist <= 3.14159275 &&
    l.min_twist <= l.max_twist && l.swing >= 0.0 && l.swing <= 3.14159275
}

// Solve rotations in [root, tip), preserving translations and the tip's
// local orientation. The pole is a point in skeleton space. Always start
// from bind rotations on the affected joints for seekable animation.
fn solve(s: rig::Skeleton&, root: i32, tip: i32, target: float3, pole: float3,
         limits: const Limit[:] = [], tolerance: f32 = 0.00001,
         iterations: i64 = 96) -> Result {
    if root < 0 || tip <= root || tip >= s.joints.len || !mesh_finite(target) ||
       !mesh_finite(pole) || !mesh_positive(tolerance) || iterations < 1 || iterations > 1024 {
        return Result {};
    }
    for &j,i in s.joints {
        if j.parent < -1 || j.parent >= i || !mesh_finite(j.bind.translation) ||
           !mesh_positive(length_sq(j.bind.rotation)) || !mesh_finite(j.delta.translation) ||
           !mesh_positive(length_sq(j.delta.rotation)) { return Result {}; }
    }
    var links: Link[>..] = [];
    var ids: i64[>..] = [];
    ids.resize(s.joints.len,-1);
    var id = tip;
    var total: f32 = 0;
    var longest: f32 = 0;
    while id > root {
        let child = s.joints[id];
        id = child.parent;
        if id < root { return Result {}; }
        let offset = rig::combine(child.bind,child.delta).translation;
        let size = length(offset);
        if !is_finite(size) || size < 1e-7 { return Result {}; }
        ids[id] = links.len;
        links.push(Link { id,offset,size,total,max(0.0,2.0*longest-total) });
        total += size;
        longest = max(longest,size);
    }
    for l in limits {
        if !valid_limit(l) || l.joint < 0 || l.joint >= ids.len { return Result {}; }
        let i = ids[l.joint];
        if i < 0 || links[i].limit.joint >= 0 { return Result {}; }
        links[i].limit = l;
        links[i].limit.axis = normalize(l.axis);
    }

    var ancestors: i32[>..] = [];
    var parent = s.joints[root].parent;
    while parent >= 0 {
        ancestors.push(parent);
        parent = s.joints[parent].parent;
    }
    var base = rig::Pose {};
    for k in ancestors.len {
        let j = s.joints[ancestors[ancestors.len-1-k]];
        base = rig::combine(base,rig::combine(j.bind,j.delta));
    }
    let start = s.joints[root];
    base.translation += rotate(base.rotation,rig::combine(start.bind,start.delta).translation);
    let reach = length(target-base.translation);
    if !is_finite(reach) || !is_finite(total*total) || !is_finite(length_sq(pole-base.translation)) {
        return Result {};
    }
    let bend = mesh_unit(pole-base.translation,v(0,1,0));
    var result = Result { Status.Constrained, 3.4028234e38, 0 };
    // Try the preferred bend first. The opposite seed can escape a hinge
    // stopped at its lower limit when the bend hint is incompatible.
    for side in 2 {
        let hint = if side == 0 { bend } else { -bend };
        var end = forward(s,links[..],base,target,hint,true);
        let budget = if side == 0 { (iterations+1)/2 } else { iterations-result.iterations };
        for sweep in budget {
            let changed = step(links[..],end,target,hint);
            result.iterations++;
            end = forward(s,links[..],base,target,hint,false);
            let error = distance(end,target);
            if !is_finite(error) { return Result {}; }
            if error < result.residual {
                result.residual = error;
                for &link in links { link.best = link.turn; }
            }
            if error <= tolerance {
                result.status = Status.Reached;
                break;
            }
            if !changed { break; }
        }
        if result.status == Status.Reached { break; }
    }
    for &link in links { s.joints[link.id].delta.rotation = link.best; }
    rig::evaluate(s);
    result.residual = distance(s.joints[tip].world.translation,target);
    result.status = if result.residual <= tolerance { Status.Reached } else { Status.Constrained };
    result
}
