// An editable skin owns its decoded data. Each actor has its own joints,
// expression weights and, for an affine rig, local scales.
namespace character;
import .joint_path;
import .interchange;

struct Diagnostic {
    message: const u8[:] = "",
    mesh: i64 = -1,
    joint: i64 = -1, // source glTF node
    vertex: i64 = -1,
    clip: i64 = -1,
}
struct Text { start: i64, size: i64 }
struct Node {
    source: i64,
    name: Text,
    local: Transform,
    world_scale: f32,
    palette: i32 = -1, // helpers have no inverse bind in the file
}
struct Span { first: i64, count: i64 }
struct Part {
    node: i64,
    mesh: i64,
    primitive: i64,
    material: Material,
    range: MeshRange,
    normals: bool,
    shapes: Span,
    defaults: i64,
    tangent: i64 = -1, // first authored tangent, independent of the mesh's vertex range
}
struct Change { vertex: i64, position: float3, normal: float3, uv: float2, uv1: float2 = float2_0 }
struct TangentChange { vertex: i64, delta: float3 }
enum Property { Translation, Rotation, Weights, Scale }
struct Track {
    node: i64,
    joint: i32,
    property: Property,
    mode: Interpolation,
    first: i64,
    count: i64,
    lane: i64 = 0,
    width: i64 = 1,
}
struct Sample {
    time: f32,
    value: float4,
    incoming: float4 = float4_0,
    outgoing: float4 = float4_0,
}
struct Clip { name: Text, tracks: Span, duration: f32 }
root struct Model {
    skin: i64 = -1,
    affine: bool = false, // keep local TRS, including scale, in file units
    text: u8[>..] = [],
    nodes: Node[>..] = [],
    joints: rig::Joint[>..] = [],
    palette: i32[>..] = [],
    inverse_binds: float4x4[>..] = [],
    parts: Part[>..] = [],
    positions: float3[>..] = [],
    normals: float3[>..] = [],
    tangents: float4[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    faces: int3[>..] = [],
    bindings: Span[>..] = [],
    influences: rig::Influence[>..] = [],
    defaults: f32[>..] = [],
    targets: Text[>..] = [],
    shapes: Span[>..] = [],
    changes: Change[>..] = [],
    tangent_shapes: Span[>..] = [], // one span per shape, including empty targets
    tangent_changes: TangentChange[>..] = [],
    clips: Clip[>..] = [],
    tracks: Track[>..] = [],
    samples: Sample[>..] = [],
}

fn label(model: const Model&, name: Text) -> const u8[:] {
    model.text[name.start..name.start+name.size]
}

fn names(model: const Model&) -> const u8[:][>..] {
    var labels: const u8[:][>..] = [];
    for &node in model.nodes { labels.push(label(model,node.name)); }
    labels
}

// Names for the morph weight slice that belongs to a particular part.
fn target_names(model: const Model&, part: i64 = 0) -> const u8[:][>..] {
    var labels: const u8[:][>..] = [];
    if part < 0 || part >= model.parts.len { return labels; }
    let item .= model.parts[part];
    for i in item.shapes.count { labels.push(label(model,model.targets[item.defaults+i])); }
    labels
}

fn find(model: const Model&, path: const u8[:]) -> i32 {
    let labels = names(model);
    joint_path::find(model,labels[..],path)
}

fn valid_scales(model: const Model&, scales: const float3[:]) -> bool {
    if model.affine { return scales.len == model.nodes.len; }
    scales.len == 0
}

// Allocate this once per actor, like the morph weights. A rigid actor
// already has its scale baked into the joint offsets and needs no array.
fn rest_scales(model: const Model&) -> float3[>..] {
    var values: float3[>..] = [];
    if model.affine {
        for &node in model.nodes { values.push(node.local.scale); }
    }
    values
}

fn instantiate(actor: rig::Skeleton&, model: const Model&) {
    actor.joints.clear();
    actor.joints.append(model.joints);
}
