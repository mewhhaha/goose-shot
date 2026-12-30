# Ship an editable Godot shader

A [surface program](shader.md) can travel with a GLB. The ordinary GLB
retains geometry, transforms, UVs and the original material factors.
The sidecar files supply typed uniforms, texture inputs and editable
Godot 4 spatial shader source. The adapter loads these files at runtime.
Keep them together in the game and use trusted shader sources.

| Default rim | Edited rim |
| --- | --- |
| ![Two domed shields rendered in Godot](guard-before.png) | ![Pink rim on the teal shield](guard-after.png) |

| Strength 0 | Strength 0.47 |
| --- | --- |
| ![Potted fern at rest](fern-still.png) | ![Potted fern bending to the right](fern-gust.png) |

The two rows are Godot 4.7.2 Compatibility captures. Only uniforms change
within each pair.

## Export and load

```sh
./goose-shot examples/game/aegis.goose --at f12 --export-godot build/guard.glb
scripts/build examples/game/breeze.goose build/breeze
build/breeze --allow-files . -- --bundle build/fern
```

The [Aegis film](../examples/game/aegis.goose) uses ordinary fragment
export. The [fern](../examples/game/breeze.goose) passes a vertex program
and an explicit culling margin to `godot::save`. For both, the file
stem determines all sibling names. Copy the results into the project
along with [goose_shader.gd](../engine/godot/goose_shader.gd). The
runtime uses `GLTFDocument` and `FileAccess`. Package the original GLB,
JSON, PNG and shader text as accessible files when exporting the game.

```gdscript
extends Node3D
const Bundle = preload("res://goose_shader.gd")
var plant = Bundle.new()
var clock := 0.0

func _ready():
    add_child(plant)
    var err = plant.load_bundle("res://fern")
    if not err.is_empty():
        push_error(err)
        return
    plant.set_input(0, "vertex_p_strength", 0.68)

func _process(delta):
    clock += delta
    plant.seek(clock)
```

Use the **glTF node index** from the manifest. For the other example,
call `load_bundle("res://guard")` and
`set_input(0, "surface_p_rim", Vector3(2.6, 0.01, 0.2))` on a separate
adapter. Supply numbers for scalar inputs and `Vector3` values for
vectors and linear RGB. `set_input` returns false for a missing node,
unknown parameter, incorrect value type or value outside the finite
32-bit shader range. Invalid binding indices and malformed uniform data
leave the previously loaded scene intact.

## Files and conventions

| Suffix | Contents |
| --- | --- |
| `.glb` | Portable static appearance, also usable without the adapter |
| `.shaders.json` | Version 1 manifest with node, glTF mesh, primitive material, Goose instance, culling margin, typed defaults, bound values, sources and texture files |
| `.node-N.gdshader` | Spatial shader for node N. Parameter names start with `surface_p_` or `vertex_p_`. The two clocks receive seconds from `seek` |
| `.tex-N.png` | Shared linear 8-bit image, bilinear filtering, repeating UVs and top-left origin |

Coordinates are right-handed with +Y up, in meters. Fragment inputs use
world space and a view direction toward the eye. `Normal` uses the
authored orientation on both sides of a surface. The vertex stage
transforms and normalizes it before interpolation. Local vertex positions
are sampled in the undeformed object. For the deformation, compile a
separate graph with **only** `outputs.offset` connected to a vector.
Use `shader::vertex` to bind it and pass one
`godot::Vertex { instance_id,binding,margin }` per moving object to
`godot::save(scene,prefix,stages)`. Choose a margin that bounds all
planned runtime displacements. Use `shader::deform` to sample positions
and normals in Goose. Keep the GLB in its rest pose.

The fern multiplies wind by the square of clamped height. Every vertex
at or below the root stays fixed. To update the normal, the shader
evaluates the deformed surface 1 mm to either side of the vertex along
two perpendicular tangent directions. Their oriented cross product
gives the new normal. This approach assumes smooth, nonsingular
deformations with detail larger than the sampling step.

## Supported subset

The translator supports the [typed arithmetic and input operations](shader.md#operations)
for opaque, lit materials. Connect image textures explicitly. For
unconnected outputs it uses the original material factors. Vertex
offsets can use Position, Time, literals, typed uniforms and arithmetic.
The compiler identifies an invalid vertex input by operation number.
Procedural Image nodes need a [bake](shader.md#bake-static-channels).
To keep the dynamic rim, bake a procedural input first and feed the
resulting image to a new live graph. To ship a static asset instead,
select `shader::bake` or `shader::fallback` and use normal glTF export.

The adapter omits vertex colors, cutouts, material map slots, refraction
and sheared transforms on live shader nodes. Use representable finite
values and normalized input maps. Arithmetic in the engine uses the
graphics driver's floating-point precision. Each output file is
replaced atomically after validation, with the manifest published
last. A filesystem write failure can leave a partly updated bundle.

## Reproduce the comparison

With the [engine test tools](../tests/engine/) installed, run
`python3 tests/engine/shaders.py` for loading and bindings. The
`--render` flag exercises the compiled programs on a display. On a
headless Linux host with Mesa use the following command.

```sh
LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a python3 tests/engine/shaders.py --render
```

The test compares rendered base color, emission and encoded world
normals with Goose ray picks at three camera angles. A separate check
looks at both sides of a card with nonuniform scale. The test also reads
the generated vertex program's positions and normals by mapping
vertices to a test grid. Three base-127 digits in the upper midtones
avoid near-black framebuffer rounding. Original shader renders confirm
that wind strength and rim tint change pixels without writing either
GLB. Full lighting differs between renderers.

| Test on Mesa llvmpipe 25.0.7 | Peak vector error | Limit |
| --- | ---: | ---: |
| 34 base colors | 0.005684 | 0.030 |
| 34 emission colors | 0.003409 | 0.025 |
| 34 encoded world normals | 0.007448 | 0.015 |
| 80 vertex positions | 0.000001 m | 0.00015 m |
| 80 local normals | 0.000082 | 0.001 |
