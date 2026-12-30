// One sampled transform clip. Node indices follow write_instances order,
// even when several nodes share one mesh and one material variant.
namespace asset;
import .scene_nodes;
import .events;
import .material_keys;

struct TransformTarget { node: i64, path: const u8[:] }
struct TransformClip {
    times: const f32[:] = [],
    poses: const Transform[:] = [],
    targets: const TransformTarget[:] = [],
    name: const u8[:] = "",
    materials: MaterialKeys = MaterialKeys {},
}

// Divide by the largest component first so squaring a finite, nonzero
// quaternion cannot overflow or underflow during normalization.
fn key_rotation(q: floatq) -> floatq {
    let peak = max(max(abs(q.x),abs(q.y)),max(abs(q.z),abs(q.w)));
    normalize(q / peak)
}

fn transform_targets(s: const Scene&, times: const f32[:], poses: const Transform[:],
                     targets: TransformTarget[>..]&, match_start: bool = true, allow_still: bool = false) -> const u8[:] {
    if times.len < 2 { return "glTF animation needs at least two samples"; }
    var nodes: SceneNode[>..] = [];
    let problem = node_table(s,nodes);
    if problem.len > 0 { return problem; }
    let stride = nodes.len;
    if stride == 0 || poses.len % times.len != 0 || poses.len / times.len != stride {
        return "glTF animation needs one local transform per node per sample";
    }
    for t,i in times {
        if !finite(t) || (i == 0 && t != 0.0) || (i > 0 && t <= times[i-1]) {
            return "glTF animation times must start at zero and increase strictly in finite seconds";
        }
    }
    for node in stride {
        let base .= nodes[node].local;
        let initial = key_rotation(base.rotation);
        var moved = false;
        var turned = false;
        var scaled = false;
        for frame in times.len {
            let p .= poses[frame*stride+node];
            let q = p.rotation;
            if !finite(p.translation) || !finite(p.scale) || p.scale.x == 0.0 ||
               p.scale.y == 0.0 || p.scale.z == 0.0 {
                return "glTF animation needs finite transforms and nonzero scale axes";
            }
            if !finite(q.x) || !finite(q.y) || !finite(q.z) || !finite(q.w) ||
               (q.x == 0.0 && q.y == 0.0 && q.z == 0.0 && q.w == 0.0) {
                return "glTF animation needs finite, nonzero rotations";
            }
            moved = moved || p.translation != base.translation;
            scaled = scaled || p.scale != base.scale;
            if !turned {
                // Both signs encode the same orientation. Comparing the
                // components also detects tiny moves whose dot rounds to 1.
                let r = key_rotation(q);
                turned = r != initial && r != -initial;
            }
            if match_start && frame == 0 && (moved || turned || scaled) {
                return "glTF animation must start at the base scene pose";
            }
            // An axis sign change would pass through a singular transform
            // during LINEAR interpolation, even with valid endpoint scales.
            if (p.scale.x < 0.0) != (base.scale.x < 0.0) ||
               (p.scale.y < 0.0) != (base.scale.y < 0.0) ||
               (p.scale.z < 0.0) != (base.scale.z < 0.0) {
                return "glTF animation cannot change the sign of a scale axis";
            }
        }
        if scaled && nodes[node].physics_root { return "physics body cannot animate scale"; }
        if moved { targets.push(TransformTarget { node, "translation" }); }
        if turned { targets.push(TransformTarget { node, "rotation" }); }
        if scaled { targets.push(TransformTarget { node, "scale" }); }
    }
    if targets.len == 0 && !allow_still { return "glTF animation is stationary (no instance transforms change)"; }
    return "";
}

// A logical joint and its glTF bone reference one sampler. Duplication
// is confined to the channel targets, never the animation payload.
fn write_transform_channel(text: u8[>..]&, sampler: i64, node: i64, path: const u8[:], mirror: const i64[:]) {
    format(text,"{\"sampler\":",sampler,",\"target\":{\"node\":",node,",\"path\":\"",path,"\"}}");
    if node < mirror.len && mirror[node] >= 0 {
        format(text,",{\"sampler\":",sampler,",\"target\":{\"node\":",mirror[node],",\"path\":\"",path,"\"}}");
    }
}

// Insert one shared time accessor and one tightly packed output per channel
// after the tangent streams. Image views follow, with no accessor or target.
fn write_tracks(text: u8[>..]&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
                s: const Scene&, clip: TransformClip, view: i64&, fixed_root: i64 = -1, strengths: const f32[:] = [],
                mirror: const i64[:] = []) -> bool {
    let count = clip.times.len;
    // Each mesh has four accessors and two views. A tangent adds one of each.
    let input = view + 2*s.meshes.len;
    if count > (1500000000 - bin.len) / 4 { return false; }
    format(views, ",{\"buffer\":0,\"byteOffset\":", bin.len, ",\"byteLength\":", 4*count, "}");
    format(acc, ",{\"bufferView\":", view, ",\"componentType\":5126,\"count\":", count,
           ",\"type\":\"SCALAR\",\"min\":[0],\"max\":[", clip.times[count-1], "]}");
    bin.append(bytes_of(clip.times));
    view++;

    if clip.name.len > 0 {
        text.append("\"name\":");
        json::format_string(text,clip.name);
        text.push(',');
    }
    text.append("\"samplers\":[");
    for &target,i in clip.targets {
        if i != 0 { text.push(','); }
        format(text, "{\"input\":", input, ",\"output\":", input+1+i, ",\"interpolation\":\"LINEAR\"}");
        let rotation = target.path == "rotation";
        let translation = target.path == "translation";
        let size = count * (if rotation { 16 } else { 12 });
        if bin.len + size > 1500000000 { return false; }
        format(views, ",{\"buffer\":0,\"byteOffset\":", bin.len, ",\"byteLength\":", size, "}");
        format(acc, ",{\"bufferView\":", view, ",\"componentType\":5126,\"count\":", count,
               ",\"type\":\"", if rotation { "VEC4" } else { "VEC3" }, "\"}");
        view++;
        // Wasm stores float3 and floatq as packed little-endian floats.
        var previous = floatq_identity;
        for frame in count {
            let p .= clip.poses[frame*(clip.poses.len/count)+target.node];
            if rotation {
                var q = key_rotation(p.rotation);
                if frame > 0 && dot(previous,q) < 0.0 { q = -q; }
                bin.append(bytes_of([q]));
                previous = q;
            } else {
                let v = if !translation { p.scale }
                        else if target.node == fixed_root { clip.poses[fixed_root].translation }
                        else { p.translation };
                bin.append(bytes_of([v]));
            }
        }
    }
    let keys = clip.materials;
    for target,i in keys.targets {
        let index = clip.targets.len+i;
        if index != 0 { text.push(','); }
        format(text,"{\"input\":",input,",\"output\":",input+1+index,",\"interpolation\":\"LINEAR\"}");
        let base = target.property == MaterialProperty.BaseColor;
        let size = count*(if base { 16 } else { 12 });
        if size > 1500000000-bin.len { return false; }
        format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",size,"}");
        format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",count,
               ",\"type\":\"",if base { "VEC4" } else { "VEC3" },"\"}");
        view++;
        for f in count {
            let value = keys.values[f*keys.targets.len+i];
            if base { bin.append(bytes_of([value])); }
            else {
                let rgb0 = xyz(value)/strengths[target.material];
                bin.append(bytes_of([rgb0]));
            }
        }
    }
    text.append("],\"channels\":[");
    for &target,i in clip.targets {
        if i != 0 { text.push(','); }
        write_transform_channel(text,i,target.node,target.path,mirror);
    }
    for target,i in keys.targets {
        let index = clip.targets.len+i;
        if index != 0 { text.push(','); }
        format(text,"{\"sampler\":",index,",\"target\":{\"path\":\"pointer\",",
               "\"extensions\":{\"KHR_animation_pointer\":{\"pointer\":\"/materials/",
               target.material,factor_path(target.property),"\"}}}}");
    }
    text.push(']');
    return true;
}

// Reuse the union of animated channels across all actions. In particular,
// Idle must reset the walking root even if it is stationary in Idle.
fn write_actions(text: u8[>..]&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
                 s: const Scene&, clip: TransformClip, actions: const ActionRange[:],
                 view: i64&, mirror: const i64[:] = []) -> const u8[:] {
    if clip.times.len < 2 { return "actions require at least two sampled poses"; }
    let stride = clip.poses.len/clip.times.len;
    text.append(",\"animations\":[");
    var times: f32[>..] = [];
    for &a,i in actions {
        if !events::valid_text(a.name) { return "invalid UTF-8 action name"; }
        if a.name.len == 0 { return "action needs a name"; }
        for earlier in actions[..i] {
            if earlier.name == a.name { return "duplicate action name"; }
        }
        if a.first < 0 || a.last <= a.first || a.last >= clip.times.len { return "invalid action key range"; }
        if a.root < 0 || a.root >= stride { return "invalid action root node"; }
        if i != 0 { text.push(','); }
        text.append("{\"name\":");
        json::format_string(text,a.name);
        format(text,",\"extras\":{\"goose_motion\":{\"version\":1,\"root\":",a.root,
               ",\"loop\":",if a.looped { "true" } else { "false" },
               ",\"mode\":\"",if a.extract { "extracted" } else { "baked" },"\"");
        let poses = clip.poses[a.first*stride..(a.last+1)*stride];
        let start = poses[a.root].translation;
        times.clear();
        if a.extract { text.append(",\"samples\":["); }
        for k in a.first..a.last+1 {
            let time = clip.times[k]-clip.times[a.first];
            if times.len != 0 && time <= times[times.len-1] { return "action times collapse at float precision"; }
            times.push(time);
            let d = clip.poses[k*stride+a.root].translation-start;
            if !finite(d) { return "action displacement exceeds float range"; }
            if a.extract {
                if k > a.first { text.push(','); }
                format(text,"[",time,",",d.x,",",d.y,",",d.z,"]");
            }
            if k == a.last {
                if a.extract { text.push(']'); }
                format(text,",\"displacement\":[",d.x,",",d.y,",",d.z,"]}},");
            }
        }
        // Even a stationary glTF clip needs a channel. Keep it on the
        // selected root so a rig's armature or a separate prop stays free.
        let hold = [TransformTarget { a.root,"translation" }];
        let targets = if clip.targets.len == 0 { hold[..] } else { clip.targets };
        let local = TransformClip { times[..],poses,targets };
        if !write_tracks(text,bin,views,acc,s,local,view,if a.extract { a.root } else { -1 },[],mirror) {
            return "glTF actions exceed the buffer limit";
        }
        text.push('}');
    }
    text.push(']');
    return "";
}
