// An intact face is a fixed connection with a finite impulse budget.
// Keep its source separate from changing loads so edited strengths replay.
namespace rigid;
import .rigid_links;

struct Bond {
    a: i64, b: i64,                 // body indices
    local_a: Anchor, local_b: Anchor,
    area: f32,                     // square scene units
    strength: f32,                 // impulse per square scene unit
    first: i64 = 0,                // body index of piece zero
}

struct Break {
    time: f32,                     // end of the failing solver substep
    bond: i64,
    a: i64, b: i64,                // original piece indices within the prop
    position: float3,              // shared face centroid in world space
    impulse: float3,               // reaction demanded on A in the intact trial
    couple: float3,                // demanded angular impulse about the centroid
    load: f32,
    limit: f32,
}

struct Load {
    row: i64 = -1,
    peak: f32 = 0,
    release: i64 = -1,
}

struct Unconstrained { velocity: float3, angular: float3 }

fn weld(b: const Bond&) -> Joint {
    Joint { Kind.Fixed,b.a,b.b,b.local_a,b.local_b }
}
