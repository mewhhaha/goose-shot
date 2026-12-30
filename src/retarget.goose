// Transfer bind-relative world rotations to a new rig, then apply
// independent, authored world-space contacts on its two-bone legs.
namespace retarget;
import .joint_path;
import dictionary;

struct Rule { source: const u8[:], target: const u8[:], required: bool = true }
struct Settings { root_scale: f32 = 1.0, match_names: bool = true }
struct Diagnostic { message: const u8[:] = "", rule: i64 = -1, joint: i32 = -1 }
root struct Mapping {
    sources: i32[>..] = [], // one source ID per target joint, -1 for bind
    source_count: i64 = 0,
    root_scale: f32 = 1,
}
struct Candidate { target: i32, sources: i64 = 0 }

fn build(out: Mapping&, source: const rig::Skeleton&, source_names: const u8[:][:],
         target: const rig::Skeleton&, target_names: const u8[:][:],
         rules: const Rule[:] = [], settings: Settings = Settings {}) -> Diagnostic {
    if source_names.len != source.joints.len || target_names.len != target.joints.len ||
       !is_finite(settings.root_scale) || settings.root_scale < 0.0 {
        return Diagnostic { "expected one name per joint and a nonnegative root scale" };
    }
    var links: i32[>..] = [];
    var claimed: bool[>..] = [];
    links.resize(target_names.len,-1);
    claimed.resize(source_names.len,false);
    var count = 0;
    for &rule,i in rules {
        let a = joint_path::find(source,source_names,rule.source);
        let b = joint_path::find(target,target_names,rule.target);
        if a == -2 { return Diagnostic { "ambiguous source joint",i }; }
        if b == -2 { return Diagnostic { "ambiguous target joint",i }; }
        if !rule.required && (a < 0 || b < 0) {
            if a >= 0 { claimed[a] = true; }
            continue;
        }
        if a < 0 { return Diagnostic { "missing source joint",i }; }
        if b < 0 { return Diagnostic { "missing target joint",i }; }
        if claimed[a] || links[b] >= 0 { return Diagnostic { "duplicate joint assignment",i }; }
        claimed[a] = true;
        links[b] = a;
        count++;
    }
    if settings.match_names {
        // Index only names left after the explicit path overrides. Count
        // candidates first so diagnostics still follow source joint order.
        var names = dictionary<const u8[:],Candidate> {};
        for name,j in target_names {
            if links[j] >= 0 || name.len == 0 { continue; }
            let entry .= names.get_or_insert(name,Candidate { j as i32 });
            if entry.target != j { entry.target = -2; }
        }
        for name,i in source_names {
            if claimed[i] || name.len == 0 { continue; }
            let entry = names.get(name);
            if entry { entry.sources++; }
        }
        for name,i in source_names {
            if claimed[i] || name.len == 0 { continue; }
            let entry = names.get(name);
            if !entry { continue; }
            if entry.target < 0 { return Diagnostic { "ambiguous target name",-1,i as i32 }; }
            if entry.sources > 1 { return Diagnostic { "ambiguous source name",-1,i as i32 }; }
            links[entry.target] = i as i32;
            count++;
        }
    }
    if count == 0 { return Diagnostic { "no matching joints" }; }
    out.sources.clear();
    out.sources.append(links);
    out.source_count = source_names.len;
    out.root_scale = settings.root_scale;
    Diagnostic {}
}

fn apply(target: rig::Skeleton&, source: const rig::Skeleton&, map: const Mapping&) -> const u8[:] {
    if source.joints.len != map.source_count || target.joints.len != map.sources.len ||
       map.sources.len == 0 { return "mapping does not match these joint counts"; }
    for id,i in map.sources {
        if id < -1 || id >= source.joints.len { return "invalid mapped joint"; }
        if id >= 0 && target.joints[i].parent < 0 && source.joints[id].parent < 0 {
            let src .= source.joints[id];
            let step = rotate(src.bind.rotation,src.delta.translation)*map.root_scale;
            let local = rotate(conjugate(target.joints[i].bind.rotation),step);
            if !mesh_finite(local) { return "root motion out of range"; }
        }
    }
    for &dst,i in target.joints {
        let parent = if dst.parent < 0 { floatq_identity } else { target.joints[dst.parent].world.rotation };
        let base = normalize(mul(parent,dst.bind.rotation));
        var delta = rig::Pose {};
        let id = map.sources[i];
        if id >= 0 {
            let src .= source.joints[id];
            // real = source world * inverse(source bind world). Apply it
            // to the target's own bind axes, including intervening helpers.
            let goal = mul(src.real,conjugate(dst.inverse_bind.rotation));
            delta.rotation = normalize(mul(conjugate(base),goal));
            if src.parent < 0 && dst.parent < 0 {
                let step = rotate(src.bind.rotation,src.delta.translation)*map.root_scale;
                delta.translation = rotate(conjugate(dst.bind.rotation),step);
            }
        }
        dst.delta = delta;
        // Only the parent orientation is needed during this pass.
        dst.world.rotation = normalize(mul(base,delta.rotation));
    }
    rig::evaluate(target);
    ""
}

struct Contact {
    foot: i32,
    start: f32,
    end: f32,
    anchor: float3,
    pole: float3,
    release: f32 = 0,
}
enum Status { Inactive, Planted, Releasing, Unreachable, Invalid }
struct Result {
    status: Status,
    weight: f32 = 0,
    residual: f32 = 0, // actual distance from the world-space anchor
    solve_error: f32 = 0, // before intentional release
}

// Reapply the unplanted pose before each sample. A rigid placement locates
// the entire character in the world. The foot keeps its original heading.
fn plant(target: rig::Skeleton&, contact: Contact, time: f32,
         placement: rig::Pose = rig::Pose {}, tolerance: f32 = 0.01) -> Result {
    let bad = Result { Status.Invalid };
    let foot = contact.foot;
    if foot < 0 || foot >= target.joints.len || !mesh_finite(contact.anchor) ||
       !mesh_finite(contact.pole) || !is_finite(time) || !is_finite(contact.start) ||
       !is_finite(contact.end) || contact.start >= contact.end ||
       !is_finite(contact.release) || contact.release < 0 || !is_finite(contact.end+contact.release) ||
       !mesh_finite(placement.translation) || !mesh_positive(length_sq(placement.rotation)) ||
       !is_finite(tolerance) || tolerance < 0 { return bad; }
    let knee = target.joints[foot].parent;
    if knee < 0 { return bad; }
    let hip = target.joints[knee].parent;
    if hip < 0 { return bad; }
    if time < contact.start || time >= contact.end+contact.release { return Result { Status.Inactive }; }
    let inv = conjugate(normalize(placement.rotation));
    let anchor = rotate(inv,contact.anchor-placement.translation);
    let pole = rotate(inv,contact.pole-placement.translation);
    if !mesh_finite(anchor) || !mesh_finite(pole) { return bad; }
    let high = target.joints[hip].delta;
    let low = target.joints[knee].delta;
    let heading = target.joints[foot].world.rotation;
    let reached = rig::reach(target,foot,anchor,pole);
    let error = distance(target.joints[foot].world.translation,anchor);
    var weight: f32 = 1;
    if time > contact.end {
        weight = 1.0-ease((time-contact.end)/contact.release,Ease.Smooth);
        target.joints[hip].delta = rig::interpolate(high,target.joints[hip].delta,weight);
        target.joints[knee].delta = rig::interpolate(low,target.joints[knee].delta,weight);
        rig::evaluate(target);
    }
    rig::orient(target,foot,heading);
    let residual = distance(target.joints[foot].world.translation,anchor);
    let status = if !reached || error > tolerance { Status.Unreachable }
                 else if time >= contact.end { Status.Releasing } else { Status.Planted };
    Result { status,weight,residual,error }
}
