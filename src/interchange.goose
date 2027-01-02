// Public file API. The extension selects the format. An empty string means
// success. The source scene is never mutated by an export.
import .asset_obj;
import .asset_gltf;
import .format_path;
import .mesh_parts;

fn save_scene(scene: const Scene&, path: const u8[:]) -> const u8[:] {
    let checked = asset::check_scene(scene);
    if checked.len != 0 { return checked; }
    var out: u8[>..] = [];
    let glb = file_format::has_suffix(path, ".glb");
    let err = if glb || file_format::has_suffix(path, ".gltf") { asset::write_gltf(out, scene, glb) }
              else if file_format::has_suffix(path, ".obj") { asset::write_obj(out, scene) }
              else { "expected a .glb, .gltf or .obj file" };
    if err.len != 0 { return err; }
    if !write_file_atomic(path, out) { return "unable to write model file"; }
    return "";
}

// Frame-major local transforms, starting at the base pose at time zero.
// Explicit nodes first, followed by any unbound instances in scene order.
fn save_animation(scene: const Scene&, path: const u8[:], times: const f32[:],
                  poses: const Transform[:], name: const u8[:] = "",
                  materials: MaterialKeys = MaterialKeys {}) -> const u8[:] {
    let glb = file_format::has_suffix(path, ".glb");
    if !glb && !file_format::has_suffix(path, ".gltf") { return "animation needs a .glb or .gltf file"; }
    let checked = asset::check_scene(scene);
    if checked.len != 0 { return checked; }
    var out: u8[>..] = [];
    let err = asset::write_animation(out,scene,glb,times,poses,name,materials);
    if err.len != 0 { return err; }
    if !write_file_atomic(path, out) { return "unable to write animation file"; }
    return "";
}

fn save_mesh(mesh: const Mesh&, path: const u8[:]) -> const u8[:] {
    var scene = Scene {};
    let id = add_mesh(scene, mesh);
    instance(scene, id, Transform {}, Material {});
    return save_scene(scene, path);
}

fn read_model_file(s: Scene&, path: const u8[:], with_maps: bool = true,
                   sample: asset::AnimationSample = asset::AnimationSample {}) -> const u8[:] {
    var data: u8[>..] = [];
    if !read_file(path, data) { return "unable to read model file"; }
    if file_format::has_suffix(path, ".glb") { return asset::read_glb(s, path, data, with_maps, sample); }
    if file_format::has_suffix(path, ".gltf") { return asset::read_gltf(s, path, data, "", with_maps, sample); }
    if file_format::has_suffix(path, ".obj") { return asset::read_obj(s, data); }
    return "expected a .glb, .gltf or .obj file";
}

// Import geometry and materials, leaving the current camera and lighting in
// place. Parse into scratch storage so a failed load preserves the caller.
fn load_scene(scene: Scene&, path: const u8[:]) -> const u8[:] {
    return import_scene(scene, path, asset::AnimationSample {});
}

// Sample a zero-based glTF animation at a time in seconds. Each channel
// holds its first and last values outside its own interval.
fn load_scene_at(scene: Scene&, path: const u8[:], clip: i64, time: f32) -> const u8[:] {
    if clip < 0 || !asset::finite(time) { return "invalid glTF animation index or time"; }
    if !file_format::has_suffix(path, ".glb") && !file_format::has_suffix(path, ".gltf") {
        return "animation needs a .glb or .gltf file";
    }
    return import_scene(scene, path, asset::AnimationSample { clip, time });
}

fn import_scene(scene: Scene&, path: const u8[:], sample: asset::AnimationSample) -> const u8[:] {
    var s = Scene {};
    let err = read_model_file(s, path, true, sample);
    if err.len != 0 { return err; }
    return apply_model(scene, s);
}

// Preserve the film's lights, camera and environment. Copy into the
// current pose before resolving map indices or deforming any meshes.
fn apply_model(scene: Scene&, s: const Scene&) -> const u8[:] {
    return asset::stage_model(scene,s,false);
}

// The CLI supplies the shared image ranges after applying all overrides.
fn asset::stage_model(scene: Scene&, s: const Scene&, shared: bool) -> const u8[:] {
    let maps = replace_model_maps(scene,s,shared);
    if maps.len != 0 { return maps; }
    scene.look_text.clear();
    scene.look_text.append(s.look_text);
    scene.map_labels.clear();
    scene.map_labels.append(s.map_labels);
    scene.material_names.clear();
    scene.material_names.append(s.material_names);
    scene.variant_names.clear();
    scene.variant_names.append(s.variant_names);
    scene.variant_maps.clear();
    scene.variant_maps.append(s.variant_maps);
    scene.positions.clear();
    scene.normals.clear();
    scene.uvs.clear();
    scene.uvs1.clear();
    scene.colors.clear();
    scene.tangents.clear();
    scene.tangent_streams.clear();
    scene.faces.clear();
    scene.meshes.clear();
    scene.instances.clear();
    scene.nodes.clear();
    scene.node_text.clear();
    scene.nodes.append(s.nodes);
    scene.node_text.append(s.node_text);
    scene.rig_text.clear();
    scene.rig_text.append(s.rig_text);
    scene.palettes.clear();
    scene.palettes.append(s.palettes);
    scene.inverse_binds.clear();
    scene.inverse_binds.append(s.inverse_binds);
    scene.attachments.clear();
    scene.attachments.append(s.attachments);
    scene.bind_vertices.clear();
    scene.bind_vertices.append(s.bind_vertices);
    scene.bind_faces.clear();
    scene.bind_faces.append(s.bind_faces);
    scene.cameras.clear();
    scene.cameras.append(s.cameras);
    scene.punctual.clear();
    scene.punctual.append(s.punctual);
    scene.require_punctual = s.require_punctual;
    scene.positions.append(s.positions);
    scene.normals.append(s.normals);
    scene.uvs.append(s.uvs);
    scene.uvs1.append(s.uvs1);
    scene.colors.append(s.colors);
    scene.tangents.append(s.tangents);
    scene.tangent_streams.append(s.tangent_streams);
    scene.faces.append(s.faces);
    scene.meshes.append(s.meshes);
    scene.instances.append(s.instances);
    return "";
}

// Combine all visible objects into one indexed mesh in world coordinates.
fn load_mesh(mesh: Mesh&, path: const u8[:]) -> const u8[:] {
    var s = Scene {};
    let err = read_model_file(s, path, false);
    if err.len != 0 { return err; }
    return flatten_model(mesh,s);
}

fn flatten_model(mesh: Mesh&, s: const Scene&) -> const u8[:] {
    var world = Mesh {};
    for item in s.instances {
        let failed = asset::bake(world, s, s.meshes[item.mesh], asset::matrix(item.transform));
        if failed.len != 0 { return failed; }
    }
    asset::copy_part(mesh,world,asset::whole_mesh(world));
    return "";
}

// Retain a single decoded base model for a sequence or shutter exposure.
// With no animation, all object transforms can be resolved up front.
fn with_input<Run>(model: Scene&, path: const u8[:], clip: i64) -> const u8[:] {
    if clip < 0 {
        if path.len > 0 {
            let err = read_model_file(model,path);
            if err.len > 0 { return err; }
        }
        Run(asset::Document {});
        return "";
    }
    let glb = file_format::has_suffix(path, ".glb");
    if !glb && !file_format::has_suffix(path, ".gltf") {
        return "animation needs a .glb or .gltf file";
    }
    var data: u8[>..] = [];
    if !read_file(path, data) { return "unable to read model file"; }
    var text: const u8[:] = data[..];
    var bin: const u8[:] = data[..0];
    if glb {
        let json_data, binary_data, valid = asset::glb_chunks(data);
        if !valid { return "invalid GLB 2.0 header or chunk range"; }
        text = json_data;
        bin = binary_data;
    }
    return asset::with_document(model, path, text, bin, true) { source =>
        Run(source);
        ""
    };
}

// Recompute the render transforms after editing local poses. Validate the
// complete hierarchy before changing any instances. Baked shear is static.
fn evaluate_nodes(scene: Scene&) -> const u8[:] {
    asset::resolve_nodes(scene,false)
}

// A static reader can include meshes with a previously baked world shear.
// Those vertices are already in world space. Keep their instance poses.
fn asset::resolve_nodes(scene: Scene&, retain_baked: bool) -> const u8[:] {
    var nodes: SceneNode[>..] = [];
    let err = asset::node_table(scene,nodes);
    if err.len != 0 { return err; }
    var world: float4x4[>..] = [];
    for &node in nodes {
        let local = asset::matrix(node.local);
        world.push(if node.parent < 0 { local } else { mul(world[node.parent],local) });
    }
    for &node,i in nodes {
        if node.instance_id < 0 { continue; }
        if node.source_mesh >= 0 {
            if !retain_baked { return "cannot animate a baked shear"; }
            continue;
        }
        if node.parent >= 0 {
            let pose, ok = asset::decompose(world[i]);
            if !ok { return "node hierarchy produces a shear or singular transform"; }
            node.local = pose;
        }
    }
    for &node in nodes {
        if node.instance_id >= 0 && node.source_mesh < 0 {
            scene.instances[node.instance_id].transform = node.local;
        }
    }
    return "";
}

// Split one local-pose sequence into named actions sharing a scene.
fn save_actions(scene: const Scene&, path: const u8[:], times: const f32[:],
                poses: const Transform[:], actions: const ActionRange[:]) -> const u8[:] {
    let glb = file_format::has_suffix(path,".glb");
    if !glb && !file_format::has_suffix(path,".gltf") { return "actions need a .glb or .gltf file"; }
    if actions.len == 0 { return "expected at least one action"; }
    for &a in actions {
        if a.root >= 0 && a.root < scene.nodes.len && scene.nodes[a.root].parent != -1 {
            return "action root must be a scene root";
        }
    }
    let issue = asset::check_scene(scene);
    if issue.len != 0 { return issue; }
    var targets: asset::TransformTarget[>..] = [];
    let err = asset::transform_targets(scene,times,poses,targets,false,true);
    if err.len > 0 { return err; }
    let clip = asset::TransformClip { times,poses,targets[..] };
    var out: u8[>..] = [];
    let result = asset::write_document(out,scene,glb,clip,asset::SkinData {},actions);
    if result.len > 0 { return result; }
    if !write_file_atomic(path,out) { return "unable to write actions file"; }
    return "";
}

// A missing name returns -1, a duplicate returns -2. Include indices in
// the list so a caller can select one of several same-named source clips.
fn action_index(doc: const asset::Document&, name: const u8[:], choices: u8[>..]&) -> i64 {
    var entry = asset::array_first(json::member(doc.root,"animations"));
    var found = -1;
    var index = 0;
    choices.clear();
    while entry {
        let label, ok = json::as_string(json::member(entry,"name"));
        if index != 0 { choices.append(", "); }
        format(choices,index," ");
        if ok {
            json::format_string(choices,label);
            if label == name { found = if found == -1 { index } else { -2 }; }
        } else { choices.append("(unnamed)"); }
        index++;
        entry .= entry.next;
    }
    if index == 0 { choices.append("(none)"); }
    return found;
}

fn load_action(scene: Scene&, path: const u8[:], name: const u8[:], time: f32,
               choices: u8[>..]&) -> const u8[:] {
    choices.clear();
    if name.len == 0 || !asset::finite(time) { return "invalid action name or time"; }
    var model = Scene {};
    var issue: const u8[:] = "";
    let err = with_input(model,path,0) { input =>
        let id = action_index(input,name,choices);
        if id < 0 { issue = if id == -1 { "missing animation name" } else { "ambiguous animation name" }; }
        else { issue = asset::pose_model(model,input,asset::AnimationSample { id,time }); }
    };
    if err.len != 0 { return err; }
    if issue.len != 0 { return issue; }
    return apply_model(scene,model);
}

// Export independent, exact glTF curves. The second result identifies
// the zero-based offending channel or -1 for file or scene diagnostics.
fn save_tracks(scene: const Scene&, path: const u8[:], name: const u8[:],
               curves: const CurveTrack[:]) -> const u8[:], i64 {
    let glb = file_format::has_suffix(path,".glb");
    if !glb && !file_format::has_suffix(path,".gltf") { return "tracks need a .glb or .gltf file",-1; }
    if name.len == 0 || !events::valid_text(name) { return "invalid curve animation name",-1; }
    if curves.len == 0 { return "need at least one curve",-1; }
    let problem = asset::check_scene(scene);
    if problem.len > 0 { return problem,-1; }
    let checked, channel = asset::check_curves(scene,curves);
    if checked.len > 0 { return checked,channel; }
    var out: u8[>..] = [];
    let err = asset::write_document(out,scene,glb,asset::TransformClip { name: name },asset::SkinData {},[],curves);
    if err.len > 0 { return err,-1; }
    if !write_file_atomic(path,out) { return "unable to write tracks file",-1; }
    return "",-1;
}

// Capture a compatible sample using stable, base-local vertex IDs. Mesh
// and frame are included in diagnostics for batch importers.
fn capture_morph(base: const Mesh&, sample: const Mesh&, base_ids: const i64[:],
                 mesh: i32, frame: i64, changes: rig::Delta[>..]&, error: u8[>..]&) -> bool {
    error.clear();
    var why: const u8[:] = "";
    if base_ids.len != base.positions.len || sample.colors != base.colors || sample.uvs1 != base.uvs1 || sample.uvs != base.uvs || sample.faces != base.faces {
        why = "changed topology, UVs or vertex count";
    } else {
        for id,i in base_ids {
            if id != i { why = "changed vertex order"; break; }
        }
    }
    var scratch: rig::Delta[>..] = [];
    if why.len == 0 && !rig::capture(base,sample,scratch) { why = "changed vertex correspondence"; }
    for &d in scratch {
        if !asset::finite(d.position) || !asset::finite(d.normal) {
            why = "nonfinite morph delta";
            break;
        }
    }
    if why.len != 0 {
        format(error,"mesh ",mesh," frame ",frame," ",why);
        return false;
    }
    changes.clear();
    changes.append(scratch);
    return true;
}

// The second result identifies the affected target, override or channel.
// A file-level problem uses -1. The writer never edits the bind mesh.
fn save_morphs(scene: const Scene&, path: const u8[:], mesh: i32, targets: const MorphTarget[:],
               overrides: const MorphOverride[:] = [], curves: const CurveTrack[:] = [],
               name: const u8[:] = "Morph", tangents: bool = false) -> const u8[:], i64 {
    let glb = file_format::has_suffix(path,".glb");
    if !glb && !file_format::has_suffix(path,".gltf") { return "morphs need a .glb or .gltf file",-1; }
    if curves.len > 0 && (name.len == 0 || !events::valid_text(name)) { return "invalid morph clip name",-1; }
    let issue = asset::check_scene(scene);
    if issue.len > 0 { return issue,-1; }
    var nodes: SceneNode[>..] = [];
    let graph = asset::node_table(scene,nodes);
    if graph.len > 0 { return graph,-1; }
    let shapes = asset::Shapes { mesh,targets,overrides,tangents };
    let problem, index = asset::check_shapes(scene,nodes,shapes);
    if problem.len != 0 { return problem,index; }
    let bad, channel = asset::check_curves(scene,curves,mesh,targets.len);
    if bad.len > 0 { return bad,channel; }
    var out: u8[>..] = [];
    let err = asset::write_document(out,scene,glb,asset::TransformClip { name: name },
                                    asset::SkinData {},[],curves,shapes);
    if err.len > 0 { return err,-1; }
    if !write_file_atomic(path,out) { return "unable to write morph file",-1; }
    return "",-1;
}
