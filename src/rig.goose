// Rigid joints and dual-quaternion skinning. Joint translations and
// rotations live in the bind frame. A vertex lives in model space.
namespace rig;
import .animation;
import .mesh;

struct Pose {
    translation: float3 = float3_0,
    rotation: floatq = floatq_identity,
}

struct Joint {
    parent: i32,
    bind: Pose,
    inverse_bind: Pose,  // model space to this joint's rest frame
    delta: Pose = Pose {},
    world: Pose = Pose {},
    real: floatq = floatq_identity,
    dual: floatq = floatq { 0, 0, 0, 0 },
}

root struct Skeleton { joints: Joint[>..] = [] }

fn combine(a: Pose, b: Pose) -> Pose {
    Pose { a.translation + rotate(a.rotation, b.translation), normalize(mul(a.rotation, b.rotation)) }
}

fn update(s: Skeleton&, first: i64) {
    for i in first..s.joints.len {
        let j = s.joints[i];
        assert(mesh_finite(j.delta.translation) && mesh_positive(length_sq(j.delta.rotation)));
        let local = combine(j.bind, j.delta);
        let world = if j.parent < 0 { local } else { combine(s.joints[j.parent].world, local) };
        let skin = combine(world, j.inverse_bind);
        let t = skin.translation;
        s.joints[i].world = world;
        s.joints[i].real = skin.rotation;
        s.joints[i].dual = mul(floatq { t.x, t.y, t.z, 0 }, skin.rotation) * 0.5;
    }
}

// Add parents before their children. Roots have parent -1.
fn joint(s: Skeleton&, parent: i32, offset: float3, rotation: floatq = floatq_identity) -> i32 {
    let i = s.joints.len;
    assert(parent >= -1 && parent < i && mesh_finite(offset) && mesh_positive(length_sq(rotation)));
    let q = normalize(rotation);
    let inv = conjugate(q);
    var back = Pose { rotate(inv, -offset), inv };
    if parent >= 0 { back = combine(back, s.joints[parent].inverse_bind); }
    s.joints.push(Joint { parent: parent, bind: Pose { offset, q }, inverse_bind: back });
    update(s, i);
    return i as i32;
}

fn evaluate(s: Skeleton&) { update(s, 0); }

fn reset(s: Skeleton&) {
    for &j in s.joints { j.delta = Pose {}; }
    evaluate(s);
}

// Attach a rigid mesh in joint coordinates. Instance scaling is local.
fn place(s: const Skeleton&, id: i32, local: Transform = Transform {}) -> Transform {
    let p = combine(s.joints[id].world, Pose { local.translation, local.rotation });
    Transform { p.translation, p.rotation, local.scale }
}

// Set a joint's world orientation, preserving its local translation.
fn orient(s: Skeleton&, id: i32, rotation: floatq) {
    let j = s.joints[id];
    let parent = if j.parent < 0 { floatq_identity } else { s.joints[j.parent].world.rotation };
    let base = mul(parent, j.bind.rotation);
    assert(mesh_positive(length_sq(rotation)));
    s.joints[id].delta.rotation = normalize(mul(conjugate(base), rotation));
    update(s, id);
}

// Spherical interpolation along the shorter arc. atan2 remains accurate
// close to identity and needs no host trigonometry.
fn interpolate(a: Pose, b: Pose, t: f32) -> Pose {
    let p = normalize(a.rotation);
    var q = normalize(b.rotation);
    if dot(p, q) < 0.0 { q = -q; }
    let c = clamp(dot(p, q), 0.0, 1.0);
    var rot = nlerp(p, q, t);
    if c < 0.9995 {
        let sine = sqrt(1.0 - c*c);
        let theta = trig::atan2(sine, c);
        rot = normalize(p * trig::sin((1.0-t)*theta) + q * trig::sin(t*theta));
    }
    Pose { lerp(a.translation, b.translation, t), rot }
}

fn sample(time: f32, keys: const Key<Pose>[:]) -> Pose {
    assert(keys.len > 0);
    if time <= keys[0].time { return keys[0].value; }
    for i in 1..keys.len {
        let b = keys[i];
        if time < b.time {
            let a = keys[i-1];
            return interpolate(a.value, b.value, ease(ramp(time, a.time, b.time), a.curve));
        }
    }
    keys[keys.len-1].value
}

fn perpendicular(axis: float3, hint: float3) -> float3 {
    var p = hint - axis * dot(axis, hint);
    if length_sq(p) < 1.0e-12 {
        let h = if abs(axis.y) < 0.9 { v(0, 1, 0) } else { v(1, 0, 0) };
        p = h - axis * dot(axis, h);
    }
    normalize(p)
}

// Rotate between two directions without twisting around the result.
// The bend-plane normal resolves an exact 180-degree reversal.
fn swing(from: float3, to: float3, normal: float3) -> floatq {
    let a = normalize(from);
    let b = normalize(to);
    let half = a+b;
    if length_sq(half) < 1.0e-12 {
        let n = perpendicular(a, normal);
        return floatq { n.x, n.y, n.z, 0 };
    }
    let u = cross(a, normalize(half));
    normalize(floatq { u.x, u.y, u.z, length(half)*0.5 })
}

// Aim the two links above tip. The pole is a point on the desired elbow
// side. Out-of-reach targets clamp to the nearest attainable distance.
fn reach(s: Skeleton&, tip: i32, target: float3, pole: float3) -> bool {
    if tip < 0 || tip >= s.joints.len || !mesh_finite(target) || !mesh_finite(pole) { return false; }
    let mid = s.joints[tip].parent;
    if mid < 0 { return false; }
    let root_id = s.joints[mid].parent;
    if root_id < 0 { return false; }
    evaluate(s);
    let a = s.joints[root_id].world;
    let b = s.joints[mid].world;
    let c = s.joints[tip].world.translation;
    let upper = b.translation - a.translation;
    let lower = c - b.translation;
    let u = length(upper);
    let l = length(lower);
    if u < 1.0e-7 || l < 1.0e-7 || !is_finite(u+l) { return false; }
    let move = target - a.translation;
    let d = length(move);
    if !is_finite(d) { return false; }
    let dir = mesh_unit(move, mesh_unit(c-a.translation, upper/u));
    let r = clamp(d, abs(u-l), u+l);
    let bend = perpendicular(dir, pole-a.translation);
    // Project the upper link onto the shoulder-to-target line. Use the
    // factored difference of squares for nearly equal link lengths.
    let tolerance = 1.0e-6 * max(u,l);
    var elbow = mesh_unit(pole-a.translation, upper/u)*u;
    if r >= u+l {
        elbow = dir*u;
    } else if r <= abs(u-l) && r > tolerance {
        elbow = dir * (if u > l { u } else { -u });
    } else if r > tolerance {
        let x = clamp(0.5*(r + (u-l)*(u+l)/r), -u, u);
        let y = sqrt(max(0.0, (u-x)*(u+x)));
        elbow = dir*x + bend*y;
    }
    let n = cross(dir, bend);
    let arm = swing(upper, elbow, n);
    let wrist = swing(rotate(arm, lower), dir*r-elbow, n);
    orient(s, root_id, mul(arm, a.rotation));
    orient(s, mid, mul(wrist, mul(arm, b.rotation)));
    d >= abs(u-l)-tolerance && d <= u+l+tolerance
}

// Sparse, additive shape deltas. Blend all targets in bind space before
// normalizing, so overlapping targets do not depend on their order.
struct Delta { vertex: i64, position: float3, normal: float3 = float3_0 }
struct Morph { changes: const Delta[:], weight: f32 }

fn capture(base: const Mesh&, shape: const Mesh&, out: Delta[>..]&) -> bool {
    out.clear();
    let count = base.positions.len;
    if shape.positions.len != count || base.normals.len != count ||
       shape.normals.len != count || base.faces != shape.faces || base.colors != shape.colors { return false; }
    for p, i in shape.positions {
        let dp = p-base.positions[i];
        let dn = shape.normals[i]-base.normals[i];
        if dp != float3_0 || dn != float3_0 { out.push(Delta { i, dp, dn }); }
    }
    return true;
}

fn morph(out: Mesh&, base: const Mesh&, targets: const Morph[:]) {
    assert(base.positions.len == base.normals.len);
    out.positions.clear();
    out.normals.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.faces.clear();
    out.positions.append(base.positions);
    out.normals.append(base.normals);
    out.uvs.append(base.uvs);
    out.uvs1.append(base.uvs1);
    out.colors.append(base.colors);
    out.faces.append(base.faces);
    if targets.len == 0 { return; }
    for shape in targets {
        if shape.weight == 0.0 { continue; }
        for d in shape.changes {
            out.positions[d.vertex] += d.position*shape.weight;
            out.normals[d.vertex] += d.normal*shape.weight;
        }
    }
    for &n, i in out.normals { n = mesh_unit(n, base.normals[i]); }
}

struct Influence { joint: i32, weight: f32 }
struct Weights { links: Influence[..4] = [] }

fn pair(a: i32, b: i32, t: f32) -> Weights {
    let w = clamp(t, 0.0, 1.0);
    Weights { links: [Influence { a, 1.0-w }, Influence { b, w }] }
}

// Normalize a weighted sum of rigid dual quaternions. Align quaternion
// signs to the largest influence to handle the q / -q double cover.
// Only the vector part of dual * conjugate(real) contributes translation.
fn skin(out: Mesh&, base: const Mesh&, s: const Skeleton&, weights: const Weights[:],
        targets: const Morph[:] = []) {
    assert(weights.len == base.positions.len);
    morph(out, base, targets);
    for &w, i in weights {
        var dominant: f32 = 0.0;
        var ref = floatq_identity;
        for link in w.links {
            assert(link.weight >= 0.0 && is_finite(link.weight));
            if link.weight > dominant {
                dominant = link.weight;
                ref = s.joints[link.joint].real;
            }
        }
        if dominant == 0.0 { continue; }
        var real = floatq { 0, 0, 0, 0 };
        var dual = real;
        for link in w.links {
            if link.weight == 0.0 { continue; }
            let j .= s.joints[link.joint];
            let weight = link.weight / dominant;
            let sign = if dot(ref, j.real) < 0.0 { -weight } else { weight };
            real += j.real*sign;
            dual += j.dual*sign;
        }
        let inv = 1.0 / length(real);
        let rot = real*inv;
        let t = mul(dual, conjugate(rot)) * (2.0*inv);
        out.positions[i] = rotate(rot, out.positions[i]) + v(t.x, t.y, t.z);
        out.normals[i] = rotate(rot, out.normals[i]);
    }
}

// A point on one local triangle. Keep the face and its ordered vertex
// indices fixed across poses, even when the mesh is instanced or mirrored.
struct SurfacePin { face: i64, weights: float3 }

fn pin_vector(p: float3) -> double3 { double3 { p.x, p.y, p.z } }

// Rigid attachment frame. +X follows the first edge, +Z follows the
// geometric normal. A fixed edge prevents the roll from jumping when
// the triangle turns past a world axis or its longest edge changes.
fn sample_pin(m: const Mesh&, pin: SurfacePin, owner: Transform = Transform {}) -> Transform, bool {
    if pin.face < 0 || pin.face >= m.faces.len { return Transform {}, false; }
    let ids = m.faces[pin.face];
    for i in [ids.x, ids.y, ids.z] {
        if i < 0 || i >= m.positions.len || !mesh_finite(m.positions[i]) { return Transform {}, false; }
    }
    let w = pin_vector(pin.weights);
    let sum = w.x + w.y + w.z;
    if w.x < 0.0 || w.y < 0.0 || w.z < 0.0 || !is_finite(sum) || sum <= 0.0 {
        return Transform {}, false;
    }
    let s = pin_vector(owner.scale);
    let q = owner.rotation;
    let rotation = doubleq { q.x, q.y, q.z, q.w };
    let norm = length_sq(rotation);
    if !mesh_finite(owner.translation) || !mesh_finite(owner.scale) || s.x*s.y*s.z == 0.0 ||
       !is_finite(norm) || norm <= 0.0 { return Transform {}, false; }

    // Work on scaled edges before translation, in double precision. The
    // sine test rejects a collapsed frame independently of authored units.
    let a = pin_vector(m.positions[ids.x]);
    let b = pin_vector(m.positions[ids.y]);
    let c = pin_vector(m.positions[ids.z]);
    let ab = (b-a)*s;
    let ac = (c-a)*s;
    if length_sq(ab) == 0.0 || length_sq(ac) == 0.0 { return Transform {}, false; }
    let x = normalize(ab);
    let area = cross(x, normalize(ac));
    if length_sq(area) <= 1.0e-24 { return Transform {}, false; }
    // A mirrored instance reverses the renderer's winding, not the
    // source indices used to locate the attachment.
    var z = normalize(area);
    if s.x*s.y*s.z < 0.0 { z = -z; }
    let turn = rotation / sqrt(norm);
    let frame = mul(turn, quat_cast([x, cross(z,x), z]));
    let local = (a*w.x + b*w.y + c*w.z) / sum;
    let p = rotate(turn, local*s) + pin_vector(owner.translation);
    let point = v(p.x as f32, p.y as f32, p.z as f32);
    if !mesh_finite(point) { return Transform {}, false; }
    let r = floatq { frame.x as f32, frame.y as f32, frame.z as f32, frame.w as f32 };
    return Transform { translation: point, rotation: normalize(r) }, true;
}
