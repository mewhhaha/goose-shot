namespace asset;
import .asset_primitives;
import .asset_cameras;
import .asset_json;
import .asset_animation;
import .asset_skin;
import .asset_flat;
import .asset_tangents;

fn column(a: f32[:], i: i64) -> float4 { float4 { a[i], a[i + 1], a[i + 2], a[i + 3] } }

fn node_matrix(node: json::Node?, trs: Transform&, poses: const NodePose[:], id: i64) -> float4x4, bool {
    let m = json::member(node, "matrix");
    let translate_key = json::member(node, "translation");
    let rotate_key = json::member(node, "rotation");
    let scale_key = json::member(node, "scale");
    if m {
        var a: f32[16] = [0.0; 16];
        if translate_key || rotate_key || scale_key || !numbers(m, a) ||
           a[3] != 0.0 || a[7] != 0.0 || a[11] != 0.0 || a[15] != 1.0 {
            return float4x4_identity, false;
        }
        return [column(a, 0), column(a, 4), column(a, 8), column(a, 12)], true;
    }
    var t: f32[3] = [0.0; 3];
    var q: f32[4] = [0.0, 0.0, 0.0, 1.0];
    var k: f32[3] = [1.0; 3];
    if !numbers(translate_key, t) || !numbers(rotate_key, q) || !numbers(scale_key, k) {
        return float4x4_identity, false;
    }
    // Exporters sometimes round unit quaternions to three decimals.
    // Normalize that small error before composing the node hierarchy.
    let rotation = floatq { q[0], q[1], q[2], q[3] };
    let q2 = length_sq(rotation);
    if !finite(q2) || abs(q2 - 1.0) > 0.001 { return float4x4_identity, false; }
    trs = Transform { v(t[0], t[1], t[2]), normalize(rotation), v(k[0], k[1], k[2]) };
    // Animation replaces just the addressed local properties. Compose
    // with the parent after sampling so descendants follow animated nodes.
    if poses.len > 0 {
        let pose .= poses[id];
        if pose.translation { trs.translation = pose.value.translation; }
        if pose.rotation { trs.rotation = pose.value.rotation; }
        if pose.scale { trs.scale = pose.value.scale; }
    }
    // Both authored and keyed zero scale hide ordinary descendants. Keep
    // the matrix for any joints and always traverse the subtree.
    if trs.scale == float3_0 { return matrix(trs), true; }
    // No inverse mesh transform is needed to bake a skinned primitive.
    if json::member(node,"skin") { return matrix(trs), true; }
    return matrix(trs), valid_transform(trs);
}

// Non-uniform scale followed by a child rotation may introduce shear. Keep
// ordinary TRS instances shared, only baking when the axes are not orthogonal.
fn decompose(m: float4x4) -> Transform, bool {
    let a = to3x3(m);
    let det = determinant(a);
    if !finite(det) || det == 0.0 { return Transform {}, false; }
    let k = v(length(a[0]) * sign(det), length(a[1]), length(a[2]));
    let basis: float3x3 = [a[0] / k.x, a[1] / k.y, a[2] / k.z];
    if abs(dot(basis[0], basis[1])) > 0.00001 || abs(dot(basis[0], basis[2])) > 0.00001 ||
       abs(dot(basis[1], basis[2])) > 0.00001 { return Transform {}, false; }
    let tr = Transform { xyz(m[3]), normalize(quat_cast(basis)), k };
    return tr, valid_transform(tr);
}

// A composed shear needs a private render mesh. Keep its frame aligned
// with the mesh-local one that is exported under the original hierarchy.
fn transform_frame(s: Scene&, source: i32, mesh: i32, world: float4x4) -> i32,const u8[:] {
    if source < 0 { return -1,""; }
    let r = s.meshes[mesh];
    if r.vertex_count > 536870912/16-s.tangents.len { return -1,"glTF tangent storage exceeds 512 MiB"; }
    let linear = to3x3(world);
    let flip = determinant(linear) < 0;
    let original = s.tangent_streams[source];
    if s.meshes[original.mesh].vertex_count != r.vertex_count { return -1,"invalid baked tangent count"; }
    let frame = s.tangent_streams.len as i32;
    s.tangent_streams.push(TangentStream { mesh,s.tangents.len,original.generated_uv });
    for i in r.vertex_count {
        let t = s.tangents[original.first+i];
        let d = mul(linear,xyz(t));
        if !finite(length_sq(d)) { return -1,"non-finite transformed tangent"; }
        s.tangents.push(orthogonal_tangent(d,s.normals[r.first_vertex+i],if flip { -t.w } else { t.w }));
    }
    return frame,"";
}

// Defer flattening until each source has its final vertex numbering.
// Splitting flat faces independently in two spaces can disagree by a
// rounding bit about whether adjacent triangles are coplanar.
fn place_parts(s: Scene&, world: float4x4, parts: const Primitive[:], shears: ShearedPlacement[>..]&) {
    let transform, simple = decompose(world);
    for part in parts {
        if !simple { shears.push(ShearedPlacement { s.instances.len,world }); }
        s.instances.push(Instance { part.mesh,part.material,transform,part.mapping,-1,part.tangent });
    }
}

struct Visit { id: i64, parent: float4x4, collapsed: bool, parent_node: i64 = -1 }

fn read_nodes(s: Scene&, root: json::Node&, plan: MeshPlan&,
              views: const View[:], accessors: json::Node?[:],
              sample: AnimationSample) -> const u8[:] {
    let node_list = json::member(root, "nodes");
    let scenes = json::member(root, "scenes");
    if sample.clip < 0 && !node_list && !scenes {
        for id in plan.meshes.len {
            var current: Primitive[>..] = [];
            let parts, err = mesh_parts(s, plan, current, id, null, -1, views, accessors);
            if err.len != 0 { return err; }
            place_parts(s,float4x4_identity,parts,plan.shears);
        }
        return "";
    }

    var nodes: json::Node?[>..] = [];
    var graph = false;
    var grouped = false;
    var matrix = false;
    var node = array_first(node_list);
    while node {
        if !object(node) { return "invalid glTF node"; }
        let id = integer(json::member(node,"mesh"));
        if id >= 0 && id < plan.meshes.len && plan.meshes[id].end-plan.meshes[id].start > 1 { grouped = true; }
        if json::member(node,"matrix") { matrix = true; }
        if json::member(node,"camera") || punctual_extension(node) || json::member(node,"name") || json::member(node,"extras") ||
           json::member(node,"children") || !json::member(node,"mesh") { graph = true; }
        nodes.push(node);
        node .= node.next;
    }
    // Keep anonymous TRS groups too. Preserve the existing flat path for
    // anonymous matrices, which can include non-decomposable shear.
    graph = graph || (grouped && !matrix);
    var poses: NodePose[>..] = [];
    if sample.clip >= 0 {
        let problem = sample_clip(s, root, sample, nodes, views, accessors, poses, plan.meshes, plan.weights);
        if problem.len > 0 { return problem; }
    }
    var skins = SkinPlan {};
    var skin = array_first(json::member(root,"skins"));
    while skin {
        skins.palettes.push(SkinPalette { node: skin });
        skin .= skin.next;
    }
    if skins.palettes.len > 0 { skins.world.resize(nodes.len,float4x4_identity); }
    var parent: i64[>..] = [];
    parent.resize(nodes.len, -1);
    for n, i in nodes {
        let list = json::member(n, "children");
        if list && array_len(list) < 0 { return "invalid glTF node children"; }
        var c = array_first(list);
        while c {
            let id = integer(c);
            if id < 0 || id >= nodes.len || parent[id] >= 0 { return "invalid glTF child index or parent"; }
            parent[id] = i;
            c .= c.next;
        }
    }
    // Every parent chain must end in a root, even outside the selected
    // scene. Mark each chain by its starting index to avoid recursion.
    var chain: i64[>..] = [];
    chain.resize(nodes.len,-1);
    for i in nodes.len {
        var j = i;
        while j >= 0 && chain[j] < 0 {
            chain[j] = i;
            j = parent[j];
        }
        if j >= 0 && chain[j] == i { return "cyclic glTF node hierarchy"; }
    }
    var queue: Visit[>..] = [];
    if scenes {
        let id = integer(json::member(root, "scene"), 0);
        if id < 0 || id >= array_len(scenes) { return "glTF scene index out of bounds"; }
        var scene = array_first(scenes);
        for i in id { if scene { scene .= scene.next; } }
        var entry = array_first(json::member(scene, "nodes"));
        while entry {
            let index = integer(entry);
            if index < 0 || index >= nodes.len || parent[index] >= 0 { return "invalid glTF root node"; }
            queue.push(Visit { index, float4x4_identity, false });
            entry .= entry.next;
        }
    } else {
        for i in nodes.len { if parent[i] < 0 { queue.push(Visit { i, float4x4_identity, false }); } }
    }

    var seen: bool[>..] = [];
    seen.resize(nodes.len, false);
    var head = 0;
    while head < queue.len {
        let entry = queue[head];
        head++;
        if seen[entry.id] { return "cycle or repeated root in glTF scene"; }
        seen[entry.id] = true;
        let n = nodes[entry.id];
        var trs = Transform {};
        let local, ok = node_matrix(n, trs, poses, entry.id);
        if !ok { return "invalid glTF node transform"; }
        // Traverse hidden children for validation without emitting instances.
        let collapsed = entry.collapsed || trs.scale == float3_0;
        let world = mul(entry.parent, local);
        var owner = -1;
        if graph && !collapsed {
            let name, named = json::as_string(json::member(n,"name"));
            if !named && json::member(n,"name") { return "invalid glTF node name"; }
            let extras, _ = json::as_string(json::member(n,"extras"));
            if json::member(n,"matrix") {
                let pose, simple = decompose(local);
                if !simple { return "glTF node matrix cannot be represented as TRS"; }
                trs = pose;
            }
            owner = add_node(s,entry.parent_node,trs,name,-1,extras);
        }
        let optical = bind_optics(s,owner,n);
        if optical != "" { return optical; }
        let id = integer(json::member(n, "mesh"));
        if id < -1 || id >= plan.meshes.len { return "glTF mesh index out of bounds"; }
        if skins.world.len > 0 { skins.world[entry.id] = world; }
        let skin_id = integer(json::member(n,"skin"));
        if skin_id < -1 || skin_id >= skins.palettes.len || (skin_id >= 0 && id < 0) {
            return "invalid glTF skin index or missing mesh";
        }
        let field = json::member(n,"weights");
        if field && id == -1 { return "glTF node weights require a mesh"; }
        // Only joint transforms affect a skin, even if its own node has
        // a collapsed scale. Unskinned descendants remain hidden.
        if id != -1 && (!collapsed || skin_id >= 0) {
            let sampled = if poses.len == 0 { -1 } else { poses[entry.id].weights };
            var current: Primitive[>..] = [];
            let primitives, problem = mesh_parts(s,plan,current,id,field,sampled,views,accessors);
            if problem.len != 0 { return problem; }
            let first = s.instances.len;
            let deferred = plan.shears.len;
            if skin_id >= 0 {
                // A joint may appear later in this traversal, even under
                // another root. Reserve the instance and pose it afterwards.
                if skins.jobs.len+primitives.len > 1048576 { return "too many glTF skin instances"; }
                for part, i in primitives {
                    let key = SkinKey { skin_id, plan.meshes[id].start+i, part.mesh };
                    skins.jobs.push(SkinJob { key, part.attributes, s.instances.len });
                    s.instances.push(Instance { -1, part.material, Transform {},part.mapping,-1,part.tangent });
                }
            } else if entry.parent == float4x4_identity && !json::member(n, "matrix") {
                // Preserve signed scales and avoid roundoff from composing
                // and decomposing the same local TRS on every round trip.
                for part in primitives { s.instances.push(Instance { part.mesh, part.material, trs,part.mapping,-1,part.tangent }); }
            } else {
                place_parts(s,world,primitives,plan.shears);
            }
            // Skin positions are in world space. Only bind them directly
            // at identity, otherwise keep them as separate untransformed
            // roots to avoid applying the mesh pose twice.
            if owner >= 0 && (skin_id < 0 || world == float4x4_identity) {
                if primitives.len > 1 { s.nodes[owner].primitive_count = primitives.len as i32; }
                for part,j in primitives {
                    let child = if primitives.len == 1 { owner }
                                else { add_node(s,owner,Transform {}) };
                    s.nodes[child].instance_id = first+j;
                    if plan.shears.len > deferred {
                        s.nodes[child].source_mesh = part.mesh;
                        s.nodes[child].source_tangent = part.tangent;
                    }
                }
            }
        }
        var c = array_first(json::member(n, "children"));
        while c {
            queue.push(Visit { integer(c), world, collapsed, owner });
            c .= c.next;
        }
    }
    if !scenes && queue.len != nodes.len { return "cyclic glTF node hierarchy"; }
    if s.instances.len == 0 { return "glTF pose has no visible mesh instances"; }
    return apply_skins(s,skins,seen,parent,views,accessors);
}

fn read_gltf(s: Scene&, path: const u8[:], text: const u8[:], bin: const u8[:],
             with_maps: bool = true, sample: AnimationSample = AnimationSample {}) -> const u8[:] {
    return with_document(s, path, text, bin, with_maps) { doc => pose_model(s, doc, sample) };
}

// These views borrow the decoded document for the duration of a film.
// Keep the backing JSON nodes, strings and external buffers in scope
// while the caller samples arbitrary times, including shutter offsets.
struct Document {
    root: json::Node? = null,
    meshes: const Span[:] = [],
    parts: const Primitive[:] = [],
    sources: const MorphSource[:] = [],
    defaults: const MorphWeights[:] = [],
    views: const View[:] = [],
    accessors: json::Node?[:] = [],
}

fn pose_model(s: Scene&, source: const Document&, sample: AnimationSample) -> const u8[:] {
    let root = source.root;
    guard root else { return "missing glTF document"; }
    // Only copy mesh descriptions. Sampled weights and materialized
    // variants belong to one pose and must never leak across frames.
    var plan = MeshPlan {};
    plan.meshes.append(source.meshes);
    plan.parts.append(source.parts);
    plan.sources.append(source.sources);
    plan.weights.append(source.defaults);
    let err = read_nodes(s, root, plan, source.views, source.accessors, sample);
    if err.len != 0 { return err; }
    let flat = finish_flat_normals(s);
    if flat != "" { return flat; }
    return finish_frames(s,plan.shears);
}

// An imported normal map without a TANGENT stream must see the same
// per-vertex frame that static export will supply. Generate after skinning,
// morphs and flat splits. Cache one stream per mesh and selected UV set.
fn generated_frame(s: Scene&, key: i64, cache: i32[>..]&) -> i32,const u8[:] {
    if cache.len == 0 { cache.resize(2*s.meshes.len,-1); }
    if cache[key] >= 0 { return cache[key],""; }
    let r = s.meshes[key/2];
    if r.vertex_count > 536870912/16-s.tangents.len { return -1,"glTF tangent storage exceeds 512 MiB"; }
    cache[key] = s.tangent_streams.len as i32;
    s.tangent_streams.push(TangentStream { key/2,s.tangents.len,key%2 });
    var sums: TangentSum[>..] = [];
    tangent_sums(s,r,sums,key%2 == 1);
    for &sum,i in sums {
        s.tangents.push(tangent_frame(unit_normal(s.normals[r.first_vertex+i]),sum));
    }
    return cache[key],"";
}

fn finish_frames(s: Scene&, shears: const ShearedPlacement[:]) -> const u8[:] {
    var sets: i32[>..] = [];
    tangent_sets(s,sets);
    var cache: i32[>..] = [];
    for i in s.instances.len {
        let item = s.instances[i];
        if item.tangent >= 0 { continue; }
        let key = tangent_key(s,item,sets);
        if key < 0 { continue; }
        let frame,err = generated_frame(s,key,cache);
        if err != "" { return err; }
        s.instances[i].tangent = frame;
    }
    for job in shears {
        let item = s.instances[job.instance];
        var baked = Mesh {};
        let err = bake(baked,s,s.meshes[item.mesh],job.world);
        if err != "" { return err; }
        let id = add_mesh(s,baked);
        let frame,issue = transform_frame(s,item.tangent,id,job.world);
        if issue != "" { return issue; }
        s.instances[job.instance].mesh = id;
        s.instances[job.instance].tangent = frame;
        s.instances[job.instance].transform = Transform {};
    }
    return "";
}

// Include the unsupported key without borrowing a slice of the decoded
// JSON after the reader exits. Keep control characters out of diagnostics.
var required_message: u8[256] = [0;256];
fn unsupported(key: const u8[:]) -> const u8[:] {
    let prefix = "unsupported required glTF extension ";
    required_message[..prefix.len].move_from(prefix);
    let count = min(key.len,required_message.len-prefix.len);
    for c,i in key[..count] {
        required_message[prefix.len+i] = if c >= 32 && c < 127 { c } else { '?' };
    }
    required_message[..prefix.len+count]
}

fn with_document<Use>(s: Scene&, path: const u8[:], text: const u8[:], bin: const u8[:],
                      with_maps: bool) -> const u8[:] {
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root .= gltf_json(text, doc, decoded);
    guard root else { return "invalid glTF JSON"; }
    let version, valid = json::as_string(json::member(json::member(root, "asset"), "version"));
    if !valid || version != "2.0" { return "expected a glTF 2.0 asset"; }
    let list = json::member(root, "extensionsRequired");
    if list && array_len(list) < 0 { return "invalid glTF extensionsRequired list"; }
    var required_lights = false;
    var required_coat = false;
    var required_variants = false;
    var ext = array_first(list);
    while ext {
        let key, ok = json::as_string(ext);
        if !ok { return "invalid glTF extensionsRequired entry"; }
        if key == "KHR_materials_clearcoat" { required_coat = true; }
        else if key == "KHR_lights_punctual" { required_lights = true; }
        else if key == "KHR_materials_variants" { required_variants = true; }
        else if key != "KHR_materials_anisotropy" && key != "KHR_materials_sheen" &&
                key != "KHR_animation_pointer" && key != "KHR_materials_transmission" && key != "KHR_materials_ior" && key != "KHR_materials_emissive_strength" &&
                key != "KHR_materials_unlit" && key != "KHR_texture_transform" {
            return unsupported(key);
        }
        ext .= ext.next;
    }
    let optical = read_cameras(s,root,required_lights);
    if optical != "" { return optical; }
    var storage: u8[>..] = [];
    var buffers: Buffer[>..] = [];
    var views: View[>..] = [];
    var plan = MeshPlan {};
    let buffer_err = load_buffers(root, path, bin, storage, buffers);
    if buffer_err.len != 0 { return buffer_err; }
    let view_err = load_views(root, buffers, bin, storage, views);
    if view_err.len != 0 { return view_err; }
    let names = read_variant_names(s,root,required_variants);
    if names.len > 0 { return names; }
    let mat_err = read_materials(s, root, path, views, with_maps, required_coat);
    if mat_err.len != 0 { return mat_err; }
    var accessors: json::Node?[>..] = [];
    var a = array_first(json::member(root, "accessors"));
    while a { accessors.push(a); a .= a.next; }
    let mesh_err = read_primitives(s, root, views, accessors, plan);
    if mesh_err.len != 0 { return mesh_err; }
    return Use(Document { root, plan.meshes[..], plan.parts[..], plan.sources[..],
                          plan.weights[..], views[..], accessors[..] });
}

fn read_glb(s: Scene&, path: const u8[:], data: const u8[:],
            with_maps: bool = true, sample: AnimationSample = AnimationSample {}) -> const u8[:] {
    let text, bin, ok = glb_chunks(data);
    if !ok { return "invalid GLB 2.0 header or chunk range"; }
    return read_gltf(s, path, text, bin, with_maps, sample);
}
