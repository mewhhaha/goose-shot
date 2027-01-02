namespace character;
import .character_tracks;
import binary;

// A sparse target can address the same vertex in several attribute
// streams. Use the existing accessor decoder on zeroed scratch arrays.
fn read_shapes(model: Model&, doc: const asset::Document&, source: asset::MorphSource,
               vertices: i64, count: i64) -> const u8[:] {
    var scratch = Scene {};
    scratch.positions.resize(vertices,float3_0);
    scratch.normals.resize(vertices,float3_0);
    scratch.uvs.resize(vertices,float2_0);
    if source.key.uv1 >= 0 { scratch.uvs1.resize(vertices,float2_0); }
    let attrs = json::member(source.item,"attributes");
    var target = asset::array_first(json::member(source.item,"targets"));
    let range = MeshRange { 0,vertices,0,0,source.key.uv1 >= 0 };
    for i in count {
        guard target else { return "missing morph target"; }
        let frame = if source.key.tangent >= 0 && json::member(target,"TANGENT") { 0 } else { -1 };
        if frame >= 0 && scratch.tangents.len == 0 { scratch.tangents.resize(vertices,float4_0); }
        let err = asset::apply_target(scratch,range,attrs,target,source.coord,1,doc.views,doc.accessors,frame);
        if err.len > 0 { return err; }
        let start = model.changes.len;
        // Tangent-only deltas need not coincide with any position, normal
        // or UV change. Keep them sparse without widening every Change.
        let first = model.tangent_changes.len;
        for j in vertices {
            if frame >= 0 && scratch.tangents[j] != float4_0 {
                if model.tangent_changes.len >= 4194304 { return "too many editable tangent deltas"; }
                model.tangent_changes.push(TangentChange { j,xyz(scratch.tangents[j]) });
                scratch.tangents[j] = float4_0;
            }
            let dp = scratch.positions[j];
            let dn = scratch.normals[j];
            let uv = scratch.uvs[j];
            let uv1 = if range.has_uv1 { scratch.uvs1[j] } else { float2_0 };
            if dp == float3_0 && dn == float3_0 && uv == float2_0 && uv1 == float2_0 { continue; }
            if model.changes.len >= 4194304 { return "too many editable morph deltas"; }
            model.changes.push(Change { j,dp,dn,uv,uv1 });
            scratch.positions[j] = float3_0;
            scratch.normals[j] = float3_0;
            scratch.uvs[j] = float2_0;
            if range.has_uv1 { scratch.uvs1[j] = float2_0; }
        }
        model.shapes.push(Span { start,model.changes.len-start });
        model.tangent_shapes.push(Span { first,model.tangent_changes.len-first });
        target .= target.next;
    }
    ""
}

fn read_influences(model: Model&, doc: const asset::Document&, plan: asset::SkinPlan&,
                   attrs: json::Node?, count: i64, mesh: i64) -> Diagnostic {
    var sets: asset::SkinSets = [];
    var packed: u8[>..] = [];
    let err = asset::skin_sets(attrs,count,doc.views,doc.accessors,sets,packed,plan);
    if err.len > 0 { return Diagnostic { err,mesh }; }
    for i in count {
        let start = model.influences.len;
        for pair in sets {
            let j = pair.joints.data;
            let w = pair.weights.data;
            for k in 4 {
                let slot: i64 = if j.component == 5121 { j.bytes[i*j.stride+k] }
                                else { binary::u16le(j.bytes,i*j.stride+k*2) };
                if slot >= model.palette.len { return Diagnostic { "invalid joint palette index",mesh,-1,i }; }
                let id = model.palette[slot];
                let weight = asset::component_float(w,i*w.stride+k*asset::component_width(w.component));
                if !(weight >= 0.0 && weight <= 1.0) {
                    return Diagnostic { "invalid skin weight",mesh,model.nodes[id].source,i };
                }
                if weight == 0 { continue; }
                for prior in model.influences[start..] {
                    if prior.joint == id {
                        return Diagnostic { "repeated joint influence",mesh,model.nodes[id].source,i };
                    }
                }
                if model.influences.len >= 16777216 { return Diagnostic { "too many editable influences",mesh }; }
                model.influences.push(rig::Influence { id,weight });
            }
        }
        if model.influences.len == start { return Diagnostic { "unweighted skin vertex",mesh,-1,i }; }
        model.bindings.push(Span { start,model.influences.len-start });
    }
    Diagnostic {}
}

fn read_part(model: Model&, scene: Scene&, doc: const asset::Document&, plan: asset::SkinPlan&,
             budget: asset::MeshPlan&, node: i64, mesh: i64, index: i64, defaults: i64) -> Diagnostic {
    let span = doc.meshes[mesh];
    let primitive = doc.parts[index];
    var source_id = primitive.mesh;
    var frame = primitive.tangent;
    var shapes = Span { model.shapes.len,0 };
    if primitive.morph >= 0 {
        let source = doc.sources[primitive.morph];
        if !asset::reserve_morph(budget,source.key,span.targets,doc.accessors) {
            return Diagnostic { "invalid or oversized editable morph mesh",mesh };
        }
        if source.key.tangent >= 0 { frame = scene.tangent_streams.len as i32; }
        let err = asset::read_geometry(scene,source.key,doc.views,doc.accessors,source.item);
        if err.len > 0 { return Diagnostic { err,mesh }; }
        source_id = (scene.meshes.len-1) as i32;
        let problem = read_shapes(model,doc,source,scene.meshes[source_id].vertex_count,span.targets);
        if problem.len > 0 { return Diagnostic { problem,mesh }; }
        shapes.count = span.targets;
    }
    let input = scene.meshes[source_id];
    let count = input.vertex_count;
    let v0 = model.positions.len;
    if v0+count > 4194304 || model.faces.len+input.face_count > 8388608 {
        return Diagnostic { "editable skin geometry budget exceeded",mesh };
    }
    let problem = read_influences(model,doc,plan,primitive.attributes,count,mesh);
    if problem.message.len > 0 { return problem; }
    let start = input.first_vertex;
    let range = MeshRange { v0,count,model.faces.len,input.face_count,input.has_uv1,input.has_color };
    model.positions.append(scene.positions[start..start+count]);
    model.normals.append(scene.normals[start..start+count]);
    let tangent = if frame < 0 { -1 } else { model.tangents.len };
    if frame >= 0 {
        let first = scene.tangent_streams[frame].first;
        model.tangents.append(scene.tangents[first..first+count]);
    }
    model.uvs.append(scene.uvs[start..start+count]);
    if input.has_color {
        if model.colors.len == 0 { model.colors.resize(v0,float4_1); }
        model.colors.append(scene.colors[start..start+count]);
    } else if model.colors.len > 0 { model.colors.resize(v0+count,float4_1); }
    if input.has_uv1 {
        if model.uvs1.len == 0 { model.uvs1.resize(v0,float2_0); }
        model.uvs1.append(scene.uvs1[start..start+count]);
    } else if model.uvs1.len > 0 { model.uvs1.resize(v0+count,float2_0); }
    let change = (v0-start) as i32;
    for f in scene.faces[input.first_face..input.first_face+input.face_count] {
        model.faces.push(int3 { f.x+change,f.y+change,f.z+change });
    }
    let supplied = asset::integer(json::member(primitive.attributes,"NORMAL")) >= 0;
    model.parts.push(Part { node,mesh,index-span.start,scene.materials[primitive.material],
                            range,supplied,shapes,defaults,tangent });
    Diagnostic {}
}

fn hierarchy(model: Model&, nodes: json::Node?[:], parent: const i64[:], order: const i64[:],
             skin: json::Node?, ids: i32[:], mesh: i64) -> Diagnostic {
    var needed: bool[>..] = [];
    needed.resize(nodes.len,false);
    var slots: i32[>..] = [];
    slots.resize(nodes.len,-1);
    var field = asset::array_first(json::member(skin,"joints"));
    while field {
        let joint = asset::integer(field);
        slots[joint] = model.palette.len as i32;
        model.palette.push(-1);
        var current = joint;
        while current >= 0 && !needed[current] {
            needed[current] = true;
            current = parent[current];
        }
        field .= field.next;
    }
    var skeleton = rig::Skeleton {};
    for id in order {
        if !needed[id] { continue; }
        let n = nodes[id];
        var local = Transform {};
        let m,ok = asset::node_matrix(n,local,[],id,model.affine);
        if !ok { return Diagnostic { "invalid local joint transform",mesh,id }; }
        if json::member(n,"matrix") {
            let pose,valid = asset::decompose(m);
            if !valid { return Diagnostic { "joint matrix contains shear or is singular",mesh,id }; }
            local = pose;
        }
        let k = local.scale;
        var scale: f32 = 1;
        if !model.affine {
            if !(k.x > 0 && abs(k.y-k.x) <= 1e-6*k.x && abs(k.z-k.x) <= 1e-6*k.x) {
                return Diagnostic { "nonuniform or nonpositive joint scale needs character::load_affine",mesh,id };
            }
            scale = k.x;
        }
        var ancestor: i32 = -1;
        var factor: f32 = 1;
        if parent[id] >= 0 {
            ancestor = ids[parent[id]];
            factor = model.nodes[ancestor].world_scale;
        }
        let scaled = local.translation*factor;
        if !mesh_finite(scaled) || !mesh_positive(factor*scale) {
            return Diagnostic { "joint hierarchy scale out of range",mesh,id };
        }
        let j = rig::joint(skeleton,ancestor,scaled,local.rotation);
        if !mesh_finite(skeleton.joints[j].world.translation) ||
           !mesh_finite(skeleton.joints[j].inverse_bind.translation) {
            return Diagnostic { "joint hierarchy translation out of range",mesh,id };
        }
        let name,named = json::as_string(json::member(n,"name"));
        if !named && json::member(n,"name") { return Diagnostic { "invalid joint name",mesh,id }; }
        var text = store(model,name);
        if name.len == 0 {
            let fallback = str("node_",id);
            text = store(model,fallback[..]);
        }
        ids[id] = j;
        if slots[id] >= 0 { model.palette[slots[id]] = j; }
        model.nodes.push(Node { id,text,local,factor*scale,slots[id] });
    }
    model.joints.append(skeleton.joints);
    Diagnostic {}
}

fn read_document(model: Model&, scene: Scene&, doc: const asset::Document&,
                 skin_index: i64, selected_node: i64) -> Diagnostic {
    let root = doc.root;
    guard root else { return Diagnostic { "missing glTF document" }; }
    let skins = json::member(root,"skins");
    if skin_index < 0 || skin_index >= asset::array_len(skins) || selected_node < -1 {
        return Diagnostic { "invalid skin or node index" };
    }
    var skin = asset::array_first(skins);
    for i in skin_index { if skin { skin .= skin.next; } }
    var nodes: json::Node?[>..] = [];
    var item = asset::array_first(json::member(root,"nodes"));
    while item {
        if !asset::object(item) { return Diagnostic { "invalid glTF node" }; }
        nodes.push(item);
        item .= item.next;
    }
    var parent: i64[>..] = [];
    parent.resize(nodes.len,-1);
    for n,i in nodes {
        let children = json::member(n,"children");
        if children && asset::array_len(children) < 0 { return Diagnostic { "invalid node children" }; }
        var child = asset::array_first(children);
        while child {
            let k = asset::integer(child);
            if k < 0 || k >= nodes.len || parent[k] >= 0 { return Diagnostic { "invalid child or parent" }; }
            parent[k] = i;
            child .= child.next;
        }
    }

    var order: i64[>..] = [];
    let scenes = json::member(root,"scenes");
    if scenes {
        let selected = asset::integer(json::member(root,"scene"),0);
        if selected < 0 || selected >= asset::array_len(scenes) { return Diagnostic { "invalid glTF scene" }; }
        var entry = asset::array_first(scenes);
        for i in selected { if entry { entry .= entry.next; } }
        var id = asset::array_first(json::member(entry,"nodes"));
        while id {
            let k = asset::integer(id);
            if k < 0 || k >= nodes.len || parent[k] >= 0 { return Diagnostic { "invalid scene root" }; }
            order.push(k);
            id .= id.next;
        }
    } else {
        for p,i in parent { if p < 0 { order.push(i); } }
    }
    var seen: bool[>..] = [];
    seen.resize(nodes.len,false);
    var selected: i64[>..] = [];
    var head = 0;
    while head < order.len {
        let id = order[head];
        head++;
        if seen[id] { return Diagnostic { "repeated node in scene" }; }
        seen[id] = true;
        let n = nodes[id];
        if asset::integer(json::member(n,"skin")) == skin_index && (selected_node < 0 || selected_node == id) {
            let mesh = asset::integer(json::member(n,"mesh"));
            if mesh < 0 || mesh >= doc.meshes.len { return Diagnostic { "missing skin mesh",mesh,id }; }
            selected.push(id);
        }
        var child = asset::array_first(json::member(n,"children"));
        while child { order.push(asset::integer(child)); child .= child.next; }
    }
    if selected.len == 0 { return Diagnostic { "selected skin has no matching scene nodes" }; }
    let first_mesh = asset::integer(json::member(nodes[selected[0]],"mesh"));
    // Identity world transforms let read_palette validate the selected skin
    // and retain its original inverse binds independently of the rest pose.
    var plan = asset::SkinPlan {};
    plan.palettes.push(asset::SkinPalette { node:skin });
    plan.world.resize(nodes.len,float4x4_identity);
    var marks: i64[>..] = [];
    marks.resize(nodes.len,0);
    let err = asset::read_palette(plan,0,seen[..],parent[..],marks[..],doc.views,doc.accessors);
    if err.len > 0 { return Diagnostic { err,first_mesh }; }
    model.skin = skin_index;
    model.inverse_binds.append(plan.matrices);
    var ids: i32[>..] = [];
    ids.resize(nodes.len,-1);
    let problem = hierarchy(model,nodes[..],parent[..],order[..],skin,ids[..],first_mesh);
    if problem.message.len > 0 { return problem; }

    var meshes: json::Node?[>..] = [];
    var source = asset::array_first(json::member(root,"meshes"));
    while source { meshes.push(source); source .= source.next; }
    var budget = asset::MeshPlan {};
    var morphs: Span[>..] = [];
    morphs.resize(nodes.len,Span { -1,0 });
    for id in selected {
        let mesh = asset::integer(json::member(nodes[id],"mesh"));
        let span = doc.meshes[mesh];
        let field = json::member(nodes[id],"weights");
        let base = model.defaults.len;
        morphs[id] = Span { base,span.targets };
        // The glTF reader preserves extras as a validated JSON slice.
        let extras,_ = json::as_string(json::member(meshes[mesh],"extras"));
        var tree: json::Node[>..] = [];
        var bytes: u8[>..] = [];
        let metadata .= asset::gltf_json(extras,tree,bytes);
        var target = asset::array_first(json::member(metadata,"targetNames"));
        for i in span.targets {
            let name,named = json::as_string(target);
            if named && name.len > 0 {
                let text = store(model,name);
                model.targets.push(text);
            } else {
                let fallback = str("target_",i);
                let text = store(model,fallback[..]);
                model.targets.push(text);
            }
            if target { target .= target.next; }
        }
        if field {
            var weights: asset::MorphWeights = [];
            if !asset::read_weights(field,span.targets,weights) {
                return Diagnostic { "invalid node morph defaults",mesh,id };
            }
            model.defaults.append(weights[..]);
        } else if span.defaults >= 0 {
            model.defaults.append(doc.defaults[span.defaults][..]);
        } else {
            for i in span.targets { model.defaults.push(0); }
        }
        for index in span.start..span.end {
            let d = read_part(model,scene,doc,plan,budget,id,mesh,index,base);
            if d.message.len > 0 { return d; }
        }
    }
    read_tracks(model,doc,nodes[..],ids[..],morphs[..])
}
