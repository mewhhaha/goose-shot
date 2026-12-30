namespace muscle;
import .muscle_path;

fn evaluate(out: Sample&, b: const Binding&, s: const rig::Skeleton&, model: const bone::Model&,
            effort: f32, rest: bool) -> Report {
    out.sections.clear();
    out.controls.clear();
    out.effort = effort;
    out.length = 0;
    out.belly = 0;
    out.volume = 0;
    out.peak = 0;
    if !(effort >= 0 && effort <= 1) { return Report { Status.BadTrack }; }
    if !valid(b.profile) || (!rest && !mesh_positive(b.rest_volume)) { return Report { Status.BadProfile }; }
    if b.marks.len < 2 { return Report { Status.BadMark }; }
    for id,i in b.marks {
        if id < 0 || id >= model.landmarks.len { return Report { Status.BadMark,i }; }
        let index = model.landmarks[id].bone;
        if index < 0 || index >= model.bones.len { return Report { Status.BadMark,i }; }
        let p,ok = bone::point(model,s,id);
        if !ok { return Report { Status.BadMark,i }; }
        out.controls.push(p);
        if i == 0 { out.up = bone::frame(s,model.bones[index]).up; }
    }
    var obstacles: Obstacle[>..] = [];
    for wrap in b.wraps {
        let invalid = Report { status:Status.BadWrap,bone:wrap.bone };
        if wrap.bone < 0 || wrap.bone >= model.bones.len || !mesh_positive(length_sq(wrap.side)) ||
           !is_finite(wrap.gap) || wrap.gap < 0 { return invalid; }
        let bone0 .= model.bones[wrap.bone];
        if !bone::valid(bone0) || bone0.joint >= s.joints.len { return invalid; }
        let axis = normalize(bone0.distal-bone0.proximal);
        let hint = normalize(wrap.side);
        if !(length_sq(cross(axis,hint)) > 1e-8) { return invalid; }
        let side = rotate(s.joints[bone0.joint].world.rotation,rig::perpendicular(axis,hint));
        obstacles.push(Obstacle { bone::capsule(s,bone0),side,wrap.gap,wrap.bone });
    }
    route(out,b.profile,if rest { 0.0 } else { b.rest_volume },obstacles[..])
}

// Resolve names once. Construct the reference length from the bind pose,
// even if an animator has already turned the arm.
fn bind(out: Binding&, s: const rig::Skeleton&, model: const bone::Model&,
        origin: const u8[:], insertion: const u8[:], guides: const u8[:][:] = [],
        wraps: const Wrap[:] = [], profile: Profile = Profile {}) -> Report {
    var b = Binding { profile:profile };
    b.marks.push(bone::find(model,origin));
    for name in guides { b.marks.push(bone::find(model,name)); }
    b.marks.push(bone::find(model,insertion));
    b.wraps.append(wraps);
    var neutral = rig::Skeleton {};
    neutral.joints.append(s.joints);
    rig::reset(neutral);
    var shape = Sample {};
    let report = evaluate(shape,b,neutral,model,0,true);
    if report.status != Status.Ok { return report; }
    out.marks.clear();
    out.marks.append(b.marks);
    out.wraps.clear();
    out.wraps.append(b.wraps);
    out.profile = profile;
    out.rest_length = shape.length;
    out.rest_volume = shape.volume;
    report
}

fn upper(out: Binding&, s: const rig::Skeleton&, model: const bone::Model&, ids: arm::Rig,
         back: bool = false) -> Report {
    let size = ids.shape.upper/0.31;
    let width = size*ids.shape.width;
    if back {
        let profile = Profile { radius:0.016*width,tendon:0.0039*width,proximal:0.03*size,distal:0.045*size,peak:0.46 };
        return bind(out,s,model,"triceps.origin","triceps.insertion",["triceps.guide"],
                    [Wrap { 1,v(0,-1,0),0.0009 }],profile);
    }
    let profile = Profile { radius:0.019*width,tendon:0.0033*width,proximal:0.036*size,distal:0.063*size };
    bind(out,s,model,"biceps.origin","biceps.insertion",["biceps.guide"],
         [Wrap { 1,v(0,1,0),0.0009 },Wrap { 3,v(0,1,0) }],profile)
}

fn sample(out: Sample&, b: const Binding&, s: const rig::Skeleton&, model: const bone::Model&,
          effort: f32 = 0) -> Report {
    let report = evaluate(out,b,s,model,effort,false);
    out.report = report;
    report
}

fn animate(out: Sample&, b: const Binding&, s: const rig::Skeleton&, model: const bone::Model&,
           time: f32, keys: const Command[:]) -> Report {
    let level,ok = activation(b.profile,keys,time);
    sample(out,b,s,model,if ok { level } else { -1.0 })
}

// Transport one ring frame along all three regions. The seam and the
// shared tendon rims stay coincident even when the forearm twists.
fn surface(belly: Mesh&, tendons: Mesh&, pose: const Sample&, sides: i64 = 20) -> bool {
    if pose.report.status != Status.Ok || pose.sections.len != 2*END_STEPS+BELLY_STEPS+1 ||
       sides < 3 || sides > 4096 { return false; }
    let circle = mesh_circle(sides);
    let last = pose.sections.len-1;
    var right = float3_0;
    var previous = float3_0;
    var points: float3[>..] = [];
    for row,i in pose.sections {
        let from = row.center-pose.sections[max(i-1,0)].center;
        let to = pose.sections[min(i+1,last)].center-row.center;
        let dir = mesh_unit(mesh_unit(from,float3_0)+mesh_unit(to,float3_0),float3_0);
        if dir == float3_0 { return false; }
        right = if i == 0 { rig::perpendicular(dir,pose.up) } else { mesh_transport(right,previous,dir) };
        let up = cross(dir,right);
        for weight in circle[..sides] {
            let p = row.center+(right*weight.x+up*weight.y)*row.radius;
            if !mesh_finite(p) { return false; }
            points.push(p);
        }
        previous = dir;
    }
    let first = END_STEPS;
    let finish = first+BELLY_STEPS;
    loft(belly,points[first*sides..(finish+1)*sides],sides,LoftOptions { cap:true });
    let head = tendons.positions.len;
    loft(tendons,points[..(first+1)*sides],sides,LoftOptions {});
    mesh_cap(tendons,head,sides,true);
    let tail = tendons.positions.len;
    loft(tendons,points[finish*sides..],sides,LoftOptions {});
    mesh_cap(tendons,tail+END_STEPS*(sides+1),sides,false);
    true
}

fn draw(scene: Scene&, pose: const Sample&, belly: Material, tendon: Material, sides: i64 = 20) -> bool {
    var body = Mesh {};
    var ends = Mesh {};
    if !surface(body,ends,pose,sides) { return false; }
    instance(scene,add_mesh(scene,body),Transform {},belly);
    instance(scene,add_mesh(scene,ends),Transform {},tendon);
    true
}

// Cyan marks an unobstructed path. A red path or control point highlights
// a routing failure. Invalid guide spans can be inspected before meshing.
fn inspect(scene: Scene&, pose: const Sample&, size: f32 = 0.0016) -> bool {
    if pose.controls.len == 0 || !mesh_positive(size) { return false; }
    var points: float3[>..] = [];
    for &section in pose.sections { points.push(section.center); }
    if points.len == 0 { points.append(pose.controls); }
    let red = v(0.94,0.015,0.01);
    let tint = if pose.report.status == Status.Ok { v(0.015,0.73,0.83) } else { red };
    var line = Mesh {};
    sweep(line,points[..],size,10,true);
    if line.faces.len > 0 { instance(scene,add_mesh(scene,line),Transform {},Material { albedo:tint,emission:tint*0.7 }); }
    var bead = Mesh {};
    uv_sphere(bead,size*2.35,14,8);
    let pin = add_mesh(scene,bead);
    let gold = v(0.97,0.47,0.05);
    for p in pose.controls { instance(scene,pin,at(p),Material { albedo:gold,emission:gold*0.54 }); }
    if pose.report.status != Status.Ok && pose.report.segment >= 0 && pose.report.segment < points.len {
        instance(scene,pin,at(points[pose.report.segment]),Material { albedo:red,emission:red });
    }
    true
}
