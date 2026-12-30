namespace screen;
import vec;

// The film defines a registry. Each scene selects an ordered list of
// stages, overriding named inputs for that shutter sample.
enum Kind { Scalar, Color, Toggle }
struct Input { name: u8[..32], kind: Kind, value: float3 }
struct Effect {
    name: u8[..32], inputs: Input[..8] = [], radius: i64 = 0,
    depth: bool = false, normals: bool = false,
}
struct Stage { name: u8[..32], inputs: Input[..8] = [], enabled: bool = true }
