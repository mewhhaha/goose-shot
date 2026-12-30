// glTF 2.0 animation channels modify node-local TRS values. All sampled
// state belongs to this one import, so seeking never depends on earlier poses.
namespace asset;
import .asset_buffers;
import .trig;

struct AnimationSample { clip: i64 = -1, time: f32 = 0.0 }

struct NodePose {
    value: Transform = Transform {},
    translation: bool = false,
    rotation: bool = false,
    scale: bool = false,
}

struct Track {
    sampler: json::Node?,
    components: i64 = 0,
    value: float4 = float4_0,
}

fn animation_float(a: Stream, at: i64) -> f32 {
    // Quaternion channels can also use normalized bytes and shorts.
    if a.component == 5120 { return max(-1.0, (a.bytes[at] as! i8) / 127.0); }
    if a.component == 5121 { return a.bytes[at] / 255.0; }
    if a.component == 5122 { return max(-1.0, (binary::u16le(a.bytes,at) as! i16) / 32767.0); }
    if a.component == 5123 { return binary::u16le(a.bytes,at) / 65535.0; }
    binary::f32_of_bits(binary::u32le(a.bytes,at))
}

fn animation_value(a: Stream, i: i64, rotation: bool) -> float4 {
    if !rotation {
        let p = read3(a,i);
        return float4 { p.x,p.y,p.z,0 };
    }
    let at = a.stride*i;
    let n = component_width(a.component);
    float4 { animation_float(a,at), animation_float(a,at+n),
             animation_float(a,at+2*n), animation_float(a,at+3*n) }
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
                components: i64, time: f32) -> float4, const u8[:] {
    let field = json::member(item, "interpolation");
    let mode, is_string = json::as_string(field);
    let step = mode == "STEP";
    let cubic = mode == "CUBICSPLINE";
    if field && (!is_string || (!step && !cubic && mode != "LINEAR")) {
        return float4_0, "unsupported glTF animation interpolation";
    }
    var input: u8[>..] = [];
    var output: u8[>..] = [];
    let times = stream(views, accessors, integer(json::member(item, "input")), 1, input, true);
    let data = stream(views, accessors, integer(json::member(item, "output")), components, output, true);
    let stride: i64 = if cubic { 3 } else { 1 };
    if times.count == 0 || data.count != times.count * stride || (cubic && times.count < 2) {
        return float4_0, "invalid glTF animation accessor type or key count";
    }

    // Validate the entire stream even at a clamped endpoint. Track the
    // left key during this scan. Exact STEP keys belong to the new step.
    var previous: f32 = -1.0;
    var left = 0;
    for i in times.count {
        let t = animation_float(times, i*times.stride);
        if !finite(t) || t < 0.0 || t <= previous {
            return float4_0, "glTF animation times must be finite, nonnegative and strictly increasing";
        }
        if t <= time { left = i; }
        previous = t;
    }
    let rotation = components == 4;
    // Byte quantization allows larger norm errors than shorts or floats.
    let tolerance: f32 = if component_width(data.component) == 1 { 0.03 } else { 0.001 };
    for i in data.count {
        let q = animation_value(data,i,rotation);
        if !finite(xyz(q)) || !finite(q.w) { return float4_0, "non-finite glTF animation value"; }
        if rotation && (!cubic || i % 3 == 1) {
            if abs(length_sq(q) - 1.0) > tolerance { return float4_0, "invalid glTF rotation key"; }
        }
    }

    let at = left*stride + (if cubic { 1 } else { 0 });
    let start = animation_float(times,left*times.stride);
    var value = animation_value(data,at,rotation);
    if !step && time > start && left+1 < times.count {
        let duration = animation_float(times,(left+1)*times.stride) - start;
        let t = (time - start) / duration;
        let end = animation_value(data,at+stride,rotation);
        if cubic {
            let outgoing = animation_value(data,at+1,rotation);
            let incoming = animation_value(data,at+2,rotation);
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
    return value, "";
}

fn sample_clip(root: json::Node&, sample: AnimationSample, nodes: json::Node?[:],
               views: const View[:], accessors: json::Node?[:], poses: NodePose[>..]&) -> const u8[:] {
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
    while channel {
        let target = json::member(channel, "target");
        let index = integer(json::member(channel, "sampler"));
        if !object(target) || index < 0 || index >= tracks.len { return "invalid glTF animation channel"; }
        let id = integer(json::member(target, "node"));
        let path, ok = json::as_string(json::member(target, "path"));
        channel .= channel.next;
        // Core glTF ignores channels without a target node.
        if id == -1 { continue; }
        if id < 0 || id >= nodes.len { return "glTF animation target node out of bounds"; }
        if !ok || (path != "translation" && path != "rotation" && path != "scale") {
            return "glTF animation supports only translation, rotation and scale";
        }
        if json::member(nodes[id], "matrix") { return "glTF animation cannot target a matrix node"; }
        let pose .= poses[id];
        if (path == "translation" && pose.translation) || (path == "rotation" && pose.rotation) ||
           (path == "scale" && pose.scale) { return "duplicate glTF animation target"; }

        // A sampler can drive multiple nodes. Read and validate it just once.
        let width: i64 = if path == "rotation" { 4 } else { 3 };
        let track .= tracks[index];
        if track.components == 0 {
            let value, problem = sample_track(track.sampler, views, accessors, width, sample.time);
            if problem.len != 0 { return problem; }
            track.components = width;
            track.value = value;
        } else if track.components != width { return "incompatible glTF animation targets"; }
        let q = track.value;
        if path == "rotation" {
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
    if !used { return "glTF animation has no node transform channels"; }
    return "";
}
