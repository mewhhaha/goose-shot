// Initial skin weights for a measured biped in its model-space rest pose.
namespace weights;
import .body;
import .weights;
import .scene_skin;
import dictionary;

// Both measured rigs project against the links in their bind poses.
// Side and front select a limb quadrant. Torso joints can have crossbars.
struct Envelope {
    joint: i32, a: double3, b: double3, radius: f64,
    side: i32 = 0, mid: f64 = 0,
    bar_l: double3 = double3_0, bar_r: double3 = double3_0,
    front: i32 = 0, mid_z: f64 = 0,
}

fn segment2(p: double3, a: double3, b: double3) -> f64 {
    let edge = b-a;
    let size = length_sq(edge);
    if size == 0 { return length_sq(p-a); }
    let u = clamp(dot(p-a,edge)/size,0.0,1.0);
    length_sq((p-a)-edge*u)
}

fn envelopes(out: Envelope[>..]&, s: const rig::Skeleton&, ids: body::Ids, blend: f64) -> const u8[:] {
    // Validate the ids before indexing. A caller may have appended other
    // helper joints since body::build. Use their weights only in corrections.
    let joints = [ids.pelvis,ids.chest,ids.head,ids.jaw,ids.tail,
        ids.hip_l,ids.knee_l,ids.foot_l,ids.hip_r,ids.knee_r,ids.foot_r,
        ids.shoulder_l,ids.elbow_l,ids.grip,ids.shoulder_r,ids.elbow_r,ids.paw];
    let parents = [-1,ids.pelvis,ids.chest,ids.head,ids.pelvis,
        ids.pelvis,ids.hip_l,ids.knee_l,ids.pelvis,ids.hip_r,ids.knee_r,
        ids.chest,ids.shoulder_l,ids.elbow_l,ids.chest,ids.shoulder_r,ids.elbow_r];
    for id,i in joints {
        if id == -1 && (i == 3 || i == 4) { continue; }
        if id < 0 || id >= s.joints.len || s.joints[id].parent != parents[i] {
            return "biped IDs do not match the joint hierarchy";
        }
        for earlier in joints[..i] {
            if id == earlier { return "duplicate biped joint"; }
        }
    }
    // Compose bind locals only, regardless of cached or pending animation.
    var world: rig::Pose[>..] = [];
    var inverse: float4x4[>..] = [];
    var rest: double3[>..] = [];
    for &j,i in s.joints {
        if j.parent < -1 || j.parent >= i { return "invalid biped joint parent"; }
        let issue = rig::append_bind(j,world,inverse);
        if issue != "" { return issue; }
        rest.push(rig::pin_vector(world[i].translation));
    }
    let hip_l = rest[ids.hip_l];
    let hip_r = rest[ids.hip_r];
    let left = rest[ids.shoulder_l];
    let right = rest[ids.shoulder_r];
    if hip_l.x >= hip_r.x || left.x >= right.x { return "expected separated biped limbs along X"; }
    let pelvis = rest[ids.pelvis];
    let shoulders = (left+right)*0.5;
    let head = rest[ids.head];
    let waist = pelvis+(shoulders-pelvis)*0.4;
    let neck = (shoulders+head)*0.5;
    let torso = blend*(right.x-left.x);
    out.push(Envelope { ids.pelvis,pelvis,waist,torso,0,0,hip_l,hip_r });
    out.push(Envelope { ids.chest,waist,neck,torso,0,0,left,right });
    out.push(Envelope { ids.head,neck,head,torso*0.65 });
    if ids.jaw >= 0 {
        let jaw = rest[ids.jaw];
        out.push(Envelope { ids.jaw,jaw,jaw,torso*0.25 });
    }
    if ids.tail >= 0 {
        let tail = rest[ids.tail];
        out.push(Envelope { ids.tail,tail,tail+(tail-pelvis),torso*0.45 });
    }
    for i in [5,8,11,14] {
        let leg = i < 11;
        let side: i32 = if i == 5 || i == 11 { -1 } else { 1 };
        let mid = if leg { (hip_l.x+hip_r.x)*0.5 } else { shoulders.x };
        let a = rest[joints[i]];
        let b = rest[joints[i+1]];
        let c = rest[joints[i+2]];
        let width = blend*min(length(b-a),length(c-b));
        if width <= 0 { return "zero length biped limb"; }
        let tip = if leg { double3 { 0,0,length(c-b)*0.45 } } else { (c-b)*0.45 };
        out.push(Envelope { joints[i],a,b,width,side,mid });
        out.push(Envelope { joints[i+1],b,c,width,side,mid });
        out.push(Envelope { joints[i+2],c,c+tip,width*0.65,side,mid });
    }
    ""
}

fn project_envelopes(mix: Blend&, report: Report&, bones: const Envelope[:],
                     p: double3, settings: const Settings&) {
    var nearest: f64 = 1e100;
    var squared: f64[25] = [1e100;25];
    for &bone,i in bones {
        // Keep the opposite leg or arm out even at a narrow trouser seam.
        if bone.side != 0 && (p.x-bone.mid)*bone.side <= 0 { continue; }
        if bone.front != 0 && (p.z-bone.mid_z)*bone.front <= 0 { continue; }
        var d = segment2(p,bone.a,bone.b);
        if bone.bar_l != bone.bar_r { d = min(d,segment2(p,bone.bar_l,bone.bar_r)); }
        squared[i] = d;
        nearest = min(d,nearest);
    }
    if nearest == 1e100 { return; }
    report.distance = sqrt(nearest);
    report.far = report.distance > settings.warn_distance;
    if report.distance > settings.max_distance { report.status = Status.TooFar; return; }
    report.status = Status.Projected;
    // Subtract the nearest squared distance. At a straight elbow this
    // cancels the sleeve radius and blends by distance along the arm.
    for &bone,i in bones {
        let u = sqrt(squared[i]-nearest)/bone.radius;
        if u >= 1 { continue; }
        // Relative score against the nearest (score 1). When two links
        // meet the normalized pair follows a cubic smoothstep through 50%.
        let t = 0.25*(1-u)*(1-u)*(2+u);
        mix.shares.push(Share { bone.joint,t/(1-t) });
    }
}

// Starter weights in metres for a body::build biped. Restrict a garment
// with allow_joints or paint exact rest positions using corrections.
fn biped(dst: Binding&, actor: const rig::Skeleton&, ids: body::Ids, rest: const Mesh&,
         settings: Settings = Settings { warn_distance:0.2 }, allow_joints: const i32[:] = [],
         corrections: const Correction[:] = [], blend: f32 = 0.35) -> const u8[:] {
    let count = actor.joints.len;
    if count == 0 || count > 65536 || rest.positions.len == 0 { return "expected a biped and rest vertices"; }
    if !valid_settings(settings,count) || !(blend > 0 && blend <= 0.5) {
        return "invalid biped weighting limits, inspection joint or blend width";
    }
    var bones: Envelope[>..] = [];
    let problem = envelopes(bones,actor,ids,blend);
    if problem != "" { return problem; }
    var fixes = dictionary<shell::Position,i64> {};
    let issue = prepare_envelopes(bones,fixes,count,rest,allow_joints,corrections);
    if issue != "" { return issue; }
    clear_binding(dst);
    for p in rest.positions {
        var record = Report {};
        var mix = Blend {};
        let fix = fixes.get(shell::Position { p });
        if fix {
            record.status = Status.Corrected;
            accumulate(mix,corrections[fix].value,1.0);
        } else {
            project_envelopes(mix,record,bones[..],rig::pin_vector(p),settings);
        }
        add_sample(dst,record,mix,settings);
    }
    ""
}

// Prepare the entire selection and all manual edits before replacing a
// previous binding. A single edit covers every copy of a split vertex.
fn prepare_envelopes(bones: Envelope[>..]&, fixes: dictionary<shell::Position,i64>&, count: i64,
                     rest: const Mesh&, allow_joints: const i32[:], corrections: const Correction[:]) -> const u8[:] {
    if allow_joints.len > 0 {
        var selected: Envelope[>..] = [];
        for id in allow_joints {
            let before = selected.len;
            for e in selected { if id == e.joint { return "duplicate allowed joint"; } }
            for e in bones { if id == e.joint { selected.push(e); } }
            if selected.len == before { return "unknown allowed joint"; }
        }
        bones.clear();
        bones.append(selected);
    }
    for p in rest.positions { if !mesh_finite(p) { return "invalid rest position"; } }
    for &fix,i in corrections {
        if fix.vertex < 0 || fix.vertex >= rest.positions.len || !valid(fix.value,count) {
            return "invalid skin correction";
        }
        var normalized = rig::Weights {};
        let issue = rig::bind_vertex(fix.value,count,normalized);
        if issue != "" { return issue; }
        if !fixes.insert(shell::Position { rest.positions[fix.vertex] },i) {
            return "duplicate correction at the same rest position";
        }
    }
    ""
}

fn clear_binding(dst: Binding&) {
    dst.weights.clear();
    dst.reports.clear();
    dst.warnings = 0;
    dst.unmapped = 0;
    dst.degenerate_faces = 0;
}
