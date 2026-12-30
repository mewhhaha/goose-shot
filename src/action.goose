// Reusable joint-local action tracks. Mix the poses in the bind frame,
// then evaluate the hierarchy once and skin once per final pose.
namespace action;
import .rig;

enum Channel { Pose, Translation, Rotation }
struct Track { joint: i32, channel: Channel, first: i64, count: i64 }
root struct Clip {
    tracks: Track[>..] = [],
    keys: Key<rig::Pose>[>..] = [],
    joints: i64 = 0,
    duration: f32 = 0.0,
}

root struct Pose {
    deltas: rig::Pose[>..] = [],
    scratch: rig::Pose[>..] = [],
}

fn add(clip: Clip&, joint: i32, keys: const Key<rig::Pose>[:],
       channel: Channel = Channel.Pose) -> const u8[:] {
    if joint < 0 || keys.len == 0 { return "expected a joint and at least one key"; }
    for track in clip.tracks {
        if track.joint == joint && (channel == Channel.Pose || track.channel == Channel.Pose ||
                                    channel == track.channel) {
            return "duplicate joint channel";
        }
    }
    for &key,i in keys {
        if !is_finite(key.time) || key.time < 0 || (i > 0 && key.time <= keys[i-1].time) ||
           (channel != Channel.Rotation && !mesh_finite(key.value.translation)) ||
           (channel != Channel.Translation && !mesh_positive(length_sq(key.value.rotation))) {
            return "expected finite joint keys with increasing seconds and nonzero rotations";
        }
    }
    clip.tracks.push(Track { joint,channel,clip.keys.len,keys.len });
    for key in keys {
        var value = rig::Pose {};
        if channel != Channel.Rotation { value.translation = key.value.translation; }
        if channel != Channel.Translation { value.rotation = normalize(key.value.rotation); }
        clip.keys.push(Key<rig::Pose> { key.time,value,key.curve });
    }
    clip.joints = max(clip.joints,(joint as i64)+1);
    clip.duration = max(clip.duration,keys[keys.len-1].time);
    ""
}

fn at_time(clip: const Clip&, track: Track, time: f32) -> rig::Pose {
    let keys = clip.keys[track.first..track.first+track.count];
    if time <= keys[0].time { return keys[0].value; }
    if time >= keys[keys.len-1].time { return keys[keys.len-1].value; }
    var a = 0;
    var b = keys.len-1;
    while a+1 < b {
        let mid = a+(b-a)/2;
        if time < keys[mid].time { b = mid; } else { a = mid; }
    }
    let t = ease(ramp(time,keys[a].time,keys[b].time),keys[a].curve);
    rig::interpolate(keys[a].value,keys[b].value,t)
}

fn read(out: rig::Pose[>..]&, count: i64, clip: const Clip&, time: f32) {
    out.clear();
    out.resize(count,rig::Pose {});
    for track in clip.tracks {
        let next = at_time(clip,track,time);
        if track.channel != Channel.Translation { out[track.joint].rotation = next.rotation; }
        if track.channel != Channel.Rotation { out[track.joint].translation = next.translation; }
    }
}

// Ignore the skeleton's previous edits. Missing base channels use identity
// deltas, so sampling at a time never depends on earlier frames.
fn sample(out: Pose&, skeleton: const rig::Skeleton&, clip: const Clip&, time: f32) -> const u8[:] {
    if clip.joints > skeleton.joints.len || !is_finite(time) { return "invalid clip joint or time"; }
    read(out.deltas,skeleton.joints.len,clip,time);
    ""
}

fn valid_weight(value: f32) -> bool { value >= 0.0 && value <= 1.0 }

// A full crossfade blends every channel toward the second base action.
// A missing destination channel therefore fades back to rest.
fn crossfade(out: Pose&, clip: const Clip&, time: f32, weight: f32) -> const u8[:] {
    if clip.joints > out.deltas.len || !is_finite(time) || !valid_weight(weight) {
        return "invalid crossfade joint, time or weight";
    }
    if weight == 0.0 { return ""; }
    if weight == 1.0 {
        read(out.deltas,out.deltas.len,clip,time);
        return "";
    }
    read(out.scratch,out.deltas.len,clip,time);
    for &delta,i in out.deltas { delta = rig::interpolate(delta,out.scratch[i],weight); }
    ""
}

// Resolve sparse layers only on authored components. Additive translation
// uses bind coordinates. A rotation offset follows the current local axes.
fn layer(out: Pose&, clip: const Clip&, time: f32, weight: f32, mask: const f32[:],
         relative: bool, reference: f32) -> const u8[:] {
    if clip.joints > out.deltas.len || !is_finite(time) || !is_finite(reference) ||
       !valid_weight(weight) || (mask.len != 0 && mask.len != out.deltas.len) {
        return "invalid layer joint, time, weight or mask length";
    }
    for w in mask { if !valid_weight(w) { return "mask weights must be in [0,1]"; } }
    for track in clip.tracks {
        let blend = if mask.len == 0 { weight } else { weight*mask[track.joint] };
        if blend == 0.0 { continue; }
        let base .= out.deltas[track.joint];
        let value = at_time(clip,track,time);
        var target = value;
        if relative {
            let ref = at_time(clip,track,reference);
            let change = mul(conjugate(ref.rotation),value.rotation);
            target.rotation = normalize(mul(base.rotation,change));
            target.translation = base.translation+(value.translation-ref.translation);
        }
        let next = if blend == 1.0 { target } else { rig::interpolate(base,target,blend) };
        if track.channel != Channel.Translation { base.rotation = next.rotation; }
        if track.channel != Channel.Rotation { base.translation = next.translation; }
    }
    ""
}

fn overlay(out: Pose&, clip: const Clip&, time: f32, weight: f32 = 1.0,
           mask: const f32[:] = []) -> const u8[:] {
    layer(out,clip,time,weight,mask,false,0.0)
}

fn additive(out: Pose&, clip: const Clip&, time: f32, reference: f32, weight: f32 = 1.0,
            mask: const f32[:] = []) -> const u8[:] {
    layer(out,clip,time,weight,mask,true,reference)
}

fn apply(skeleton: rig::Skeleton&, pose: const Pose&) -> const u8[:] {
    if pose.deltas.len != skeleton.joints.len { return "expected one local pose per joint"; }
    for delta in pose.deltas {
        if !mesh_finite(delta.translation) || !mesh_positive(length_sq(delta.rotation)) {
            return "invalid local pose";
        }
    }
    for delta,i in pose.deltas { skeleton.joints[i].delta = delta; }
    rig::evaluate(skeleton);
    ""
}
