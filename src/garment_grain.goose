namespace garment;
import .rig;

// Sheet stiffness in N/m, flexural stiffness in N m, density in kg/m²,
// and velocity damping in inverse seconds. Artist starting points.
struct Weave {
    warp: f32, weft: f32, shear: f32, bend: f32,
    density: f32, damping: f32,
}
fn woven() -> Weave { Weave { 500,160,22,0.000014,0.115,3.8 } }
fn denim() -> Weave { Weave { 1250,780,250,0.00036,0.41,6.8 } }
fn knit() -> Weave { Weave { 110,65,18,0.000008,0.22,4.1 } }

enum GrainSpace { Panel, Model }
struct Grain {
    space: GrainSpace = GrainSpace.Panel,
    direction: float3 = float3 { 0,1,0 },
}
struct Strain { warp: f32 = 0, weft: f32 = 0, shear: f32 = 0 }
struct Thread {
    ids: int3,
    warp: float2, weft: float2,
    alpha: float3,
    lambda: float3 = float3_0,
}
struct Hinge {
    a: i32, b: i32, c: i32, d: i32,
    angle: f32,
    alpha: f32,
    lambda: f32 = 0,
}
