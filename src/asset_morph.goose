// Morph weights are per mesh instance. Apply deltas in object space before
// normal generation, hierarchy composition and any shear baking.
namespace asset;
import .asset_buffers;

// One target per sample for short baked surface animations. This bounds
// the weight vector independently of the geometry and delta budgets.
let MAX_MORPH_TARGETS: i64 = 256;

type MorphWeights = f32[..MAX_MORPH_TARGETS];
struct Span { start: i64, end: i64, targets: i64, defaults: i64 }

fn read_weights(value: json::Node?, count: i64, dst: MorphWeights&) -> bool {
    if count == 0 || count > MAX_MORPH_TARGETS || array_len(value) != count { return false; }
    for i in count { dst.push(0.0); }
    return numbers(value,dst);
}

fn uv_accessor(attributes: json::Node?, coord: i64) -> i64 {
    if coord == 0 { return integer(json::member(attributes, "TEXCOORD_0")); }
    if coord == 1 { return integer(json::member(attributes, "TEXCOORD_1")); }
    var name: u8[>..] = [];
    format(name, "TEXCOORD_", coord);
    return integer(json::member(attributes, name));
}

fn attribute_count(accessors: json::Node?[:], id: i64) -> i64 {
    if id < 0 || id >= accessors.len { return -1; }
    integer(json::member(accessors[id],"count"))
}

// Tangent targets displace XYZ only. Keep the base handedness and wait
// until all deltas have contributed before projecting onto the normal plane.
fn apply_target(s: Scene&, range: MeshRange, attrs: json::Node?, target: json::Node?,
                coord: i64, weight: f32, views: const View[:], accessors: json::Node?[:], first_tangent: i64 = -1) -> const u8[:] {
    guard target else { return "missing glTF morph target"; }
    if !object(target) { return "invalid glTF morph target"; }
    // Reject mismatched counts before expanding even a sparse accessor.
    var field = target.first;
    while field {
        let base = integer(json::member(attrs,field.key));
        if attribute_count(accessors,base) != range.vertex_count ||
           attribute_count(accessors,integer(field)) != range.vertex_count {
            return "glTF morph accessor must match its base attribute";
        }
        field .= field.next;
    }
    for name in ["POSITION","NORMAL","TANGENT"] {
        let id = integer(json::member(target,name));
        if id == -1 { continue; }
        var storage: u8[>..] = [];
        let delta = stream(views, accessors, id, 3, storage);
        if delta.count != range.vertex_count { return "invalid glTF morph vector accessor"; }
        let position = name == "POSITION";
        let normal = name == "NORMAL";
        for i in delta.count {
            let d = read3(delta,i);
            if !finite(d) { return "non-finite glTF morph displacement"; }
            let j = range.first_vertex+i;
            if position { s.positions[j] += d*weight; }
            if normal { s.normals[j] += d*weight; }
            if !position && !normal && first_tangent >= 0 {
                s.tangents[first_tangent+i] += float4 { d.x,d.y,d.z,0 }*weight;
            }
        }
    }
    if range.has_uv1 {
        let second = uv_accessor(target,1);
        if second != -1 {
            var storage: u8[>..] = [];
            let delta = stream(views,accessors,second,2,storage,StreamRole.MorphUV);
            if delta.count != range.vertex_count { return "invalid glTF morph UV1 accessor"; }
            for i in delta.count {
                let k = range.first_vertex+i;
                s.uvs1[k] += read_uv(delta,i)*weight;
                if !finite(s.uvs1[k].x) || !finite(s.uvs1[k].y) { return "non-finite glTF morphed UV1"; }
            }
        }
    }
    let id = uv_accessor(target,coord);
    if id != -1 {
        var storage: u8[>..] = [];
        let delta = stream(views, accessors, id, 2, storage, StreamRole.MorphUV);
        if delta.count != range.vertex_count { return "invalid glTF morph UV accessor"; }
        for i in delta.count { s.uvs[range.first_vertex+i] += read_uv(delta,i)*weight; }
    }
    return "";
}

fn finish_morph_tangent(t: float4&, normal: float3) -> bool {
    if !finite(length_sq(xyz(t))) { return false; }
    t = orthogonal_tangent(xyz(t),normal,t.w);
    true
}

fn apply_targets(s: Scene&, range: MeshRange, item: json::Node&, coord: i64,
                 weights: const f32[:], views: const View[:], accessors: json::Node?[:], first_tangent: i64 = -1) -> const u8[:] {
    let attrs = json::member(item,"attributes");
    var target = array_first(json::member(item,"targets"));
    for weight in weights {
        guard target else { return "missing glTF morph target"; }
        let err = apply_target(s, range, attrs, target, coord, weight, views, accessors,first_tangent);
        if err.len != 0 { return err; }
        target .= target.next;
    }
    let supplied = integer(json::member(attrs,"NORMAL")) >= 0;
    for i in range.first_vertex..range.first_vertex+range.vertex_count {
        let uv = s.uvs[i];
        if !finite(s.positions[i]) || !finite(length_sq(s.normals[i])) || !finite(uv.x) || !finite(uv.y) {
            return "non-finite glTF morphed vertex";
        }
        if supplied { s.normals[i] = unit_normal(s.normals[i]); }
        if first_tangent >= 0 {
            let k = first_tangent+i-range.first_vertex;
            if !finish_morph_tangent(s.tangents[k],s.normals[i]) { return "non-finite glTF morphed tangent"; }
        }
    }
    return "";
}
