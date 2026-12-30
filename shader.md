# Author a surface shader in Goose

![Two domed shields with teal and vermilion lacquer and gold inlay](aegis.png)

The [Aegis film](../examples/game/aegis.goose) builds the engraving once.
Two shields use the same code, geometry and texture. The `tint`, `rim`
and `width` parameters belong to each placement. Rotate the camera to
see the luminous rim move across the surface.

| Emission at frame 0 | Emission at frame 24 |
| --- | --- |
| ![Rims on the right](aegis-edge-0.png) | ![Rims on the left](aegis-edge-24.png) |

```sh
./goose-shot examples/game/aegis.goose --at f12 --spp 64 --still build/aegis.png
./goose-shot examples/game/aegis.goose --at f0,f24 --pass emission --spp 4 --stills build/aegis-rims
./goose-shot examples/game/aegis.goose --at f12 --set baked=1 --export build/aegis.glb
```

## Build a reusable group

A group is a Goose function that takes a graph and returns an operation
index. This one takes a color input and produces a rim. Add operations
with `shader::op`, wire the desired outputs, then call `shader::compile`
once. `shader::bind` copies the current lit material for one instance
and uses the declared defaults for any omitted parameters.

```goose
import shot from "../src";

fn rim(g: shader::Graph&, ink: i32) -> i32 {
    let n = shader::op(g,shader::Op.Normal);
    let eye = shader::op(g,shader::Op.View);
    let cosine = shader::op(g,shader::Op.Dot,n,eye);
    let edge = shader::op(g,shader::Op.Invert,cosine);
    let power = shader::input(g,shader::Parameter { "power",shader::Kind.Scalar,rgb(3) });
    let intensity = shader::op(g,shader::Op.Power,edge,power);
    shader::op(g,shader::Op.Multiply,ink,intensity)
}

fn main() {
    var s = Scene {};
    var ball = Mesh {};
    sphere(ball,0.3,2);
    let mesh = add_mesh(s,ball);
    let base = add_material(s,Material { roughness:0.27 });
    instance(s,mesh,at(v(-0.4,0,0)),base);
    instance(s,mesh,at(v(0.4,0,0)),base);
    var g = shader::Graph {};
    let ink = shader::input(g,shader::Parameter { "ink",shader::Kind.Color,v(1,0.18,0.06) });
    g.outputs.emission = rim(g,ink);
    let program,err = shader::compile(s,g);
    assert(err == "");
    assert(shader::bind(s,0,program) == "");
    let teal = shader::Parameter { "ink",shader::Kind.Color,v(0.08,0.97,0.9) };
    assert(shader::bind(s,1,program,[teal]) == "");
    assert(shader::set(s,1,shader::Parameter { "power",shader::Kind.Scalar,rgb(6) }) == "");
    assert(validate(s) == "");
}
```

Use a unique identifier of up to 32 ASCII letters, digits or underscores
for each parameter. Start with a letter or underscore. A scalar uses X,
a vector uses XYZ, and a color uses linear RGB. For a clock in seconds,
pass the time as the fifth argument to `bind` or call `shader::time`
before a new frame. Graphs can contain up to 96 operations. Compilation
sorts forward references, rejects cycles, missing inputs and incompatible
types, and reports the original operation index. The compiled scene owns
the program and values. The authoring graph can then go out of scope.

## Operations

| Source or operation | Inputs and result |
| --- | --- |
| `scalar`, `vector`, `color`, `input` | Typed literal or named input with a default |
| `UV`, `UV1` | Vector (U, V, 0) in the selected mesh layout, before material UV transforms |
| `Position`, `Normal`, `View` | World position, interpolated world normal before facing the camera or applying normal maps, or unit direction toward the ray origin |
| `Time` | Per-binding seconds, default 0 |
| `image(g,id,coords)` | RGB from the scene texture. Uses XY as UV, or the world hit point for a spatial pattern |
| `Add`, `Multiply` | Componentwise on like types. Multiply also accepts scalar × vector or color in either order |
| `Dot`, `Unit` | Two vectors to scalar, or one vector to a unit vector. Zero stays zero |
| `Invert`, `Saturate` | One minus the argument, or clamp every component to [0,1] |
| `Mix`, `ramp(g,t,low,high)` | Mix like-typed endpoints by a scalar. The ramp clamps the weight |
| `Power`, `Sin` | Scalar power with exponent limited to [0.0001,128] and nonpositive base yielding zero, or sine of radians |
| `X`, `Y`, `Z` | Extract one component as a scalar |

Arithmetic overflow produces a zero register. Outputs replace the
corresponding material samples. Color, roughness and metallic clamp to
[0,1]. Emission is nonnegative HDR. Unconnected channels, including
normal maps, keep their original values. Vertex tint multiplies the
result once. For manual evaluation use `sample_material(scene,material,
point,toward_eye)` with a unit direction. Overloads without a direction
supply zero.

## Bake static channels

The ordinary [channel baker](channel_bake.md) cannot infer a camera angle.
`shader::bake` checks the dependencies of each requested output.
For Aegis, requesting emission reports the operation that depends on
view direction. The film passes `baker::Channels { emission:false }` to
bake base color, roughness and metallic at the current time. Unselected
channels revert to the underlying material. The baked color and emission
maps must fit [0,1]. `shader::fallback` drops the live shader and keeps
the original factors and maps. Either choice affects one placement.
Use an ordinary lit material as the starting point. Bake a live
[wear layer](wear.md) before adding a shader.

`tests/shader_export.py` compares the two shields at 192 × 108. Maximum
absolute error after an 8-bit GLB round trip was 0.00344 in linear color,
0.00182 in roughness and 0.00180 in metallic. Coverage is applied before
filtering the engraved texture so the fine gold edges survive the bake.

## Cost of a simple graph

```sh
scripts/build bench/shader.goose build/bench-shader
build/bench-shader --allow-files . --allow-fork --
```

A textured panel fills 512 × 288 pixels with one point light, one sample,
one bounce and one worker. After warming up each path the benchmark
alternates order across nine pairs. On an AMD EPYC 9V74 cloud CPU,
ordinary image × tint took 78.85 ms median and the equivalent graph
took 86.94 ms. All 147,456 linear RGB pixels matched exactly in each
pair. The compiler recognizes this pattern and emits a direct lookup.
Other graphs run a bounded sequence of register operations at each hit.
Ordinary materials use the existing material path.

See [Godot shader export](shader_godot.md) to keep view-dependent outputs and editable uniforms in a game.
