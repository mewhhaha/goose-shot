import .asset_curves;
import .asset_morph;
import .mesh_parts;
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
    tangents: bool = false,
}

fn asset::check_shapes(s: const Scene&, nodes: const SceneNode[:], shapes: Shapes) -> const u8[:], i64 {
    let count = shapes.targets.len;
    if count < 1 || count > MAX_MORPH_TARGETS { return "expected 1 to 256 morph targets",-1; }
    if shapes.mesh < 0 || shapes.mesh >= s.meshes.len { return "invalid morph mesh",-1; }
    var seen = false;
    for &node in nodes {
        if node.instance_id >= 0 && export_instance(s,node).mesh == shapes.mesh { seen = true; }
    }
    if !seen { return "morph mesh has no instances",-1; }
    let vertices = s.meshes[shapes.mesh].vertex_count;
    let bytes = if shapes.tangents { 36 } else { 24 };
    if vertices*count > 536870912/bytes { return "morph export exceeds 512 MiB",-1; }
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
                let size = normal_divisor(s.normals[s.meshes[shapes.mesh].first_vertex+v]);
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

// The glTF tangent target is a VEC3 delta. Its fourth component, the
// bitangent sign, must stay fixed. Recompute the whole chart because a
// moved point affects its neighbours even without a delta on those points.
fn asset::shape_tangents(data: float3[:], pose: Mesh&, s: const Scene&, r: MeshRange,
                         changes: const rig::Delta[:], base: const float4[:],
                         sums: TangentSum[>..]&, second: bool) -> const u8[:] {
    for &d in changes {
        let i = d.vertex;
        pose.positions[i] += d.position;
        pose.normals[i] += d.normal;
        if !finite(pose.positions[i]) || !mesh_positive(length_sq(pose.normals[i])) {
            return "invalid morph tangent pose";
        }
    }
    let start = r.first_vertex;
    let end = start+r.vertex_count;
    if !tangent_sums(pose,whole_mesh(pose),sums,second,s.positions[start..end],s.normals[start..end]) {
        return "morph cannot reverse tangent handedness";
    }
    for &sum,i in sums {
        let t = tangent_frame(unit_normal(pose.normals[i]),sum);
        if t.w != base[i].w { return "morph cannot reverse tangent handedness"; }
        data[i] = xyz(t)-xyz(base[i]);
    }
    for &d in changes {
        let i = d.vertex;
        pose.positions[i] = s.positions[r.first_vertex+i];
        pose.normals[i] = s.normals[r.first_vertex+i];
    }
    ""
}

// Expand one sparse attribute at a time. Both views and accessors advance
// together, just as for tangent, skin and animation data.
fn asset::write_shapes(bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&, view: i64&,
                       s: const Scene&, shapes: Shapes, second: bool) -> const u8[:] {
    let r = s.meshes[shapes.mesh];
    let count = r.vertex_count;
    let normals = s.normals[r.first_vertex..r.first_vertex+count];
    let streams = if shapes.tangents { 3 } else { 2 };
    if bin.len + 12*streams*count*shapes.targets.len > 1500000000 { return "glTF morphs exceed the buffer limit"; }
    var pose = Mesh {};
    var sums: TangentSum[>..] = [];
    var base: float4[>..] = [];
    if shapes.tangents {
        copy_part(pose,s,r);
        tangent_sums(pose,whole_mesh(pose),sums,second);
        for &sum,i in sums { base.push(tangent_frame(unit_normal(normals[i]),sum)); }
    }
    var data: float3[>..] = [];
    data.resize(count,float3_0);
    for &target in shapes.targets {
        for stream in streams {
            if stream == 2 {
                let issue = shape_tangents(data,pose,s,r,target.changes,base,sums,second);
                if issue != "" { return issue; }
            } else {
                for &d in target.changes {
                    // Geometry writes unit normals. Apply the same divisor to
                    // each contributing delta before glTF blends the shapes.
                    data[d.vertex] = if stream == 0 { d.position }
                                     else if d.normal == float3_0 { float3_0 }
                                     else { d.normal/normal_divisor(normals[d.vertex]) };
                }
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
        if shapes.tangents {
            for &value in data { value = float3_0; }
        } else {
            for &d in target.changes { data[d.vertex] = float3_0; }
        }
    }
    ""
}

fn asset::shape_keys(out: u8[>..]&, first: i64, shapes: Shapes) {
    let targets = shapes.targets;
    let streams = if shapes.tangents { 3 } else { 2 };
    out.append(",\"targets\":[");
    for i in targets.len {
        if i != 0 { out.push(','); }
        let start = first+streams*i;
        format(out,"{\"POSITION\":",start,",\"NORMAL\":",start+1);
        if shapes.tangents { format(out,",\"TANGENT\":",start+2); }
        out.push('}');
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
