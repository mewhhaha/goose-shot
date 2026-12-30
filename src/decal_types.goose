namespace decal;
import .types;

// All factors and images are linear once in the Scene. A weight of zero
// preserves that channel exactly, including its material/vertex factors.
struct Paint {
    color: float3 = float3_1, color_mix: f32 = 0, color_map: i32 = -1,
    roughness: f32 = 0.5, roughness_mix: f32 = 0,
    metallic: f32 = 0, metallic_mix: f32 = 0,
    normal: float3 = float3 { 0,0,1 }, normal_mix: f32 = 0, normal_map: i32 = -1,
    emission: float3 = float3_0, emission_mix: f32 = 0,
}

// The projector faces out of the object. Its origin lies at the contact
// point. Size and the two half-depths are in receiver-local units.
struct Projector {
    receiver: i32 = -1, id: i32 = 0, order: i32 = 0,
    center: float3 = float3_0, outward: float3 = float3 { 0,0,1 }, up: float3 = float3 { 0,1,0 },
    size: float2 = float2_1, behind: f32 = 0.1, ahead: f32 = 0.1,
    cutoff_deg: f32 = 60, edge: f32 = 0, opacity: f32 = 1,
    mask: i32 = -1, channel: ScalarChannel = ScalarChannel.Red,
    paint: Paint = Paint {},
}

struct Hit {
    uv: float2 = float2_0, weight: f32 = 0, depth: f32 = 0, right: float3 = float3_0,
}
