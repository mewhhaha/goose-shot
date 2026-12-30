# Animate a warning lamp

The [signal film](../examples/game/signal.goose) pulses the amber lens
as the switch slides. The teal lens stays on.

| Frame 0 | Frame 6 | Frame 12 |
| --- | --- | --- |
| ![Dark amber lens](signal-0.png) | ![Half signal](signal-6.png) | ![Full signal](signal-12.png) |

```sh
./goose-shot examples/game/signal.goose --at f6,f12,f18 \
  --animate-material 0.emission --animate-material 0.base-color \
  --export-animation build/signal.glb
./goose-shot examples/game/signal.goose --input build/signal.glb \
  --clip 0 --at f3 --pick 110,90 --json
```

A target pairs a zero-based material ID with one property. Check the ID
with `--pick X,Y --json`. A key affects **every placement using that
material**. For independent lamps, call `add_material` twice and assign
one ID to each lens. The CLI accepts up to 64 distinct targets.

The clip starts at the first chosen frame. At 24 fps the three samples
above fall at 0, 0.25 and 0.5 seconds. The switch and both factor
channels use that same clock. Sampling at 0.125 seconds gives linear
emission (3, 0.63, 0.06). All other properties, texture bytes and mesh
bindings stay fixed. Omitting either flag for this example stops export
without overwriting an existing file.

## Use the Goose API

Pass a `MaterialKeys` value after the clip name in
[`save_animation`](interchange.md#export-a-transform-animation).
For each time, store one `float4` per target in declaration order. Use
`append_material_pose` to capture a row from a scene. The first row
must match the initial material. Node poses are required even when
only the material changes.

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var lens = Mesh {};
    sphere(lens,0.2,2);
    instance(scene,add_mesh(scene,lens),Transform {},Material { emission:v(0.2,0.042,0.004) });
    let targets = [MaterialTarget { 0,MaterialProperty.Emission }];
    var values: float4[>..] = [];
    assert(append_material_pose(values,scene,targets) == "");
    values.push(float4 { 4,0.84,0.08,0 });
    var poses: Transform[>..] = [];
    for i in 2 { append_pose(poses,scene); }
    let times: f32[2] = [0,0.5];
    let keys = MaterialKeys { targets[..],values[..] };
    assert(save_animation(scene,"build/light.glb",times,poses,"Pulse",keys) == "");
}
```

| Property | Goose values | glTF pointer under `/materials/N` |
| --- | --- | --- |
| `BaseColor` | Linear RGBA in [0,1] | `/pbrMetallicRoughness/baseColorFactor` |
| `Emission` | Nonnegative linear RGB with W = 0 | `/emissiveFactor` |

For an unlit material, key `BaseColor` to animate the unlit color.
For HDR emission the exporter divides every key and the initial value
by the same peak strength (at least 1), stored as
`KHR_materials_emissive_strength`. This preserves linear interpolation.
The alpha mode is fixed throughout the track.

A lamp may start completely dark. For a black first key followed by
HDR emission, Khronos Validator 2.0.0-dev.3.10 reports
`KHR_MATERIALS_EMISSIVE_STRENGTH_ZERO_FACTOR` for the static fallback.
The strength is needed at later keys. The first key remains exactly black.

## Check playback in another engine

The exporter lists [KHR_animation_pointer](https://github.com/KhronosGroup/glTF/tree/main/extensions/2.0/Khronos/KHR_animation_pointer)
in `extensionsUsed`. A consumer can skip the pointer channels and
animate the switch using the core translation channel. In that case
both lamps keep the first frame's factors. Some readers reject an
unknown target type. Inspect the imported clip for two material tracks,
or compare the amber lamp at 0 and 0.25 seconds. A moving switch alone
only confirms transform support. `load_scene` reads static values and
`load_scene_at` samples both kinds of track.

Godot 4.7.2's runtime `GLTFDocument` importer writes linear animation
colors directly to sRGB material properties. Copy
[goose_material_keys.gd](../engine/godot/goose_material_keys.gd) into
the project and attach it before playing this single, unblended clip.

```gdscript
preload("res://goose_material_keys.gd").attach(player)
player.play(player.get_animation_list()[0])
player.seek(0.125, true)
```

The helper samples the linear tracks after mixing and converts the
result once, including at the final key. Only attach it to players
whose imported albedo and emission tracks use this convention. Skip
it for engines with native sRGB conversion. Run
`python3 tests/engine/material_keys.py` with the [Godot and validator
setup](../tests/engine/) to check both playback and the core fallback.
