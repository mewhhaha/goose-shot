// glTF 2.0 animation channels modify node-local TRS and morph weights. All sampled
// state belongs to this one import, so seeking never depends on earlier poses.
namespace asset;
import .asset_morph;
import .trig;

struct AnimationSample { clip: i64 = -1, time: f32 = 0.0 }

struct NodePose {
    value: Transform = Transform {},
    translation: bool = false,
    rotation: bool = false,
    scale: bool = false,
    weights: i64 = -1,
}

struct Track {
    sampler: json::Node?,
    components: i64 = 0,
    value: float4 = float4_0,
    weights: i64 = -1,
    factor_width: i64 = 0,
    factor: float4 = float4_0,
}

fn animation_value(a: Stream, i: i64, components: i64) -> float4 {
    if components == 1 { return float4 { component_float(a,i*a.stride),0,0,0 }; }
    if components == 3 {
        let p = read3(a,i);
        return float4 { p.x,p.y,p.z,0 };
    }
    let at = a.stride*i;
    let n = component_width(a.component);
    float4 { component_float(a,at), component_float(a,at+n),
             component_float(a,at+2*n), component_float(a,at+3*n) }
}

// Shortest-arc quaternion interpolation for LINEAR rotations only. The
// caller normalizes the result, so the common sine divisor cancels.
fn rotation_arc(first: float4, last: float4, t: f32) -> float4 {
    let a = normalize(first);
    var b = normalize(last);
    if dot(a,b) < 0.0 { b = -b; }
    let c = clamp(dot(a,b),0.0,1.0);
    if c > 0.999999 { return lerp(a,b,t); }
    let angle = trig::atan2(sqrt(1.0 - c*c), c);
    a * trig::sin((1.0-t)*angle) + b * trig::sin(t*angle)
}

// Tangents are derivatives per second, including quaternion tangents.
// Preserve the signs and magnitudes supplied by the exporter.
fn hermite(a: float4, b: float4, outgoing: float4, incoming: float4,
           t: f32, seconds: f32) -> float4 {
    let t2 = t*t;
    let t3 = t2*t;
    a*(2.0*t3 - 3.0*t2 + 1.0) + outgoing*((t3 - 2.0*t2 + t)*seconds)
        + b*(3.0*t2 - 2.0*t3) + incoming*((t3 - t2)*seconds)
}

fn sample_track(item: json::Node?, views: const View[:], accessors: json::Node?[:],
                components: i64, time: f32, lanes: i64, weights: MorphWeights&, factor: bool = false) -> float4, const u8[:] {
    let field = json::member(item, "interpolation");
    let mode, is_string = json::as_string(field);
    let step = mode == "STEP";
    let cubic = mode == "CUBICSPLINE";
    if field && (!is_string || (!step && !cubic && mode != "LINEAR")) {
        return float4_0, "unsupported glTF animation interpolation";
    }
    var input: u8[>..] = [];
    var output: u8[>..] = [];
    let times = stream(views, accessors, integer(json::member(item, "input")), 1, input, StreamRole.Time);
    let data = stream(views, accessors, integer(json::member(item, "output")), components, output, StreamRole.Animation);
    let stride: i64 = if cubic { 3 } else { 1 };
    if times.count == 0 || data.count != times.count * stride * lanes || (cubic && times.count < 2) {
        return float4_0, "invalid glTF animation accessor type or key count";
    }

    // Validate the entire stream even at a clamped endpoint. Track the
    // left key during this scan. Exact STEP keys belong to the new step.
    var previous: f32 = -1.0;
    var left = 0;
    for i in times.count {
        let t = component_float(times, i*times.stride);
        if !finite(t) || t < 0.0 || t <= previous {
            return float4_0, "glTF animation times must be finite, nonnegative and strictly increasing";
        }
        if t <= time { left = i; }
        previous = t;
    }
    let rotation = components == 4 && !factor;
    // Byte quantization allows larger norm errors than shorts or floats.
    let tolerance: f32 = if component_width(data.component) == 1 { 0.03 } else { 0.001 };
    for i in data.count {
        let q = animation_value(data,i,components);
        if !finite(xyz(q)) || !finite(q.w) { return float4_0, "non-finite glTF animation value"; }
        if factor && (!cubic || i%3 == 1) && !valid_color(q) {
            return float4_0,"glTF material key outside [0,1]";
        }
        if rotation && (!cubic || i % 3 == 1) {
            if abs(length_sq(q) - 1.0) > tolerance { return float4_0, "invalid glTF rotation key"; }
        }
    }

    // glTF weight keys pack one SCALAR per target. Each CUBICSPLINE
    // tangent is itself a complete vector of those weights.
    let at = (left*stride + (if cubic { 1 } else { 0 }))*lanes;
    let start = component_float(times,left*times.stride);
    var duration: f32 = 0.0;
    var t: f32 = 0.0;
    if !step && time > start && left+1 < times.count {
        duration = component_float(times,(left+1)*times.stride) - start;
        t = (time - start) / duration;
    }
    for lane in lanes {
        let i = at+lane;
        var value = animation_value(data,i,components);
        if duration > 0.0 {
            let end = animation_value(data,i+stride*lanes,components);
            if cubic {
                let outgoing = animation_value(data,i+lanes,components);
                let incoming = animation_value(data,i+2*lanes,components);
                value = hermite(value,end,outgoing,incoming,t,duration);
            } else if rotation {
                value = rotation_arc(value,end,t);
            } else {
                value = value*(1.0-t) + end*t;
            }
        }
        if !finite(xyz(value)) || !finite(value.w) { return float4_0, "glTF animation overflow"; }
        if rotation {
            let n = length_sq(value);
            if !finite(n) || n < 1e-20 { return float4_0, "undefined glTF animation rotation"; }
            value = normalize(value);
        }
        if components != 1 { return value, ""; }
        weights.push(value.x);
    }
    return float4_0, "";
}

fn factor_target(path: const u8[:]) -> MaterialTarget,bool {
    let bad = MaterialTarget { -1,MaterialProperty.BaseColor };
    let prefix = "/materials/";
    if path.len <= prefix.len || path[..prefix.len] != prefix { return bad,false; }
    var end = prefix.len;
    var index: i64 = 0;
    while end < path.len && path[end] >= '0' && path[end] <= '9' {
        if end-prefix.len >= 10 { return bad,false; }
        index = index*10+(path[end]-'0');
        end++;
    }
    if end == prefix.len || (end > prefix.len+1 && path[prefix.len] == '0') { return bad,false; }
    for property in [MaterialProperty.BaseColor,MaterialProperty.Emission] {
        if path[end..] == factor_path(property) { return MaterialTarget { index,property },true; }
    }
    return bad,false;
}

// Keep RGBA out of quaternion interpolation. A VEC4 can be shared
// between a rotation and a color, which have different sampling rules.
fn sample_factor(s: Scene&, source: json::Node?[:], pointer: const u8[:], seen: u8[:],
                 track: Track&, views: const View[:], accessors: json::Node?[:],
                 time: f32) -> const u8[:] {
    let target,ok = factor_target(pointer);
    if !ok {
        var label: u8[..120] = [];
        for c in pointer[..min(pointer.len,120)] { label.push(if c >= 32 && c <= 126 { c } else { '?' }); }
        return factor_diagnostic(str("unsupported KHR_animation_pointer material property ",label[..]));
    }
    let id = target.material;
    if id >= source.len || id >= s.materials.len { return factor_issue(target,"index out of range"); }
    let base = target.property == MaterialProperty.BaseColor;
    let bit: u8 = if base { 1 } else { 2 };
    if (seen[id] & bit) != 0 { return factor_issue(target,"duplicate animation target"); }
    seen[id] = seen[id] | bit;
    let node = source[id];
    let field = if base { json::member(json::member(node,"pbrMetallicRoughness"),"baseColorFactor") }
                else { json::member(node,"emissiveFactor") };
    if !field { return factor_issue(target,"missing target property"); }
    // Sample a shared curve once. Apply each destination's own strength
    // afterwards and keep this cache independent of TRS interpolation.
    let width: i64 = if base { 4 } else { 3 };
    if track.factor_width == 0 {
        var dummy: MorphWeights = [];
        let value,issue = sample_track(track.sampler,views,accessors,width,time,1,dummy,true);
        if issue.len != 0 { return factor_issue(target,issue); }
        if !valid_color(value) { return factor_issue(target,"sample outside [0,1]"); }
        track.factor = value;
        track.factor_width = width;
    } else if width != track.factor_width {
        return factor_issue(target,"incompatible material sampler width");
    }
    let q = track.factor;
    let m .= s.materials[id];
    if base {
        if m.unlit_base { m.emission = xyz(q); }
        else { m.albedo = xyz(q); }
        m.alpha = q.w;
    } else {
        if m.unlit_base { return factor_issue(target,"unlit materials use base color"); }
        let ext = json::member(json::member(node,"extensions"),"KHR_materials_emissive_strength");
        let strength = scalar(json::member(ext,"emissiveStrength"),1.0);
        m.emission = xyz(q)*strength;
        if !finite(m.emission) { return factor_issue(target,"emission overflow"); }
    }
    ""
}

fn sample_clip(s: Scene&, root: json::Node&, sample: AnimationSample, nodes: json::Node?[:],
               views: const View[:], accessors: json::Node?[:], poses: NodePose[>..]&,
               meshes: const Span[:], weights: MorphWeights[>..]&) -> const u8[:] {
    let list = json::member(root, "animations");
    if sample.clip >= array_len(list) { return "glTF animation index out of bounds"; }
    var clip = array_first(list);
    for i in sample.clip { if clip { clip .= clip.next; } }
    var tracks: Track[>..] = [];
    var item = array_first(json::member(clip, "samplers"));
    while item {
        if !object(item) { return "invalid glTF animation sampler"; }
        tracks.push(Track { sampler: item });
        item .= item.next;
    }
    poses.resize(nodes.len, NodePose {});
    var channel = array_first(json::member(clip, "channels"));
    var used = false;
    var materials: json::Node?[>..] = [];
    var seen: u8[>..] = [];
    while channel {
        let target = json::member(channel, "target");
        let index = integer(json::member(channel, "sampler"));
        if !object(target) || index < 0 || index >= tracks.len { return "invalid glTF animation channel"; }
        let id = integer(json::member(target, "node"));
        let path, ok = json::as_string(json::member(target, "path"));
        channel .= channel.next;
        let ext = json::member(json::member(target,"extensions"),"KHR_animation_pointer");
        if ext || path == "pointer" {
            let pointer,valid = json::as_string(json::member(ext,"pointer"));
            if path != "pointer" || id != -1 || !valid { return "invalid glTF animation pointer target"; }
            if materials.len == 0 {
                var m = array_first(json::member(root,"materials"));
                while m { materials.push(m); m .= m.next; }
                seen.resize(materials.len,0);
            }
            let err = sample_factor(s,materials,pointer,seen,tracks[index],views,accessors,sample.time);
            if err.len > 0 { return err; }
            used = true;
            continue;
        }
        // Core glTF ignores channels without a target node.
        if id == -1 { continue; }
        if id < 0 || id >= nodes.len { return "glTF animation target node out of bounds"; }
        let morph = path == "weights";
        if !ok || (!morph && path != "translation" && path != "rotation" && path != "scale") {
            return "unsupported glTF animation target";
        }
        var lanes = 1;
        if morph {
            let mesh = integer(json::member(nodes[id],"mesh"));
            if mesh < 0 || mesh >= meshes.len || meshes[mesh].targets == 0 {
                return "glTF weight channel needs a mesh with morph targets";
            }
            lanes = meshes[mesh].targets;
        } else if json::member(nodes[id], "matrix") { return "glTF animation cannot target a matrix node"; }
        let pose .= poses[id];
        if (path == "translation" && pose.translation) || (path == "rotation" && pose.rotation) ||
           (path == "scale" && pose.scale) || (morph && pose.weights >= 0) {
            return "duplicate glTF animation target";
        }

        // A sampler can drive multiple nodes. Read and validate it just once.
        let width: i64 = if morph { 1 } else if path == "rotation" { 4 } else { 3 };
        let track .= tracks[index];
        if track.components == 0 {
            var w: MorphWeights = [];
            let value, problem = sample_track(track.sampler, views, accessors, width, sample.time, lanes, w);
            if problem.len != 0 { return problem; }
            track.components = width;
            track.value = value;
            if morph {
                track.weights = weights.len;
                weights.push(w);
            }
        } else if track.components != width || (morph && weights[track.weights].len != lanes) {
            return "incompatible glTF animation targets";
        }
        let q = track.value;
        if morph {
            pose.weights = track.weights;
        } else if path == "rotation" {
            pose.rotation = true;
            pose.value.rotation = floatq { q.x,q.y,q.z,q.w };
        } else if path == "translation" {
            pose.translation = true;
            pose.value.translation = xyz(q);
        } else {
            pose.scale = true;
            pose.value.scale = xyz(q);
        }
        used = true;
    }
    if !used { return "glTF animation has no supported node channels"; }
    return "";
}
