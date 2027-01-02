namespace character;
import .character_model;

fn bind_mesh(out: Mesh&, model: const Model&, part: i64 = 0) -> Diagnostic {
    if part < 0 || part >= model.parts.len { return Diagnostic { "invalid skin part" }; }
    asset::copy_part(out,model,model.parts[part].range);
    if !model.parts[part].normals { recompute_normals(out); }
    Diagnostic {}
}

// Borrowed until the next successful load. An empty slice means that
// the part is absent or has no authored tangent stream.
fn bind_tangents(model: const Model&, part: i64 = 0) -> const float4[:] {
    if part < 0 || part >= model.parts.len { return model.tangents[..0]; }
    let item .= model.parts[part];
    if item.tangent < 0 { return model.tangents[..0]; }
    model.tangents[item.tangent..item.tangent+item.range.vertex_count]
}

fn skin_matrix(joint: const rig::Joint&, scale: f32, inverse_bind: float4x4) -> float4x4 {
    let pose = Transform { joint.world.translation,joint.world.rotation,v(scale,scale,scale) };
    mul(asset::matrix(pose),inverse_bind)
}

// A native binding can use rig::skin when the input vertices are already
// in model rest space. Preserve all original data on any conversion error.
fn native(out: rig::Weights[>..]&, model: const Model&, part: i64 = 0) -> Diagnostic {
    if part < 0 || part >= model.parts.len { return Diagnostic { "invalid skin part" }; }
    let item .= model.parts[part];
    let range = item.range;
    if model.affine {
        return Diagnostic { "affine joints need matrix skinning",item.mesh };
    }
    var checked: bool[>..] = [];
    checked.resize(model.nodes.len,false);
    for i in range.vertex_count {
        let span = model.bindings[range.first_vertex+i];
        if span.count > 4 {
            let id = model.influences[span.first+4].joint;
            return Diagnostic { "vertex exceeds four native influences",item.mesh,model.nodes[id].source,i };
        }
        for influence in model.influences[span.first..span.first+span.count] {
            let id = influence.joint;
            if checked[id] { continue; }
            let node .= model.nodes[id];
            let matrix = skin_matrix(model.joints[id],node.world_scale,model.inverse_binds[node.palette]);
            for axis in 4 {
                let error = length(matrix[axis]-float4x4_identity[axis]);
                if !(error <= 0.0001) {
                    return Diagnostic { "inverse bind needs matrix skinning",item.mesh,node.source,i };
                }
            }
            checked[id] = true;
        }
    }
    out.clear();
    for span in model.bindings[range.first_vertex..range.first_vertex+range.vertex_count] {
        var record = rig::Weights {};
        for value in model.influences[span.first..span.first+span.count] { record.links.push(value); }
        out.push(record);
    }
    Diagnostic {}
}

fn matrix_blend(model: const Model&, palette: const float4x4[:], index: i64) -> float4x4, bool {
    let span = model.bindings[index];
    var result: float4x4 = [float4_0;4];
    var total: f32 = 0;
    for link in model.influences[span.first..span.first+span.count] {
        result += palette[model.nodes[link.joint].palette]*link.weight;
        total += link.weight;
    }
    return result/total,true;
}

// Anisotropic scale followed by a rotation can introduce shear. Keep the
// complete parent product, including helpers outside the skin palette.
// These are world matrices for attachments, before inverse binds.
fn world_matrices(out: float4x4[>..]&, model: const Model&, actor: const rig::Skeleton&,
                  scales: const float3[:] = []) -> Diagnostic {
    if !valid_scales(model,scales) || actor.joints.len != model.nodes.len {
        return Diagnostic { "invalid actor joint or scale count" };
    }
    var world: float4x4[>..] = [];
    for &j,i in actor.joints {
        let node .= model.nodes[i];
        if j.parent != model.joints[i].parent {
            return Diagnostic { message:"actor hierarchy differs from model",joint:node.source };
        }
        var matrix: float4x4 = float4x4_identity;
        if model.affine {
            let pose = rig::combine(j.bind,j.delta);
            matrix = asset::matrix(Transform { pose.translation,pose.rotation,scales[i] });
            if j.parent >= 0 { matrix = mul(world[j.parent],matrix); }
        } else {
            let k = node.world_scale;
            matrix = asset::matrix(Transform { j.world.translation,j.world.rotation,v(k,k,k) });
        }
        for column in matrix {
            if !mesh_finite(xyz(column)) {
                return Diagnostic { message:"non-finite joint transform",joint:node.source };
            }
        }
        world.push(matrix);
    }
    out.clear();
    out.append(world);
    Diagnostic {}
}

// Exact glTF linear blend with up to 16 influences per vertex. Apply
// authored or sampled morph weights before joint matrices. A nonempty
// tangent destination requests the corresponding signed, posed frames.
fn deform(out: Mesh&, model: const Model&, actor: const rig::Skeleton&, part: i64 = 0,
          weights: const f32[:] = [], scales: const float3[:] = [], tangents: float4[:] = []) -> Diagnostic {
    if !valid_scales(model,scales) { return Diagnostic { "invalid actor scale count" }; }
    if part < 0 || part >= model.parts.len || actor.joints.len != model.joints.len ||
       (weights.len != 0 && weights.len != model.defaults.len) {
        return Diagnostic { "invalid part, joint count or morph weight count" };
    }
    let item .= model.parts[part];
    var geometry = Scene {};
    let range = item.range;
    let end = range.first_vertex+range.vertex_count;
    let framed = tangents.len > 0;
    if framed {
        let source = bind_tangents(model,part);
        if tangents.len != source.len { return Diagnostic { "expected one output per authored tangent",item.mesh }; }
        geometry.tangents.append(source);
    }
    geometry.positions.append(model.positions[range.first_vertex..end]);
    geometry.normals.append(model.normals[range.first_vertex..end]);
    geometry.uvs.append(model.uvs[range.first_vertex..end]);
    if range.has_uv1 { geometry.uvs1.append(model.uvs1[range.first_vertex..end]); }
    if range.has_color { geometry.colors.append(model.colors[range.first_vertex..end]); }
    let offset = range.first_vertex as i32;
    for f in model.faces[range.first_face..range.first_face+range.face_count] {
        geometry.faces.push(int3 { f.x-offset,f.y-offset,f.z-offset });
    }
    let local = MeshRange { 0,range.vertex_count,0,range.face_count,range.has_uv1,range.has_color };
    geometry.meshes.push(local);
    for i in item.shapes.count {
        let span = model.shapes[item.shapes.first+i];
        let k = item.defaults+i;
        let w = if weights.len == 0 { model.defaults[k] } else { weights[k] };
        if !is_finite(w) { return Diagnostic { "invalid expression weight",item.mesh }; }
        if w == 0 { continue; }
        for change in model.changes[span.first..span.first+span.count] {
            let j = change.vertex;
            geometry.positions[j] += change.position*w;
            geometry.normals[j] += change.normal*w;
            geometry.uvs[j] += change.uv*w;
            if range.has_uv1 { geometry.uvs1[j] += change.uv1*w; }
        }
        if framed {
            let frame = model.tangent_shapes[item.shapes.first+i];
            for change in model.tangent_changes[frame.first..frame.first+frame.count] {
                let d = change.delta*w;
                geometry.tangents[change.vertex] += float4 { d.x,d.y,d.z,0 };
            }
        }
    }
    if item.shapes.count > 0 {
        for &normal,i in geometry.normals {
            let uv = geometry.uvs[i];
            if !is_finite(length_sq(normal)) || !texture::finite2(uv) ||
               (range.has_uv1 && !texture::finite2(geometry.uvs1[i])) {
                return Diagnostic { "invalid expression result",item.mesh,-1,i };
            }
            if item.normals { normal = asset::unit_normal(normal); }
            if framed && !asset::finish_morph_tangent(geometry.tangents[i],normal) {
                return Diagnostic { "invalid expression tangent",item.mesh,-1,i };
            }
        }
    }
    var palette: float4x4[>..] = [];
    if model.affine {
        var world: float4x4[>..] = [];
        let issue = world_matrices(world,model,actor,scales);
        if issue.message.len > 0 { return issue; }
        for id,i in model.palette { palette.push(mul(world[id],model.inverse_binds[i])); }
    } else {
        for id,i in model.palette {
            palette.push(skin_matrix(actor.joints[id],model.nodes[id].world_scale,model.inverse_binds[i]));
        }
    }
    let err = asset::pose_geometry(geometry,local,item.normals,if framed { 0 } else { -1 }) { i =>
        matrix_blend(model,palette[..],range.first_vertex+i)
    };
    if err.len > 0 { return Diagnostic { err,item.mesh }; }
    let flat = asset::finish_flat_normals(geometry);
    if flat.len > 0 { return Diagnostic { flat,item.mesh }; }
    asset::copy_part(out,geometry,geometry.meshes[0]);
    for &t,i in tangents { t = geometry.tangents[i]; }
    Diagnostic {}
}
