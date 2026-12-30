namespace rig;
import vec;

struct Influence { joint: i32, weight: f32 }
struct Weights { links: Influence[..4] = [] }

// Scene attachments own their bind data. Logical nodes stay in the
// caller's order. Each non-overlapping joint range shares one palette.
struct Palette { first_joint: i64, first_inverse: i64, count: i64 }
struct Attachment { node: i64, mesh: i32, palette: i64, first_vertex: i64, first_face: i64 }
struct BindVertex { position: float3, normal: float3, weights: Weights }
