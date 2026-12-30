namespace garment;
import .garment;
import .garment_contact;
import .accel;

struct Attachment {
    vertex: i32,
    joint: i32,
    offset: float3,
    weight: f32 = 1.0,
    pin: rig::SurfacePin = rig::SurfacePin { -1,float3_0 },
    face: int3 = int3 { -1,-1,-1 },
}
root struct Driver {
    attachments: Attachment[>..] = [],
    colliders: Collider[>..] = [],
    clearance: f32 = 0.002,
    strain_threshold: f32 = 0, // extension ratio for an optional second edge pass
    old: rig::Pose[>..] = [],
    now: rig::Pose[>..] = [],
    goals: float3[>..] = [],
    touched: i32[>..] = [],
    tick: i64 = -1,
    binding: u64 = 0,
    cached: bool = false,
    revision: u64 = 0,
    report: Report = Report {},
}

fn driver_bytes(d: const Driver&) -> i64 {
    bytes_of(d.attachments[..]).len + bytes_of(d.colliders[..]).len +
    bytes_of(d.old[..]).len + bytes_of(d.now[..]).len +
    bytes_of(d.goals[..]).len + bytes_of(d.touched[..]).len
}

fn valid_pose(p: rig::Pose) -> bool {
    mesh_finite(p.translation) && abs(length_sq(p.rotation)-1) < 0.00001
}

fn available(d: const Driver&, s: const State&, id: i32, weight: f32) -> bool {
    if id < 0 || id >= s.indices.len || !fraction(weight) || weight == 0 { return false; }
    let i = s.indices[id];
    if s.particles[i].fixed { return false; }
    for &a in d.attachments {
        if a.vertex < 0 || a.vertex >= s.indices.len || s.indices[a.vertex] == i { return false; }
    }
    true
}

// Capture rest offsets in the supplied, evaluated rig. There can be only
// one attachment per physical particle, including explicitly welded copies.
fn attach(d: Driver&, s: const State&, vertex: i32, r: const rig::Skeleton&,
          joint: i32, weight: f32 = 1.0) -> bool {
    if !available(d,s,vertex,weight) || joint < 0 || joint >= r.joints.len { return false; }
    let p = r.joints[joint].world;
    let offset = local_point(p,s.particles[s.indices[vertex]].rest);
    if !valid_pose(p) || !mesh_finite(offset) { return false; }
    d.attachments.push(Attachment { vertex,joint,offset,weight });
    true
}

fn pin(d: Driver&, s: const State&, vertex: i32, support: const Mesh&,
       pin: rig::SurfacePin, weight: f32 = 1.0) -> bool {
    if !available(d,s,vertex,weight) { return false; }
    let frame,ok = rig::sample_pin(support,pin);
    if !ok { return false; }
    let offset = local_point(rig::Pose { frame.translation,frame.rotation },s.particles[s.indices[vertex]].rest);
    if !mesh_finite(offset) { return false; }
    d.attachments.push(Attachment { vertex,-1,offset,weight,pin,support.faces[pin.face] });
    true
}

fn signature(d: const Driver&, s: const State&) -> u64 {
    let settings = hash_combine(::hash(d.clearance),::hash(d.strain_threshold));
    hash_combine(hash_combine(hash_combine(s.signature,s.generation),settings),
        hash_combine(::hash(bytes_of(d.attachments[..])),::hash(bytes_of(d.colliders[..]))))
}

fn targets(d: Driver&, s: const State&, r: const rig::Skeleton&, support: const Mesh&) -> Report {
    if !fraction(d.strain_threshold) { return Report { Status.BadFabric }; }
    if !is_finite(d.clearance) || d.clearance < 0 { return Report { Status.BadCollider }; }
    d.now.clear();
    for &c,i in d.colliders {
        if c.joint < 0 || c.joint >= r.joints.len || !valid_pose(r.joints[c.joint].world) ||
           !mesh_finite(c.a) || !mesh_finite(c.b) || !is_finite(length_sq(c.a-c.b)) ||
           !mesh_positive(c.radius) || !mesh_positive((c.radius+d.clearance)*(c.radius+d.clearance)) ||
           c.friction < 0 || !is_finite(c.friction) {
            return Report { status:Status.BadCollider,collider:i };
        }
        d.now.push(r.joints[c.joint].world);
    }
    d.goals.clear();
    d.touched.resize(s.particles.len,0);
    for &flag in d.touched { flag = 0; }
    for &a in d.attachments {
        if a.vertex < 0 || a.vertex >= s.indices.len || !fraction(a.weight) || a.weight == 0 ||
           !mesh_finite(a.offset) { return Report { Status.BadPin,a.vertex }; }
        let i = s.indices[a.vertex];
        if s.particles[i].fixed || d.touched[i] != 0 { return Report { Status.BadPin,a.vertex }; }
        d.touched[i] = 1;
        var frame = rig::Pose {};
        if a.joint == -1 {
            let t,ok = rig::sample_pin(support,a.pin);
            if !ok || support.faces[a.pin.face] != a.face { return Report { Status.BadPin,a.vertex,a.pin.face }; }
            frame = rig::Pose { t.translation,t.rotation };
        } else {
            if a.joint < 0 || a.joint >= r.joints.len { return Report { Status.BadPin,a.vertex }; }
            frame = r.joints[a.joint].world;
        }
        let target = world_point(frame,a.offset);
        if !valid_pose(frame) || !mesh_finite(target) { return Report { Status.BadPin,a.vertex }; }
        d.goals.push(target);
    }
    for &a in d.attachments { d.touched[s.indices[a.vertex]] = 0; }
    Report {}
}

fn prepare(s: State&, d: Driver&, r: const rig::Skeleton&, support: const Mesh&, initial: bool) -> Report {
    if s.tick < 0 || (!initial && (s.tick != d.tick || d.binding != signature(d,s) ||
                                   d.old.len != d.colliders.len)) { return Report { Status.BadMotion }; }
    let checked = targets(d,s,r,support);
    if checked.status != Status.Ok { return checked; }
    if initial {
        for &p,i in s.particles {
            s.work[i] = p.rest;
            p.movable = if p.fixed { 0.0 } else { p.inverse };
        }
    } else { predict(s); }
    for &a,i in d.attachments {
        let j = s.indices[a.vertex];
        if a.weight == 1 { s.work[j] = d.goals[i]; }
        s.particles[j].movable *= 1-a.weight;
    }
    Report {}
}

fn bodies(s: State&, d: Driver&, initial: bool) {
    for &a,i in d.attachments {
        if a.weight < 1 {
            let j = s.indices[a.vertex];
            s.work[j] = lerp(s.work[j],d.goals[i],a.weight);
        }
    }
    for &c,i in d.colliders {
        let shell = bone::Capsule { c.a,c.b,c.radius+d.clearance };
        let pose = d.now[i];
        let back = if initial { pose } else { d.old[i] };
        let low = min3(c.a,c.b)-float3_1*shell.radius;
        let high = max3(c.a,c.b)+float3_1*shell.radius;
        for &p,j in s.work {
            if s.particles[j].movable == 0 { continue; }
            let goal = local_point(pose,p);
            let old = if initial { goal } else { local_point(back,s.current[j]) };
            let minp = min3(goal,old);
            let maxp = max3(goal,old);
            if minp.x > high.x || minp.y > high.y || minp.z > high.z ||
               maxp.x < low.x || maxp.y < low.y || maxp.z < low.z { continue; }
            let hit = collide(shell,old,goal,c.friction);
            if hit.touched {
                p = world_point(pose,hit.position);
                d.touched[j] = if hit.crossing { 2 } else { max(1,d.touched[j]) };
            }
        }
    }
}

// Overlapping hulls at a joint can push points back into one another.
// Settle just these points at the end of the tick without adding friction.
fn clear_overlap(s: State&, d: const Driver&) {
    if d.colliders.len < 2 { return; }
    for hit,i in d.touched {
        if hit == 0 { continue; }
        var p = s.work[i];
        for pass in 6 {
            var moved = false;
            for &c,j in d.colliders {
                let pose = d.now[j];
                let shell = bone::Capsule { c.a,c.b,c.radius+d.clearance };
                let point = local_point(pose,p);
                let center = bone::closest(shell,point);
                let radial = point-center;
                if length_sq(radial) < (shell.radius-1e-7)*(shell.radius-1e-7) && shell.radius > 1e-7 {
                    p = world_point(pose,center+mesh_unit(radial,v(1,0,0))*shell.radius);
                    moved = true;
                }
            }
            if !moved { break; }
        }
        s.work[i] = p;
    }
}

fn inspect_motion(report: Report&, s: const State&, d: const Driver&) {
    for &c,i in d.colliders {
        let shell = bone::Capsule { c.a,c.b,c.radius+d.clearance };
        for p in s.sample {
            let depth = -bone::clearance(shell,local_point(d.now[i],p));
            report.penetration = max(depth,report.penetration);
        }
    }
    for &a,i in d.attachments {
        let drift = distance(s.sample[s.indices[a.vertex]],d.goals[i]);
        if a.weight == 1 { report.tracking = max(report.tracking,drift); }
        else { report.lag = max(report.lag,drift); }
    }
}

fn accept(s: State&, d: Driver&, initial: bool) -> Report {
    var report = if initial { measure(s,s.work[..],0) } else { commit(s) };
    if report.status != Status.Ok { return report; }
    if initial {
        for p,i in s.work {
            s.particles[i].velocity = float3_0;
            s.previous[i] = p;
            s.sample[i] = p;
            s.current[i] = p;
        }
        s.tick = 0;
    }
    for flag in d.touched {
        if flag > 0 { report.contacts++; }
        if flag == 2 { report.crossings++; }
    }
    inspect_motion(report,s,d);
    d.report = report;
    d.old.clear();
    d.old.append(d.now);
    d.tick = s.tick;
    d.binding = signature(d,s);
    d.cached = false;
    report
}

fn driven_prediction(s: State&, d: Driver&, r: const rig::Skeleton&, support: const Mesh&, initial: bool) -> Report {
    let checked = prepare(s,d,r,support,initial);
    if checked.status != Status.Ok { return checked; }
    for pass in s.settings.iterations {
        if !initial { relax(s,pass,d.strain_threshold); }
        bodies(s,d,initial);
    }
    clear_overlap(s,d);
    Report {}
}

// Initial samples place hard attachments without advancing time. Ordinary
// samples evaluate one solver tick and preserve the preceding velocities.
fn drive(s: State&, d: Driver&, r: const rig::Skeleton&, support: const Mesh&, initial: bool = false) -> Report {
    let checked = driven_prediction(s,d,r,support,initial);
    if checked.status != Status.Ok { return checked; }
    accept(s,d,initial)
}

fn drive(s: State&, d: Driver&, r: const rig::Skeleton&, initial: bool = false) -> Report {
    var support = Mesh {};
    drive(s,d,r,support,initial)
}

// Optional full triangle check, excluding the clearance margin. This
// catches a coarse edge cutting across a body between two safe particles.
fn intrusion(s: const State&, d: const Driver&, r: const rig::Skeleton&) -> f32, bool {
    if s.tick < 0 { return 0,false; }
    var deepest: f32 = 0;
    for &c in d.colliders {
        if c.joint < 0 || c.joint >= r.joints.len || !mesh_positive(c.radius) ||
           !mesh_finite(c.a) || !mesh_finite(c.b) || !valid_pose(r.joints[c.joint].world) { return 0,false; }
        let p = r.joints[c.joint].world;
        let hull = bone::Capsule { world_point(p,c.a),world_point(p,c.b),c.radius };
        let low = min3(hull.a,hull.b)-float3_1*c.radius;
        let high = max3(hull.a,hull.b)+float3_1*c.radius;
        for f in s.faces {
            let x = s.sample[f.x];
            let y = s.sample[f.y];
            let z = s.sample[f.z];
            let minp = min3(x,min3(y,z));
            let maxp = max3(x,max3(y,z));
            if minp.x > high.x || minp.y > high.y || minp.z > high.z ||
               maxp.x < low.x || maxp.y < low.y || maxp.z < low.z { continue; }
            deepest = max(deepest,c.radius-face_distance(hull,x,y,z));
        }
    }
    return deepest,true;
}
