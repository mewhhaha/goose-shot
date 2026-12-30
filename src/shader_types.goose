// Nodes and wire indices are local to one graph. The compiled scene owns
// flat arrays so that sharing a program never aliases its author's memory.
namespace shader;
import std;
import vec;

let MAX_NODES = 96;
enum Kind { Scalar, Vector, Color }
enum Op {
    Constant, Uniform, UV, UV1, Position, Normal, View, Time, Image,
    Add, Multiply, Dot, Unit, Invert, Saturate, Mix, Power, Sin, X, Y, Z,
}
struct Parameter { name: u8[..32], kind: Kind, value: float3 }
struct Node {
    op: Op, a: i32 = -1, b: i32 = -1, c: i32 = -1,
    kind: Kind = Kind.Scalar, value: float3 = float3_0, index: i32 = -1, flags: u8 = 0, source: i32 = -1,
}
struct Outputs {
    color: i32 = -1, roughness: i32 = -1, metallic: i32 = -1, emission: i32 = -1,
    offset: i32 = -1, // local-space displacement, in a separate vertex program
}
root struct Graph {
    nodes: Node[>..] = [], inputs: Parameter[>..] = [], outputs: Outputs = Outputs {},
}
struct ImagePlan { image: i32 = -1, tint: i32 = -1, scale: float3 = float3_1 }
struct Program {
    start: i64, size: i64, inputs: i64, count: i64, outputs: Outputs, flags: u8, simple: ImagePlan,
}
struct Binding { program: i32, start: i64, seconds: f32 }
