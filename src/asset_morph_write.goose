import .asset_curves;
import .rig;

// Vertex indices are local to the original, undeformed mesh.
struct MorphTarget {
    name: const u8[:],
    changes: const rig::Delta[:],
    weight: f32 = 0,
}

struct MorphOverride {
    node: i64,
    weights: const f32[:],
}

struct asset::Shapes {
    mesh: i32 = -1,
    targets: const MorphTarget[:] = [],
    overrides: const MorphOverride[:] = [],
}

fn asset::check_shapes(s: const Scene&, nodes: const SceneNode[:], shapes: Shapes) -> const u8[:], i64 {
    let count = shapes.targets.len;
    if count < 1 || count > 128 { return "expected 1 to 128 morph targets",-1; }
    if shapes.mesh < 0 || shapes.mesh >= s.meshes.len { return "invalid morph mesh",-1; }
    var seen = false;
    for &node in nodes {
        if node.instance_id >= 0 && export_instance(s,node).mesh == shapes.mesh { seen = true; }
    }
    if !seen { return "morph mesh has no instances",-1; }
    let vertices = s.meshes[shapes.mesh].vertex_count;
    if vertices*count > 536870912/24 { return "morph export exceeds 512 MiB",-1; }
    var marks: i64[>..] = [];
    marks.resize(vertices,-1);
    for &target,i in shapes.targets {
        if target.name.len == 0 || !events::valid_text(target.name) { return "invalid morph target name",i; }
        for &earlier in shapes.targets[..i] {
            if earlier.name == target.name { return "duplicate morph target name",i; }
        }
        if !finite(target.weight) { return "invalid default morph weight",i; }
        for &change in target.changes {
            let v = change.vertex;
            if v < 0 || v >= vertices || marks[v] == i { return "invalid or repeated morph vertex",i; }
            if !finite(change.position) || !finite(change.normal) { return "nonfinite morph delta",i; }
            if change.normal != float3_0 {
                let size = length(s.normals[s.meshes[shapes.mesh].first_vertex+v]);
                if size <= 0 || !finite(size) || !finite(change.normal/size) {
                    return "invalid base normal for morph delta",i;
                }
            }
            marks[v] = i;
        }
    }
    marks.clear();
    marks.resize(nodes.len,-1);
    for &item,i in shapes.overrides {
        let n = item.node;
        if n < 0 || n >= nodes.len || nodes[n].instance_id < 0 ||
           export_instance(s,nodes[n]).mesh != shapes.mesh { return "invalid morph override node",i; }
        if marks[n] >= 0 { return "duplicate morph override",i; }
        marks[n] = i;
        if item.weights.len != count { return "morph override needs one weight per target",i; }
        for w in item.weights { if !finite(w) { return "invalid node morph weight",i; } }
    }
    return "",-1;
}

// Expand one sparse attribute at a time. Both views and accessors advance
// together, just as for tangent, skin and animation data.
fn asset::write_shapes(bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&, view: i64&,
                       normals: const float3[:], targets: const MorphTarget[:]) -> bool {
    let count = normals.len;
    if bin.len + 24*count*targets.len > 1500000000 { return false; }
    var data: float3[>..] = [];
    data.resize(count,float3_0);
    for &target in targets {
        for stream in 2 {
            for &d in target.changes {
                // Geometry writes unit normals. Apply the same divisor to
                // each contributing delta before glTF blends the shapes.
                data[d.vertex] = if stream == 0 { d.position }
                                 else if d.normal == float3_0 { float3_0 }
                                 else { d.normal/length(normals[d.vertex]) };
            }
            format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",12*count,",\"target\":34962}");
            format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",count,",\"type\":\"VEC3\"");
            if stream == 0 {
                var lo = data[0];
                var hi = lo;
                for p in data {
                    lo = v(min(lo.x,p.x),min(lo.y,p.y),min(lo.z,p.z));
                    hi = v(max(hi.x,p.x),max(hi.y,p.y),max(hi.z,p.z));
                }
                format(acc,",\"min\":[",lo.x,",",lo.y,",",lo.z,"],\"max\":[",hi.x,",",hi.y,",",hi.z,"]");
            }
            acc.push('}');
            bin.append(bytes_of(data[..]));
            view++;
        }
        for &d in target.changes { data[d.vertex] = float3_0; }
    }
    return true;
}

fn asset::shape_keys(out: u8[>..]&, first: i64, targets: const MorphTarget[:]) {
    out.append(",\"targets\":[");
    for i in targets.len {
        if i != 0 { out.push(','); }
        format(out,"{\"POSITION\":",first+2*i,",\"NORMAL\":",first+2*i+1,"}");
    }
    out.append("]}],\"weights\":[");
    for &t,i in targets {
        if i != 0 { out.push(','); }
        format(out,t.weight);
    }
    out.append("],\"extras\":{\"targetNames\":[");
    for &t,i in targets {
        if i != 0 { out.push(','); }
        json::format_string(out,t.name);
    }
    out.append("]}}");
}
