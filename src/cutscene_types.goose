// Portable glTF descriptors. Names live in Scene.rig_text.
namespace cutscene;
import vec;

struct Label { start: i64 = 0, size: i64 = 0 }

struct Lens {
    yfov: f32 = 0.62831853, // vertical radians
    aspect: f32 = 0,        // zero follows the viewport
    near: f32 = 0.01,
    far: f32 = 0,           // zero gives unbounded perspective depth
    xmag: f32 = 0,          // positive half-extents for orthographic
    ymag: f32 = 0,
    label: Label = Label {},
}

enum Kind { Point, Spot, Directional }

struct Lamp {
    kind: Kind,
    color: float3 = float3_1,
    intensity: f32 = 1,     // candela or directional lux
    range: f32 = 0,
    inner: f32 = 0,         // cone half-angles in radians
    outer: f32 = 0.78539816,
    label: Label = Label {},
}

// Active renderer data. A zero direction denotes an omnidirectional lamp.
struct Beam {
    direction: float3 = float3_0,
    range: f32 = 0,
    inner: f32 = 0,
    outer: f32 = 0,
}
