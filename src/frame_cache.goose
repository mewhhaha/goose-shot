// Reuse projection and acceleration data for consecutive render samples.
// The directions, random numbers and shaded pixels are always evaluated
// for the current sample. Only the immediately preceding setup is kept.
namespace frame_cache;
import .render;

root struct State {
    world: World&, tree: Tree&, grid: ShadowGrid&, shaders: Shading&,
    camera: Camera = Camera {},
    config: Render = Render {},
    positions: float3[>..] = [],
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    tangents: float4[>..] = [],
    tangent_streams: TangentStream[>..] = [],
    variants: VariantMap[>..] = [],
    chart_masks: i32[>..] = [],
    faces: int3[>..] = [],
    meshes: MeshRange[>..] = [],
    instances: Instance[>..] = [],
    lights: Light[>..] = [],
    suns: Sun[>..] = [],
    materials: Material[>..] = [],
    ready: bool = false,
    geometry_ready: bool = false,
    has_maps: bool = false,
    has_decals: bool = false,
    fixed_input: bool = false,
}

// All inputs here are packed value types. Compare the bytes, including
// the sign of a floating-point zero, before keeping the previous setup.
fn retain<T>(old: T[>..]&, current: const T[:]) -> bool {
    if old.len == current.len && bytes_of(old[..]) == bytes_of(current) { return true; }
    old.clear();
    old.append(current);
    false
}

fn matches(state: State&, s: const Scene&, var cfg: Render, fixed_input: bool) -> bool {
    cfg.seed = 0; // used by exposure, independent of geometry and projection
    let maps = s.textures.len > 0 || s.wear_layers.len > 0 || s.shader_bindings.len > 0;
    let previous = state.ready;
    var same = previous && state.config == cfg && state.has_decals == (s.decals.len > 0) && maps == state.has_maps && state.fixed_input == fixed_input;
    state.config = cfg;
    state.has_maps = maps;
    state.has_decals = s.decals.len > 0;
    state.fixed_input = fixed_input;
    state.ready = true;
    if !retain(state.lights,s.lights) { same = false; }
    if !retain(state.suns,s.suns) { same = false; }
    if !retain(state.materials,s.materials) { same = false; }

    // With --input and no --clip the immutable model replaces all
    // geometry and transforms on every draw. Avoid a second snapshot.
    if !fixed_input {
        if !retain(state.instances,s.instances) && previous {
            // A moved instance already needs a rebuild. Avoid scanning
            // the mesh buffers while it moves. Refresh their snapshot
            // before accepting any match after the movement stops.
            state.geometry_ready = false;
            return false;
        }
        if !state.geometry_ready { same = false; }
        state.geometry_ready = true;
        if !retain(state.meshes,s.meshes) { same = false; }
        if !retain(state.positions,s.positions) { same = false; }
        if !retain(state.faces,s.faces) { same = false; }
        if !retain(state.normals,s.normals) { same = false; }
        if !retain(state.uvs,s.uvs) { same = false; }
        if !retain(state.uvs1,s.uvs1) { same = false; }
        if !retain(state.colors,s.colors) { same = false; }
        if !retain(state.tangents,s.tangents) { same = false; }
        if !retain(state.tangent_streams,s.tangent_streams) { same = false; }
        if !retain(state.variants,s.variant_maps) { same = false; }
        // Replacing an image by a procedural map in the same slot can
        // remove the last consumer of a generated vertex frame.
        if state.chart_masks.len != s.materials.len {
            state.chart_masks.resize(s.materials.len,0);
            same = false;
        }
        for &mask,i in state.chart_masks {
            let current = if asset::procedural_normal(s,i as i32) { -1 } else { asset::normal_set(s,i as i32) };
            if mask != current { mask = current; same = false; }
        }
    }
    same
}

enum Change { Rebuild, CameraOnly, Unchanged }

// Bound additional storage for authored or posed geometry. The already
// retained static model needs no geometry snapshot, regardless of size.
fn fits(s: const Scene&, fixed_input: bool) -> bool {
    var bytes = bytes_of(s.lights[..]).len + bytes_of(s.suns[..]).len + bytes_of(s.materials[..]).len;
    if !fixed_input {
        bytes += bytes_of(s.positions[..]).len + bytes_of(s.normals[..]).len + bytes_of(s.uvs[..]).len + bytes_of(s.uvs1[..]).len + bytes_of(s.colors[..]).len +
                 bytes_of(s.tangents[..]).len + bytes_of(s.tangent_streams[..]).len +
                 bytes_of(s.variant_maps[..]).len + 4*s.materials.len +
                 bytes_of(s.faces[..]).len + bytes_of(s.meshes[..]).len + bytes_of(s.instances[..]).len;
    }
    bytes <= 32*1024*1024
}

fn update(state: State&, s: const Scene&, cfg: Render, lut: Energy&,
          reuse: bool, fixed_input: bool) -> Change {
    // An authored mask may change pixels without changing geometry.
    let keep = reuse && (fixed_input || !masked_scene(s)) && fits(s,fixed_input);
    let same = keep && matches(state,s,cfg,fixed_input);
    if !keep { state.ready = false; }
    if same {
        if cfg.filter_gloss { gloss::prepare(state.shaders,s); }
        if bytes_of([state.camera]) == bytes_of([s.camera]) { return Change.Unchanged; }
        plan_camera(s,cfg,state.world,state.shaders);
        state.camera = s.camera;
        return Change.CameraOnly;
    }
    prepare(s,cfg,state.world,state.tree,state.grid,lut,state.shaders);
    state.camera = s.camera;
    Change.Rebuild
}
