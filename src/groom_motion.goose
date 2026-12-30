// Capture owner frames, never the whole deforming scalp. Joint-bound
// guides share one frame per joint and sample. A triangle pin stores its
// own changing tangent and normal.
namespace groom;
import .groom;
import .garment_contact;

struct Root {
    joint: i32,
    pin: rig::SurfacePin,
    face: int3,
    channel: i64,
    origin: float3,
    local: rig::Pose, // root offset in the owner and inverse bind rotation
}
root struct Motion {
    roots: Root[>..] = [],
    colliders: garment::Collider[>..] = [],
    joints: i64 = 0,
    pins: i64 = 0,
    times: f32[>..] = [],
    frames: rig::Pose[>..] = [],
    source: u64 = 0,
}

fn rigid_frame(p: rig::Pose) -> bool {
    mesh_finite(p.translation) && abs(length_sq(p.rotation)-1) < 0.00001
}

fn rest(s: const State&, index: i64, owner: rig::Pose) -> rig::Pose {
    let point = s.knots[s.guides[index].first].rest;
    rig::Pose { garment::local_point(owner,point),conjugate(owner.rotation) }
}

// Append one binding in guide order, before recording the first key.
fn attach(m: Motion&, s: const State&, r: const rig::Skeleton&, joint: i32) -> bool {
    if m.roots.len >= s.guides.len || m.times.len != 0 || joint < 0 || joint >= r.joints.len { return false; }
    let frame = r.joints[joint].world;
    if !rigid_frame(frame) { return false; }
    let local = rest(s,m.roots.len,frame);
    if !rigid_frame(local) { return false; }
    m.roots.push(Root { joint,rig::SurfacePin { -1,float3_0 },int3 { -1,-1,-1 },joint,s.knots[s.guides[m.roots.len].first].rest,local });
    true
}

fn pin(m: Motion&, s: const State&, scalp: const Mesh&, pin: rig::SurfacePin) -> bool {
    if m.roots.len >= s.guides.len || m.times.len != 0 { return false; }
    let frame,ok = rig::sample_pin(scalp,pin);
    if !ok { return false; }
    let local = rest(s,m.roots.len,rig::Pose { frame.translation,frame.rotation });
    if !rigid_frame(local) { return false; }
    m.roots.push(Root { -1,pin,scalp.faces[pin.face],m.pins,s.knots[s.guides[m.roots.len].first].rest,local });
    m.pins++;
    true
}

fn signature(m: const Motion&) -> u64 {
    hash_combine(::hash(bytes_of(m.roots[..])),::hash(bytes_of(m.colliders[..])))
}

fn owners(m: const Motion&, joints: i64) -> bool {
    if joints < 0 || m.roots.len == 0 || m.colliders.len > 16 { return false; }
    var pins: i64 = 0;
    for &binding in m.roots {
        if !rigid_frame(binding.local) || !mesh_finite(binding.origin) { return false; }
        if binding.joint == -1 {
            if binding.channel != pins || binding.pin.face < 0 { return false; }
            pins++;
        } else if binding.joint < 0 || binding.joint >= joints || binding.channel != binding.joint { return false; }
    }
    for &c in m.colliders {
        if c.joint < 0 || c.joint >= joints || !mesh_finite(c.a) || !mesh_finite(c.b) ||
           !is_finite(length_sq(c.a-c.b)) || !mesh_positive(c.radius*c.radius) ||
           c.radius <= 0 || !is_finite(c.friction) || c.friction < 0 { return false; }
    }
    pins == m.pins
}

fn key(m: Motion&, r: const rig::Skeleton&, scalp: const Mesh&, seconds: f32) -> bool {
    let n = r.joints.len;
    if !owners(m,n) || !is_finite(seconds) || seconds < 0 || m.times.len > 0 &&
       (seconds <= m.times[m.times.len-1] || m.joints != n || m.source != signature(m)) { return false; }
    if m.frames.len != (n+m.pins)*m.times.len { return false; }
    for &j in r.joints { if !rigid_frame(j.world) { return false; } }
    var surfaces: rig::Pose[>..] = [];
    for &binding in m.roots {
        if binding.joint >= 0 { continue; }
        let sample,ok = rig::sample_pin(scalp,binding.pin);
        if !ok || scalp.faces[binding.pin.face] != binding.face { return false; }
        surfaces.push(rig::Pose { sample.translation,sample.rotation });
    }
    if m.times.len == 0 {
        m.joints = n;
        m.source = signature(m);
    }
    for &j in r.joints { m.frames.push(j.world); }
    m.frames.append(surfaces[..]);
    m.times.push(seconds);
    true
}

fn key(m: Motion&, r: const rig::Skeleton&, seconds: f32) -> bool {
    var empty = Mesh {};
    key(m,r,empty,seconds)
}

fn valid_motion(m: const Motion&) -> bool {
    if !owners(m,m.joints) || m.times.len == 0 || m.source != signature(m) ||
       m.joints > m.frames.len || m.frames.len != m.times.len*(m.joints+m.pins) { return false; }
    for t,i in m.times {
        if !is_finite(t) || t < 0 || (i > 0 && t <= m.times[i-1]) { return false; }
    }
    for p in m.frames { if !rigid_frame(p) { return false; } }
    true
}

fn sample(frames: rig::Pose[>..]&, m: const Motion&, t: f32) {
    var a: i64 = 0;
    var b = m.times.len-1;
    while b-a > 1 {
        let mid = (a+b)/2;
        if t < m.times[mid] { b = mid; } else { a = mid; }
    }
    let amount: f32 = if a == b { 0.0 } else { ramp(t,m.times[a],m.times[b]) };
    let stride = m.joints+m.pins;
    frames.clear();
    for i in stride {
        let first = m.frames[a*stride+i];
        let last = m.frames[b*stride+i];
        frames.push(if amount <= 0 { first } else if amount >= 1 { last } else { rig::interpolate(first,last,amount) });
    }
}

fn root(m: const Motion&, frames: const rig::Pose[:], i: i64) -> rig::Pose {
    let binding .= m.roots[i];
    let index = if binding.joint < 0 { m.joints+binding.channel } else { binding.channel };
    rig::combine(frames[index],binding.local)
}

fn capsule(body: garment::Collider, frames: const rig::Pose[:], radius: f32 = 0) -> bone::Capsule {
    let frame = frames[body.joint];
    bone::Capsule { garment::world_point(frame,body.a),garment::world_point(frame,body.b),body.radius+radius }
}
