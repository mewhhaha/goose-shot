namespace character;
import .character_model;

fn store(model: Model&, value: const u8[:]) -> Text {
    let name = Text { model.text.len,value.len };
    model.text.append(value);
    name
}

fn read_track(model: Model&, doc: const asset::Document&, sampler: json::Node?, node: i64,
              joint: i32, path: const u8[:], morphs: Span) -> const u8[:] {
    let shape = path == "weights";
    let folded = path == "scale" && !model.affine;
    let lanes = if shape { morphs.count } else { 1 };
    let components = if shape { 1 } else if path == "rotation" { 4 } else { 3 };
    if lanes <= 0 { return "missing morph targets for animated weights"; }
    let raw,_ = json::as_string(json::member(sampler,"interpolation"));
    let mode = if raw == "STEP" { Interpolation.Step } else if raw == "CUBICSPLINE" {
        Interpolation.CubicSpline
    } else { Interpolation.Linear };
    let stride: i64 = if mode == Interpolation.CubicSpline { 3 } else { 1 };
    let input_id = asset::integer(json::member(sampler,"input"));
    let output_id = asset::integer(json::member(sampler,"output"));
    let count = asset::attribute_count(doc.accessors,input_id);
    if count < 1 || count > (4194304-model.samples.len)/lanes {
        return "invalid or oversized editable animation track";
    }
    // Share validation with load_scene_at, including quantized channels,
    // quaternion key tolerances, interpolation and sparse accessors.
    var weights: asset::MorphWeights = [];
    let first,err = asset::sample_track(sampler,doc.views,doc.accessors,components,0,lanes,weights);
    if err.len > 0 { return err; }
    var a: u8[>..] = [];
    var b: u8[>..] = [];
    let times = asset::stream(doc.views,doc.accessors,input_id,1,a,asset::StreamRole.Time);
    let values = asset::stream(doc.views,doc.accessors,output_id,components,b,asset::StreamRole.Animation);
    let start = model.samples.len;
    for frame in count {
        let t = asset::component_float(times,times.stride*frame);
        for lane in lanes {
            let at = (frame*stride+stride/2)*lanes+lane;
            var key = Sample { t,asset::animation_value(values,at,components) };
            if stride == 3 {
                key.incoming = asset::animation_value(values,at-lanes,components);
                key.outgoing = asset::animation_value(values,at+lanes,components);
            }
            if folded {
                if xyz(key.value) != model.nodes[joint].local.scale || key.incoming != float4_0 ||
                   key.outgoing != float4_0 { return "animated joint scale needs character::load_affine"; }
            } else { model.samples.push(key); }
        }
    }
    if folded { return ""; }
    let property = if shape { Property.Weights } else if path == "scale" { Property.Scale }
                   else if components == 4 { Property.Rotation } else { Property.Translation };
    model.tracks.push(Track { node,joint,property,mode,start,count,morphs.first,lanes });
    ""
}

fn read_tracks(model: Model&, doc: const asset::Document&, nodes: json::Node?[:],
               ids: const i32[:], morphs: const Span[:]) -> Diagnostic {
    let list = json::member(doc.root,"animations");
    if list && asset::array_len(list) < 0 { return Diagnostic { "invalid glTF animation list" }; }
    var clip = asset::array_first(list);
    var seen: i64[>..] = [];
    seen.resize(4*ids.len,-1);
    while clip {
        let index = model.clips.len;
        let name,named = json::as_string(json::member(clip,"name"));
        if !named && json::member(clip,"name") {
            return Diagnostic { message:"invalid animation name",clip:index };
        }
        let start = model.tracks.len;
        var duration: f32 = 0;
        var samplers: json::Node?[>..] = [];
        var item = asset::array_first(json::member(clip,"samplers"));
        while item { samplers.push(item); item .= item.next; }
        var channel = asset::array_first(json::member(clip,"channels"));
        if !channel { return Diagnostic { message:"missing animation channels",clip:index }; }
        while channel {
            let target = json::member(channel,"target");
            let sampler = asset::integer(json::member(channel,"sampler"));
            let id = asset::integer(json::member(target,"node"));
            let path,_ = json::as_string(json::member(target,"path"));
            channel .= channel.next;
            if id == -1 { continue; }
            if id < 0 || id >= ids.len || sampler < 0 || sampler >= samplers.len {
                return Diagnostic { message:"invalid animation target or sampler",joint:id,clip:index };
            }
            let shape = path == "weights";
            if (shape && morphs[id].first < 0) || (!shape && ids[id] < 0) { continue; }
            if !shape && (json::member(nodes[id],"matrix") ||
               (path != "translation" && path != "rotation" && path != "scale")) {
                return Diagnostic { message:"invalid joint animation target",joint:id,clip:index };
            }
            let field = if shape { 3 } else if path == "scale" { 2 } else if path == "rotation" { 1 } else { 0 };
            if seen[4*id+field] == index {
                return Diagnostic { message:"duplicate animation target",joint:id,clip:index };
            }
            seen[4*id+field] = index;
            let err = read_track(model,doc,samplers[sampler],id,ids[id],path,morphs[id]);
            if err.len > 0 { return Diagnostic { message:err,joint:id,clip:index }; }
            if path != "scale" || model.affine { duration = max(duration,model.samples[model.samples.len-1].time); }
        }
        let label = store(model,name);
        model.clips.push(Clip { label,Span { start,model.tracks.len-start },duration });
        clip .= clip.next;
    }
    Diagnostic {}
}

fn read_value(model: const Model&, track: Track, lane: i64, time: f32) -> float4 {
    var lo = 0;
    var hi = track.count;
    while lo+1 < hi {
        let mid = lo + (hi-lo)/2;
        if time < model.samples[track.first+mid*track.width].time { hi = mid; }
        else { lo = mid; }
    }
    let a .= model.samples[track.first+lo*track.width+lane];
    if time <= a.time || hi == track.count || track.mode == Interpolation.Step { return a.value; }
    let b .= model.samples[track.first+hi*track.width+lane];
    let dt = b.time-a.time;
    let u = (time-a.time)/dt;
    if track.mode == Interpolation.CubicSpline {
        return asset::hermite(a.value,b.value,a.outgoing,b.incoming,u,dt);
    }
    if track.property == Property.Rotation { return asset::rotation_arc(a.value,b.value,u); }
    a.value*(1.0-u)+b.value*u
}

// A seek starts at the shared authored local transforms. Materialize
// bind-relative joint deltas so IK, prop placement and manual edits work.
fn sample(actor: rig::Skeleton&, model: const Model&, clip: i64, time: f32,
          weights: f32[:] = [], scales: float3[:] = []) -> Diagnostic {
    if !valid_scales(model,scales) { return Diagnostic { "invalid actor scale count" }; }
    if clip < 0 || clip >= model.clips.len || !is_finite(time) ||
       actor.joints.len != model.joints.len || (weights.len != 0 && weights.len != model.defaults.len) {
        return Diagnostic { message:"invalid clip, time or instance size",clip:clip };
    }
    var deltas: rig::Pose[>..] = [];
    deltas.resize(actor.joints.len,rig::Pose {});
    var lengths = rest_scales(model);
    var expressions: f32[>..] = [];
    expressions.append(model.defaults);
    let range = model.clips[clip].tracks;
    for track in model.tracks[range.first..range.first+range.count] {
        if track.property == Property.Weights && weights.len == 0 {
            return Diagnostic { message:"provide an array for animated morph weights",joint:track.node,clip:clip };
        }
        for lane in track.width {
            let value = read_value(model,track,lane,time);
            if !mesh_finite(xyz(value)) || !is_finite(value.w) {
                return Diagnostic { message:"animation overflow",joint:track.node,clip:clip };
            }
            if track.property == Property.Weights {
                expressions[track.lane+lane] = value.x;
                continue;
            }
            if track.property == Property.Scale {
                lengths[track.joint] = xyz(value);
                continue;
            }
            let joint .= model.joints[track.joint];
            let inverse = conjugate(joint.bind.rotation);
            if track.property == Property.Rotation {
                let q = floatq { value.x,value.y,value.z,value.w };
                if !mesh_positive(length_sq(q)) || length_sq(q) < 1e-20 {
                    return Diagnostic { message:"undefined animation rotation",joint:track.node,clip:clip };
                }
                deltas[track.joint].rotation = normalize(mul(inverse,normalize(q)));
            } else {
                let factor: f32 = if joint.parent < 0 { 1 } else { model.nodes[joint.parent].world_scale };
                let delta = rotate(inverse,xyz(value)*factor-joint.bind.translation);
                if !mesh_finite(delta) {
                    return Diagnostic { message:"joint translation overflow",joint:track.node,clip:clip };
                }
                deltas[track.joint].translation = delta;
            }
        }
    }
    for value,i in deltas { actor.joints[i].delta = value; }
    for &w,i in weights { w = expressions[i]; }
    for &s,i in scales { s = lengths[i]; }
    rig::evaluate(actor);
    Diagnostic {}
}
