// Goose Shot uses a right-handed coordinate system with Y up.
// Geometry is indexed and shared. Each face addresses three vertices.
import std;
import vec;
import quat;
import .rig_types;
import .shader_types;
import .triplanar_types;
import .decal_types;
import .screen_types;
import .cutscene_types;

root struct Mesh {
    positions: float3[>..] = [],
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [], // linear RGBA, absent means opaque white
    faces: int3[>..] = [],
}

struct MeshRange {
    first_vertex: i64,
    vertex_count: i64,
    first_face: i64,
    face_count: i64,
    has_uv1: bool = false,
    has_color: bool = false,
}

struct Transform {
    translation: float3 = float3_0,
    rotation: floatq = floatq_identity,
    scale: float3 = float3_1,
}

// Images share one contiguous scene buffer. Procedural maps are evaluated
// at the shading point and need no pixel storage.
enum PatternKind { Checker, Noise, Marble, Wood }

struct Pattern {
    kind: PatternKind,
    a: float3 = float3_0,
    b: float3 = float3_1,
    scale: float3 = float3_1,
    offset: float3 = float3_0,
    seed: u32 = 0,
    warp: f32 = 1.0,
    use_uv: bool = false,
}

// glTF / WebGL codes. Scene-created images retain bilinear repeat.
// An omitted filter leaves the choice to the reader. Our CPU renderer
// samples it as linear, but a consumer may choose mipmapped filtering.
let AUTO_FILTER: i32 = -1;
struct TextureSampler {
    wrap_s: i32 = 10497, wrap_t: i32 = 10497,
    mag: i32 = 9729, minify: i32 = 9729,
}
fn hash(s: TextureSampler) -> u64 {
    hash_combine(hash_combine(::hash(s.wrap_s),::hash(s.wrap_t)),
                 hash_combine(::hash(s.mag),::hash(s.minify)))
}

fn valid_sampler(s: TextureSampler) -> bool {
    for mode in [s.wrap_s,s.wrap_t] {
        if mode != 10497 && mode != 33071 && mode != 33648 { return false; }
    }
    (s.mag == AUTO_FILTER || s.mag == 9728 || s.mag == 9729) &&
    (s.minify == AUTO_FILTER || s.minify == 9728 || s.minify == 9729 || (s.minify >= 9984 && s.minify <= 9987))
}

enum Texture {
    Image { first: i64, width: i64, height: i64, alpha: bool = false,
            sampler: TextureSampler = TextureSampler {} },
    Procedural { pattern: Pattern },
}

// Name bytes followed by a raw JSON value in look_text. A name of
// length -1 is absent. An empty string is distinct from an absent name.
struct MapLabel { start: i64, name_len: i64, extras_len: i64 }
struct TextureLabels { image: i32 = -1, texture: i32 = -1, sampler: i32 = -1 }

// Zero selects TEXCOORD_0. One selects the optional second layout.
struct UVSets {
    base_color: u8 = 0, normal: u8 = 0, metallic_roughness: u8 = 0, emission: u8 = 0,
    clearcoat: u8 = 0, coat_roughness: u8 = 0, transmission: u8 = 0, occlusion: u8 = 0,
    anisotropy: u8 = 0, sheen_color: u8 = 0, sheen_roughness: u8 = 0,
    specular: u8 = 0, specular_color: u8 = 0, thickness: u8 = 0,
}

enum ScalarChannel { Red, Green, Blue, Alpha }
struct wear::Mask {
    texture: i32 = -1, vertex: bool = false, channel: ScalarChannel = ScalarChannel.Red,
    amount: f32 = 1, invert: bool = false, uv_set: u8 = 0, offset: float3 = float3_0,
}
struct wear::Layer {
    owner: i64, base: i32, exposed: i32, mask: wear::Mask,
}

struct Material {
    albedo: float3 = float3 { 0.6, 0.6, 0.6 },
    roughness: f32 = 0.5,
    metallic: f32 = 0.0,
    emission: float3 = float3_0,
    ior: f32 = 1.5,
    clearcoat: f32 = 0.0,
    coat_roughness: f32 = 0.15,
    transmission: f32 = 0.0,
    texture: i32 = -1,
    uv_scale: float2 = float2_1,
    uv_offset: float2 = float2_0,
    uv_rotation: f32 = 0.0, // radians around the UV origin
    // All slots share a UV transform. Base color, sheen color, specular
    // color and emission use sRGB. Scalar factors multiply linear channels.
    normal_texture: i32 = -1,
    normal_scale: f32 = 1.0,
    metallic_roughness_texture: i32 = -1,
    emission_texture: i32 = -1,
    camera_visible: bool = true, // keep shadows and secondary rays when hidden
    clearcoat_texture: i32 = -1,       // R
    coat_roughness_texture: i32 = -1,  // G
    transmission_texture: i32 = -1,    // R
    alpha: f32 = 1.0,                 // linear baseColorFactor.a
    alpha_mask: bool = false,          // use alpha_cutoff for binary visibility
    alpha_cutoff: f32 = 0.5,
    occlusion_texture: i32 = -1,
    occlusion_strength: f32 = 1.0,
    uv_sets: UVSets = UVSets {},
    wear_layer: i32 = -1,
    shader_id: i32 = -1,
    unlit_base: bool = false, // Imported KHR_materials_unlit stores base RGB in emission.
    anisotropy: f32 = 0, anisotropy_rotation: f32 = 0, // radians from +U toward +V
    anisotropy_texture: i32 = -1, // linear tangent direction RG, strength B
    sheen_color: float3 = float3_0, sheen_roughness: f32 = 0,
    sheen_color_texture: i32 = -1, sheen_roughness_texture: i32 = -1, // sRGB, linear alpha
    subsurface: f32 = 0, // share of diffuse direct lighting that travels laterally
    subsurface_radius: float3 = float3_0, // maximum RGB travel in scene units
    projection: triplanar::Mapping = triplanar::Mapping {},
    rough_transmission: bool = false, // use visible GGX microfacets for refraction
    alpha_blend: bool = false, // sample linear opacity for glTF BLEND
    double_sided: bool = false, // glTF flag, also controls back faces on blended layers
    specular: f32 = 1, specular_color: float3 = float3_1, // dielectric weight and linear F0 tint
    specular_texture: i32 = -1, specular_color_texture: i32 = -1, // linear alpha, sRGB
    // KHR_materials_volume. Negative one keeps the original Goose
    // interface. Zero selects a thin sheet. Positive denotes a closed
    // medium. Its actual path length is measured in world space.
    thickness: f32 = -1, thickness_texture: i32 = -1, // mesh units, linear green
    attenuation_color: float3 = float3_1,
    attenuation_distance: f32 = 0, // world units, zero omits the field (infinite)
}

fn valid_volume(m: const Material&) -> bool {
    let c = m.attenuation_color;
    if m.thickness == -1 {
        return m.thickness_texture == -1 && m.attenuation_distance == 0 && c == float3_1;
    }
    !m.unlit_base && m.thickness >= 0 && is_finite(m.thickness) &&
    m.attenuation_distance >= 0 && is_finite(m.attenuation_distance) &&
    c.x >= 0 && c.x <= 1 && c.y >= 0 && c.y <= 1 && c.z >= 0 && c.z <= 1
}

inline fn absorbs(m: const Material&) -> bool {
    m.thickness > 0 && m.attenuation_distance > 0 && m.attenuation_color != float3_1
}

inline fn custom_specular(m: const Material&) -> bool {
    m.specular != 1 || m.specular_color != float3_1 || m.specular_texture >= 0 || m.specular_color_texture >= 0
}

fn valid_specular(m: const Material&) -> bool {
    let c = m.specular_color;
    m.specular >= 0 && m.specular <= 1 && c.x >= 0 && c.y >= 0 && c.z >= 0 &&
    is_finite(c.x) && is_finite(c.y) && is_finite(c.z) && (!m.unlit_base || !custom_specular(m))
}

inline fn diffusion_enabled(m: const Material&) -> bool {
    m.subsurface > 0 && m.subsurface_radius != float3_0
}

fn valid_fibers(m: const Material&) -> bool {
    for s in [m.anisotropy,m.sheen_color.x,m.sheen_color.y,m.sheen_color.z,m.sheen_roughness] {
        if !(s >= 0 && s <= 1) { return false; }
    }
    abs(m.anisotropy_rotation) <= 1e12
}

inline fn has_layer_maps(m: const Material&) -> bool {
    m.clearcoat_texture >= 0 || m.coat_roughness_texture >= 0 || m.transmission_texture >= 0 ||
    m.anisotropy_texture >= 0 || m.sheen_color_texture >= 0 || m.sheen_roughness_texture >= 0 ||
    m.specular_texture >= 0 || m.specular_color_texture >= 0 || m.thickness_texture >= 0
}

inline fn has_finish_maps(m: const Material&) -> bool {
    m.projection.space != triplanar::Space.UV || m.shader_id >= 0 || m.wear_layer >= 0 || has_fixed_maps(m)
}

inline fn has_fixed_maps(m: const Material&) -> bool {
    m.texture >= 0 || m.metallic_roughness_texture >= 0 || m.occlusion_texture >= 0 || has_layer_maps(m)
}

struct LookName { offset: i64 = 0, size: i64 = 0 }
struct VariantMap { variant: i32, material: i32, next: i32 = -1 }

// One mesh can have different authored UV frames in different materials.
// A generated stream may be reused only for the same chart and geometry.
struct TangentStream { mesh: i64, first: i64, generated_uv: i64 = -1, geometry: u64 = 0 }

struct Instance {
    mesh: i32,
    material: i32,
    transform: Transform = Transform {},
    mapping: i32 = -1,
    original: i32 = -1, // default material during a variant preview
    tangent: i32 = -1, // optional index into Scene.tangent_streams
    frame_mesh: i32 = -1, // imported local mesh, including before a shear
}

struct Camera {
    eye: float3 = float3 { 0.0, 1.5, 5.0 },
    aim: float3 = float3 { 0.0, 0.8, 0.0 },
    up: float3 = float3 { 0.0, 1.0, 0.0 },
    fov: f32 = 36.0,     // vertical degrees
    near: f32 = 0.001,
    focus: f32 = 5.0,
    aperture: f32 = 0.0, // lens radius in scene units
    blades: i32 = 0, // 0 for a disk or 3–64 for an inscribed regular polygon
    blade_angle_deg: f32 = 0.0, // first vertex, from camera right toward up
    anamorphic_squeeze: f32 = 1.0, // divide the pupil's horizontal extent by this
    ortho_height: f32 = 0.0, // vertical span in scene units, zero selects perspective
    aspect: f32 = 0, // optional width/height of the authored camera gate
    far: f32 = 0,    // zero disables far clipping
}

struct Sun {
    direction: float3, // From the sun toward the scene.
    radius_deg: f32,   // Angular radius, zero for parallel rays.
    irradiance: float3,
}

struct Light {
    center: float3,
    intensity: float3,
    // Half-edges for a rectangle, zero for a point source.
    u: float3 = float3_0,
    v: float3 = float3_0,
    two_sided: bool = false,
    cast_shadow: bool = false,
    beam: cutscene::Beam = cutscene::Beam {},
}

// Film-authored texels live in the scene. The CLI can borrow immutable
// model images and overrides for the lifetime of a single pose. Each
// group of descriptors keeps offsets relative to its own pixel array.
enum FileImages {
    None,
    Shared {
        first: i64, split: i64, end: i64,
        model: const float3[>..]&, maps: const float3[>..]&,
    },
}

// Endpoints are inclusive indices into the sampled time array.
struct ActionRange {
    name: const u8[:],
    first: i64,
    last: i64,
    root: i64,
    looped: bool = false,
    extract: bool = false,
}

struct SceneNode {
    parent: i64 = -1,
    instance_id: i64 = -1,
    local: Transform = Transform {},
    start: i64 = 0, name_len: i64 = 0, extras_len: i64 = 0,
    // Preserve the local mesh when rendering needs a baked world shear.
    source_mesh: i32 = -1,
    physics_root: bool = false, // derived from extras when validating an export
    camera: i64 = -1,
    light: i64 = -1,
    source_tangent: i32 = -1,
    // Number of synthetic identity children for an imported glTF mesh.
    primitive_count: i32 = 0,
}

root struct Scene {
    nodes: SceneNode[>..] = [],
    node_text: u8[>..] = [],
    rig_text: u8[>..] = [],
    cameras: cutscene::Lens[>..] = [],
    punctual: cutscene::Lamp[>..] = [],
    require_punctual: bool = false,
    positions: float3[>..] = [],
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [], // linear RGBA, absent means opaque white
    tangent_streams: TangentStream[>..] = [],
    tangents: float4[>..] = [],
    faces: int3[>..] = [], // global indices, even for the second mesh
    meshes: MeshRange[>..] = [],
    materials: Material[>..] = [],
    wear_layers: wear::Layer[>..] = [],
    decals: decal::Projector[>..] = [],
    screen_passes: screen::Stage[>..] = [],
    shader_programs: shader::Program[>..] = [],
    shader_operations: shader::Node[>..] = [],
    shader_parameters: shader::Parameter[>..] = [],
    shader_bindings: shader::Binding[>..] = [],
    shader_values: float3[>..] = [],
    look_text: u8[>..] = [],
    material_names: LookName[>..] = [],
    map_labels: MapLabel[>..] = [],
    texture_labels: TextureLabels[>..] = [], // sparse tail, indexed by texture
    variant_names: LookName[>..] = [],
    variant_maps: VariantMap[>..] = [],
    instances: Instance[>..] = [],
    lights: Light[>..] = [],
    suns: Sun[>..] = [],
    textures: Texture[>..] = [],
    texels: float3[>..] = [], // linear RGB, top row first
    camera: Camera = Camera {},
    environment: float3 = float3 { 0.05, 0.06, 0.08 },
    exposure: f32 = 1.0,
    environment_texture: i32 = -1,
    environment_rotation: f32 = 0.0, // radians about +Y
    environment_strength: f32 = 1.0,
    file_images: FileImages = FileImages.None,
    palettes: rig::Palette[>..] = [],
    inverse_binds: float4x4[>..] = [],
    attachments: rig::Attachment[>..] = [],
    bind_vertices: rig::BindVertex[>..] = [],
    bind_faces: int3[>..] = [],
}

// A sampler changes addressing, never the underlying storage. Offset
// zero can independently name an authored, imported or override image.
struct ImageSpan { storage: i32, first: i64, width: i64, height: i64 }
fn hash(k: ImageSpan) -> u64 {
    hash_combine(hash_combine(::hash(k.storage),::hash(k.first)),
                 hash_combine(::hash(k.width),::hash(k.height)))
}
fn image_span(s: const Scene&, index: i64, first: i64, width: i64, height: i64) -> ImageSpan {
    var storage: i32 = 0;
    match s.file_images {
        None => {},
        Shared b => {
            if index >= b.first && index < b.end { storage = if index < b.split { 1 } else { 2 }; }
        },
    }
    ImageSpan { storage,first,width,height }
}

fn image_pixels(s: const Scene&, index: i64) -> const float3[:] {
    match s.file_images {
        None => {},
        Shared b => {
            if index >= b.first && index < b.end {
                if index < b.split { return b.model[..]; }
                return b.maps[..];
            }
        },
    }
    s.texels[..]
}

fn v(x: f32, y: f32, z: f32) -> float3 { float3 { x, y, z } }
fn at(p: float3) -> Transform { Transform { translation: p } }

fn valid_color(c: float4) -> bool {
    c.x >= 0 && c.x <= 1 && c.y >= 0 && c.y <= 1 && c.z >= 0 && c.z <= 1 && c.w >= 0 && c.w <= 1
}

fn valid_mesh_colors(mesh: const Mesh&) -> bool {
    if mesh.colors.len == 0 { return true; }
    if mesh.colors.len != mesh.positions.len { return false; }
    for rgba in mesh.colors { if !valid_color(rgba) { return false; } }
    true
}

fn paint_vertex(mesh: Mesh&, index: i64, rgba: float4) -> bool {
    let count = mesh.positions.len;
    if index < 0 || index >= count || !valid_color(rgba) ||
       (mesh.colors.len > 0 && mesh.colors.len != count) { return false; }
    if mesh.colors.len == 0 { mesh.colors.resize(count,float4_1); }
    mesh.colors[index] = rgba;
    true
}

fn add_mesh(s: Scene&, mesh: const Mesh&) -> i32 {
    append_mesh_streams(s,mesh)
}

// A Mesh and the one-mesh scratch Scene from rig::attach share this layout.
fn append_mesh_streams<Source>(s: Scene&, mesh: const Source&) -> i32 {
    let base = s.positions.len;
    let id = s.meshes.len as i32;
    s.meshes.push(MeshRange { base, mesh.positions.len, s.faces.len, mesh.faces.len, mesh.uvs1.len > 0, mesh.colors.len > 0 });
    s.positions.append(mesh.positions);
    s.normals.append(mesh.normals);
    // A UV-less mesh still needs a placeholder in the shared vertex
    // stream. Partial charts remain invalid and cannot be baked.
    if mesh.uvs.len == 0 { for i in mesh.positions.len { s.uvs.push(float2_0); } }
    else { s.uvs.append(mesh.uvs); }
    if mesh.colors.len > 0 {
        if s.colors.len == 0 { for i in base { s.colors.push(float4_1); } }
        s.colors.append(mesh.colors);
    } else if s.colors.len > 0 { for i in mesh.positions.len { s.colors.push(float4_1); } }
    if mesh.uvs1.len > 0 {
        if s.uvs1.len == 0 { for i in base { s.uvs1.push(float2_0); } }
        s.uvs1.append(mesh.uvs1);
    } else if s.uvs1.len > 0 { for i in mesh.positions.len { s.uvs1.push(float2_0); } }
    let b = base as i32;
    if b == 0 { s.faces.append(mesh.faces); }
    else {
        for f in mesh.faces {
            s.faces.push(int3 { f.x + b, f.y + b, f.z + b });
        }
    }
    return id;
}

// Store a material once and return its zero-based ID in this scene.
fn add_material(s: Scene&, material: Material) -> i32 {
    let id = s.materials.len as i32;
    s.materials.push(material);
    return id;
}

// Material names refer to immutable slices of look_text.
fn atlas::copy_material(s: Scene&, source: i32, material: Material) -> i32 {
    let id = add_material(s,material);
    if source >= 0 && source < s.material_names.len && s.material_names[source].size > 0 {
        let label = s.material_names[source];
        if id >= s.material_names.len { s.material_names.resize(id+1,LookName {}); }
        s.material_names[id] = label;
    }
    return id;
}

// Place a mesh with an existing material ID. Edits to that slot affect
// every instance that references it.
fn instance(s: Scene&, mesh: i32, transform: Transform, material: i32) {
    s.instances.push(Instance { mesh, material, transform });
}

// Passing a Material value creates a separate slot for this instance.
fn instance(s: Scene&, mesh: i32, transform: Transform, material: Material) {
    instance(s, mesh, transform, add_material(s, material));
}

fn clear_scene(s: Scene&) {
    s.positions.clear();
    s.normals.clear();
    s.uvs.clear();
    s.uvs1.clear();
    s.colors.clear();
    s.tangents.clear();
    s.tangent_streams.clear();
    s.faces.clear();
    s.meshes.clear();
    s.materials.clear();
    s.wear_layers.clear();
    s.decals.clear();
    s.screen_passes.clear();
    s.shader_programs.clear();
    s.shader_operations.clear();
    s.shader_parameters.clear();
    s.shader_bindings.clear();
    s.shader_values.clear();
    s.look_text.clear();
    s.map_labels.clear();
    s.texture_labels.clear();
    s.material_names.clear();
    s.variant_names.clear();
    s.variant_maps.clear();
    s.instances.clear();
    s.nodes.clear();
    s.node_text.clear();
    s.rig_text.clear();
    s.palettes.clear();
    s.inverse_binds.clear();
    s.attachments.clear();
    s.bind_vertices.clear();
    s.bind_faces.clear();
    s.cameras.clear();
    s.punctual.clear();
    s.require_punctual = false;
    s.lights.clear();
    s.suns.clear();
    s.textures.clear();
    s.texels.clear();
    s.file_images = FileImages.None;
    s.camera = Camera {};
    s.environment = v(0.05, 0.06, 0.08);
    s.exposure = 1.0;
    s.environment_texture = -1;
    s.environment_rotation = 0.0;
    s.environment_strength = 1.0;
}
