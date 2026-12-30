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
                  poses: const Transform[:], name: const u8[:] = "") -> const u8[:] {
    let glb = file_format::has_suffix(path, ".glb");
    if !glb && !file_format::has_suffix(path, ".gltf") { return "animation needs a .glb or .gltf file"; }
    let checked = asset::check_scene(scene);
    if checked.len != 0 { return checked; }
    var out: u8[>..] = [];
    let err = asset::write_animation(out,scene,glb,times,poses,name);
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
    scene.positions.clear();
    scene.normals.clear();
    scene.uvs.clear();
    scene.faces.clear();
    scene.meshes.clear();
    scene.instances.clear();
    scene.nodes.clear();
    scene.node_text.clear();
    scene.nodes.append(s.nodes);
    scene.node_text.append(s.node_text);
    scene.positions.append(s.positions);
    scene.normals.append(s.normals);
    scene.uvs.append(s.uvs);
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
        if node.source_mesh >= 0 { return "cannot animate a baked shear"; }
        if node.parent >= 0 {
            let pose, ok = asset::decompose(world[i]);
            if !ok { return "node hierarchy produces a shear or singular transform"; }
            node.local = pose;
        }
    }
    for &node in nodes {
        if node.instance_id >= 0 { scene.instances[node.instance_id].transform = node.local; }
    }
    return "";
}
