import rig from "../src";
import binary;

fn close(a: float3, b: float3) { assert(distance(a, b) < 0.00005); }

fn check_hierarchy() {
    var s = rig::Skeleton {};
    let q = spin(v(0,0,1), 1.57079633);
    let base = rig::joint(s, -1, v(2,0,0), q);
    let mid = rig::joint(s, base, v(2,0,0), conjugate(q));
    let end = rig::joint(s, mid, v(1,0,0));
    let sibling = rig::joint(s, base, v(0,1,0));
    close(rig::place(s, end).translation, v(3,2,0));
    close(rig::place(s, sibling).translation, v(1,0,0));
    s.joints[base].delta = rig::Pose { v(0,1,0), q };
    rig::evaluate(s);
    close(rig::place(s, base).translation, v(1,0,0));
    close(rig::place(s, mid).translation, v(-1,0,0));
    close(rig::place(s, end).translation, v(-1,1,0));
    let prop = rig::place(s, end, Transform { v(1,0,0), q, v(2,3,4) });
    close(prop.translation, v(-1,2,0));
    close(rotate(prop.rotation, v(1,0,0)), v(-1,0,0));
    assert(prop.scale == v(2,3,4));
    rig::orient(s, mid, floatq_identity);
    close(rig::place(s, end).translation, float3_0);
    close(rig::place(s, sibling).translation, v(1,-1,0));
    rig::reset(s);
    close(rig::place(s, end).translation, v(3,2,0));
    for j in s.joints {
        assert(abs(abs(j.real.w)-1.0) < 1e-5 && length_sq(j.dual) < 1e-9);
    }
}

fn check_sampler() {
    let a = rig::Pose { float3_0, spin(v(0,1,0), 2.96705973) };
    let b = rig::Pose { v(4,0,0), spin(v(0,1,0), -2.96705973) };
    let keys = [Key<rig::Pose> { 0, a, Ease.Linear }, Key<rig::Pose> { 2, b, Ease.Hold },
                Key<rig::Pose> { 4, a, Ease.Linear }];
    let mid = rig::sample(1.0, keys);
    close(mid.translation, v(2,0,0));
    close(rotate(mid.rotation, v(0,0,1)), v(0,0,-1));
    close(rig::sample(-1.0, keys).translation, float3_0);
    close(rig::sample(3.0, keys).translation, v(4,0,0));
    close(rig::sample(5.0, keys).translation, float3_0);
    let same = rig::interpolate(a, rig::Pose { float3_0, -a.rotation }, 0.5);
    assert(abs(dot(a.rotation, same.rotation)) > 0.99999);
}

fn check_reach() {
    var s = rig::Skeleton {};
    let a = rig::joint(s, -1, float3_0);
    let b = rig::joint(s, a, v(2,0,0));
    let c = rig::joint(s, b, v(1,0,0));
    let pole = v(0,3,0);
    let target = v(2,1,0);
    assert(rig::reach(s, c, target, pole));
    close(s.joints[c].world.translation, target);
    let elbow = s.joints[b].world.translation;
    assert(elbow.y > 1.0);
    assert(abs(length(elbow)-2.0) < 0.00001 && abs(distance(elbow,target)-1.0) < 0.00001);
    rig::reset(s);
    assert(!rig::reach(s, c, v(7,0,0), pole));
    close(s.joints[c].world.translation, v(3,0,0));
    assert(!rig::reach(s, c, v(0.25,0,0), pole));
    close(s.joints[c].world.translation, v(1,0,0));
    assert(rig::reach(s, c, v(-3,0,0), v(-2,0,0)));
    close(s.joints[c].world.translation, v(-3,0,0));
    assert(!rig::reach(s, b, target, pole));
    let zero = rig::joint(s, c, float3_0);
    assert(!rig::reach(s, zero, target, pole));
    let tip = rig::joint(s, c, v(1,0,0));
    assert(rig::reach(s, tip, s.joints[b].world.translation, pole));
    close(s.joints[tip].world.translation, s.joints[b].world.translation);
}

fn check_rotated_chain() {
    var s = rig::Skeleton {};
    let base = rig::joint(s, -1, v(-1,1,0), spin(v(1,1,1), 0.4));
    let a = rig::joint(s, base, v(0,0.5,0), spin(v(0,0,1), 0.6));
    let b = rig::joint(s, a, v(0,1.3,0), spin(v(0,1,0), -0.37));
    let c = rig::joint(s, b, v(0,0,0.9));
    let shoulder = rig::place(s, a).translation;
    for i in 64 {
        let angle: f32 = i * 0.09817477;
        let target = shoulder + v(1.4*trig::cos(angle), 0.3, 1.4*trig::sin(angle));
        assert(rig::reach(s, c, target, shoulder + v(0,3,0)));
        close(rig::place(s, c).translation, target);
        close(rig::place(s, a).translation, shoulder);
        assert(rig::place(s, b).translation.y > shoulder.y + 0.5);
    }
    let d = rig::joint(s, c, v(0,0.9,0));
    let bent = rig::place(s, b).translation;
    assert(rig::reach(s, d, bent, bent+v(0,1,0)));
    close(rig::place(s, d).translation, bent);
    close(rig::place(s, c).translation, bent+v(0,0.9,0));
}

// Vertices at the two cable ends must stay attached when the turntable
// yaws and both links bend. Compare to independent rigid attachments.
fn check_attachments() {
    var s = rig::Skeleton {};
    let pivot = v(1.25,0.5,-0.65);
    let mast = rig::joint(s, -1, pivot);
    let a = rig::joint(s, mast, float3_0);
    let b = rig::joint(s, a, v(1.5,0,0));
    let c = rig::joint(s, b, v(1.1,0,0));
    let yaw = spin(v(0,1,0), -0.65);
    s.joints[mast].delta.rotation = yaw;
    assert(rig::reach(s, c, pivot+rotate(yaw,v(2,0.5,0)), pivot+v(0,3,0)));
    var rest = Mesh {};
    var live = Mesh {};
    panel(rest);
    let near = v(0.25,0.04,-0.02);
    let far = v(0.9,0.04,-0.02);
    rest.positions[0] = pivot+near;
    rest.positions[1] = pivot+v(1.5,0,0)+far;
    rig::skin(live, rest, s, [rig::pair(a,b,0), rig::pair(a,b,1), rig::Weights {}, rig::Weights {}]);
    close(live.positions[0], rig::place(s,a,at(near)).translation);
    close(live.positions[1], rig::place(s,b,at(far)).translation);
}

fn check_skin() {
    var s = rig::Skeleton {};
    let a = rig::joint(s, -1, float3_0);
    let b = rig::joint(s, a, float3_0);
    let c = rig::joint(s, a, float3_0);
    let d = rig::joint(s, -1, v(2,0,0), spin(v(0,0,1), 1.57079633));
    var base = Mesh {};
    panel(base);
    let weights = [rig::pair(a,b,0.5), rig::pair(b,c,0.5), rig::pair(a,d,1.0), rig::Weights {}];
    var out = Mesh {};
    rig::skin(out, base, s, weights);
    for p,i in out.positions { close(p, base.positions[i]); }
    let quarter = spin(v(1,0,0), 1.57079633);
    s.joints[b].delta.rotation = quarter;
    s.joints[c].delta.rotation = -quarter;
    s.joints[d].delta.translation = v(1,0,0);
    rig::evaluate(s);
    rig::skin(out, base, s, weights);
    close(out.positions[0], rotate(spin(v(1,0,0), 0.78539816), base.positions[0]));
    close(out.positions[1], rotate(quarter, base.positions[1]));
    close(out.positions[2], base.positions[2] + v(0,1,0));
    close(out.positions[3], base.positions[3]);
    close(out.normals[1], v(0,-1,0));
    assert(out.uvs == base.uvs && out.faces == base.faces);
    for n in out.normals { assert(abs(length_sq(n)-1.0) < 0.00001); }

    let four = rig::Weights { links: [rig::Influence { a, 2 }, rig::Influence { b, 1 },
                                    rig::Influence { c, 1 }, rig::Influence { d, 4 }] };
    rig::reset(s);
    s.joints[d].delta.translation = v(1,0,0);
    rig::evaluate(s);
    rig::skin(out, base, s, [four; 4]);
    for p,i in out.positions { close(p, base.positions[i] + v(0,0.5,0)); }
}

fn check_morph() {
    var base = Mesh {};
    var shape = Mesh {};
    var out = Mesh {};
    panel(base);
    panel(shape);
    shape.positions[1] += v(0,1,0);
    shape.normals[2] = v(1,0,0);
    var deltas: rig::Delta[>..] = [];
    assert(rig::capture(base, shape, deltas) && deltas.len == 2);
    let extra = [rig::Delta { vertex: 1, position: v(0,0,2) }];
    let targets = [rig::Morph { deltas[..], 0.5 }, rig::Morph { extra[..], -0.25 }];
    rig::morph(out, base, targets);
    close(out.positions[1], base.positions[1] + v(0,0.5,-0.5));
    close(out.normals[2], normalize(v(1,0,1)));
    var s = rig::Skeleton {};
    let id = rig::joint(s, -1, float3_0);
    let q = spin(v(0,0,1), 1.57079633);
    rig::orient(s, id, q);
    rig::skin(out, base, s, [rig::pair(id,id,0.0); 4], targets);
    close(out.positions[1], rotate(q, base.positions[1] + v(0,0.5,-0.5)));
    close(out.normals[2], normalize(v(0,1,1)));
    assert(out.faces == base.faces && out.uvs == base.uvs);
    shape.faces.clear();
    assert(!rig::capture(base, shape, deltas) && deltas.len == 0);
}

fn check_pins() {
    var rest = Mesh {};
    var live = Mesh {};
    panel(rest);
    let pin = rig::SurfacePin { face: 0, weights: v(2,3,5) };
    let base, ok = rig::sample_pin(rest, pin);
    assert(ok && base.scale == float3_1);
    close(base.translation, v(-0.2,0,0));
    close(rotate(base.rotation, v(1,0,0)), v(1,0,0));
    let corner, found = rig::sample_pin(rest, rig::SurfacePin { 1, v(1,0,0) });
    assert(found && corner.translation == rest.positions[2]);
    // Both squared edge lengths would leave the f32 range.
    for units in [1.0e-26, 1.0e26] {
        let size = units as f32;
        let placed, stable = rig::sample_pin(rest, pin, Transform { scale: v(size,size,size) });
        assert(stable);
        close(placed.translation / size, base.translation);
        close(rotate(placed.rotation, v(0,0,1)), v(0,0,1));
    }

    // Stretch the second edge past the first. The original smooth
    // normals are still +Z, but the rigid attachment tilts with the face.
    let pull = [rig::Delta { vertex: 1, position: v(0,0,1) },
                rig::Delta { vertex: 2, position: v(0,1,0) }];
    rig::morph(live, rest, [rig::Morph { pull[..], 1 }]);
    let tilted, valid = rig::sample_pin(live, pin);
    assert(valid && abs(length_sq(tilted.rotation)-1.0) < 1e-6);
    close(tilted.translation, v(-0.2,0.5,0.3));
    close(rotate(tilted.rotation, v(1,0,0)), normalize(v(1,0,1)));
    close(rotate(tilted.rotation, v(0,1,0)), v(0,1,0));
    close(rotate(tilted.rotation, v(0,0,1)), normalize(v(-1,0,1)));

    let owner = Transform { v(1,2,3), spin(v(0,0,1), 1.57079633), v(-2,3,0.5) };
    let world, attached = rig::sample_pin(live, pin, owner);
    assert(attached && world.scale == float3_1);
    close(world.translation, v(-0.5,2.4,3.15));
    close(rotate(world.rotation, v(1,0,0)), normalize(v(0,-2,0.5)));
    close(rotate(world.rotation, v(0,0,1)), normalize(v(0,0.5,2)));

    // Revisit a pose after turning fully upside down. No previous
    // frame, dominant-axis guess or world-space up vector is required.
    var arm = rig::Skeleton {};
    let root = rig::joint(arm, -1, float3_0);
    for angle in [0.0, 1.57079633, 3.14159265, -1.57079633, 0.0] {
        let q = spin(v(0,1,0), angle as f32);
        rig::orient(arm, root, q);
        rig::skin(live, rest, arm, [rig::pair(root,root,1); 4]);
        let turned, placed = rig::sample_pin(live, pin);
        assert(placed);
        close(turned.translation, rotate(q, base.translation));
        close(rotate(turned.rotation, v(1,2,3)), rotate(q, v(1,2,3)));
    }
}

fn reject_pin(m: const Mesh&, pin: rig::SurfacePin, owner: Transform = Transform {}) {
    let t, ok = rig::sample_pin(m, pin, owner);
    assert(!ok && t == Transform {});
}

fn check_invalid_pins() {
    var m = Mesh {};
    let pin = rig::SurfacePin { 0, float3_1 };
    reject_pin(m, pin);
    panel(m);
    let nan = binary::f32_of_bits(0x7fc00000);
    reject_pin(m, rig::SurfacePin { -1, float3_1 });
    reject_pin(m, rig::SurfacePin { 2, float3_1 });
    for w in [float3_0, v(1,1,-1), v(nan,1,0)] { reject_pin(m, rig::SurfacePin { 0, w }); }
    reject_pin(m, pin, Transform { scale: v(1,0,1) });
    reject_pin(m, pin, Transform { rotation: floatq { 0,0,0,0 } });
    reject_pin(m, pin, at(v(0,nan,0)));
    m.faces[0] = int3 { 0,-1,2 };
    reject_pin(m, pin);
    m.faces[0] = int3 { 0,1,4 };
    reject_pin(m, pin);
    m.faces[0] = int3 { 1,1,2 };
    reject_pin(m, pin);
    m.faces[0] = int3 { 0,1,2 };
    m.positions[2] = v(2,-0.5,0);
    reject_pin(m, pin);
    m.positions[2] = v(0,1,nan);
    reject_pin(m, pin);
    // A valid triangle, but scaling pushes the attachment past f32.
    m.positions[0] = v(2.0e38,2.0e38,0);
    m.positions[1] = v(1.0e38,2.0e38,0);
    m.positions[2] = v(2.0e38,1.0e38,0);
    let large, valid = rig::sample_pin(m, rig::SurfacePin { 0, v(1,0,0) });
    assert(valid && large.translation == m.positions[0]);
    reject_pin(m, rig::SurfacePin { 0, v(1,0,0) }, Transform { scale: v(3,3,3) });
}

fn main() {
    check_hierarchy();
    check_sampler();
    check_reach();
    check_rotated_chain();
    check_attachments();
    check_skin();
    check_morph();
    check_pins();
    check_invalid_pins();
    print("rig tests passed");
}
