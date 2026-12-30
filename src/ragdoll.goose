namespace rigid;
import .rigid;
import .rig;

// The local frame is measured from the animated joint to the centre
// of mass. Store it once and use its inverse to drive the visible rig.
struct Binding { body: i64, joint: i32, local: rig::Pose = rig::Pose {} }

fn inverse(p: rig::Pose) -> rig::Pose {
    let q = conjugate(p.rotation);
    rig::Pose { rotate(q,-p.translation),q }
}

fn rigid_pose(p: rig::Pose) -> bool {
    finite3(p.translation) && abs(length_sq(p.rotation)-1) < 0.00001
}

fn anchor(body: const Body&, point: float3, frame: floatq) -> Anchor {
    let inv = conjugate(normalize(body.rotation));
    Anchor { rotate(inv,point-body.position),normalize(mul(inv,frame)) }
}

// Author one world pivot in the release pose. The two local frames
// coincide at the pivot, so the signed hinge angle starts at zero.
fn connect(bodies: const Body[:], kind: Kind, a: i64, b: i64, point: float3,
           axis: float3 = float3 { 0,0,1 }, lower: f32 = -HALF_TURN, upper: f32 = HALF_TURN,
           damping: f32 = 0, collide: bool = false) -> Joint, bool {
    var j = Joint { kind,a,b,Anchor {},Anchor {},lower,upper,damping,collide };
    if !valid_joint(j,bodies.len) || !positive(length_sq(axis)) || !finite3(point) ||
       !positive(length_sq(bodies[a].rotation)) || !positive(length_sq(bodies[b].rotation)) ||
       (bodies[a].mass == 0 && bodies[b].mass == 0) { return j,false; }
    let z = normalize(axis);
    // Project a well-separated hint. Subtraction of nearly parallel
    // vectors can tilt the axis even after normalizing the frame.
    let hint = if abs(z.x) > 0.999 { v(0,1,0) } else { v(1,0,0) };
    let x = rig::perpendicular(z,hint);
    let frame = normalize(quat_cast([x,cross(z,x),z]));
    j.local_a = anchor(bodies[a],point,frame);
    j.local_b = anchor(bodies[b],point,frame);
    return j,valid_joint(j,bodies.len);
}

fn mapped(bindings: const Binding[:], bodies: const Body[:], count: i64) -> bool {
    for pair,i in bindings {
        if pair.body < 0 || pair.body >= bodies.len || pair.joint < 0 || pair.joint >= count ||
           !rigid_pose(pair.local) || !positive(bodies[pair.body].mass) { return false; }
        for previous in bindings[..i] {
            if previous.body == pair.body || previous.joint == pair.joint { return false; }
        }
    }
    true
}

fn skeleton_ok(s: const rig::Skeleton&) -> bool {
    for &j,i in s.joints {
        if j.parent < -1 || j.parent >= i || !rigid_pose(j.bind) || !rigid_pose(j.inverse_bind) ||
           !rigid_pose(j.world) || !rigid_pose(j.delta) { return false; }
    }
    true
}

// Supply evaluated skeletons in the same model frame a positive time
// apart. Measure velocity at the body centre, including the lever arm.
fn launch(bodies: Body[:], bindings: const Binding[:], previous: const rig::Skeleton&,
          current: const rig::Skeleton&, seconds: f32) -> bool {
    if !positive(seconds) || previous.joints.len != current.joints.len ||
       !mapped(bindings,bodies,current.joints.len) || !skeleton_ok(previous) || !skeleton_ok(current) {
        return false;
    }
    for &j,i in current.joints {
        if previous.joints[i].parent != j.parent || previous.joints[i].bind != j.bind { return false; }
    }
    var release: Pose[>..] = [];
    for pair in bindings {
        let a = rig::combine(previous.joints[pair.joint].world,pair.local);
        let b = rig::combine(current.joints[pair.joint].world,pair.local);
        let v0 = (b.translation-a.translation)/seconds;
        let omega = rotation_vector(mul(b.rotation,conjugate(a.rotation)))/seconds;
        if !rigid_pose(a) || !rigid_pose(b) || !finite3(v0) || !finite3(omega) { return false; }
        release.push(Pose { b.translation,b.rotation,v0,omega });
    }
    for pair,i in bindings {
        let p = release[i];
        var b .= bodies[pair.body];
        b.position = p.position;
        b.rotation = p.rotation;
        b.velocity = p.velocity;
        b.angular_velocity = p.angular_velocity;
    }
    true
}

// Start each frame with the desired animation. Convert the physics pose
// into independent local deltas first, then blend once down the hierarchy.
// Unmapped descendants retain authored local transforms.
fn puppet(out: rig::Skeleton&, s: const State&, bindings: const Binding[:], weight: f32 = 1) -> bool {
    let count = out.joints.len;
    if !s.ready || !(weight >= 0 && weight <= 1) || !mapped(bindings,s.source[..],count) ||
       !skeleton_ok(out) { return false; }
    if weight == 0 { return true; }
    var owners: i64[>..] = [];
    owners.resize(count,-1);
    for pair,i in bindings { owners[pair.joint] = i; }
    var worlds: rig::Pose[>..] = [];
    var deltas: rig::Pose[>..] = [];
    for &j,i in out.joints {
        let parent = if j.parent < 0 { rig::Pose {} } else { worlds[j.parent] };
        let index = owners[i];
        var delta = j.delta;
        if index >= 0 {
            let pair = bindings[index];
            let p = pose(s,pair.body);
            let world = rig::combine(rig::Pose { p.position,p.rotation },inverse(pair.local));
            let local = rig::combine(inverse(parent),world);
            delta = rig::combine(inverse(j.bind),local);
            worlds.push(world);
        } else {
            worlds.push(rig::combine(parent,rig::combine(j.bind,delta)));
        }
        let mixed = if index < 0 || weight == 1 { delta } else { rig::interpolate(j.delta,delta,weight) };
        if !rigid_pose(mixed) || !rigid_pose(worlds[i]) { return false; }
        deltas.push(mixed);
    }
    for d,i in deltas { out.joints[i].delta = d; }
    rig::evaluate(out);
    true
}
