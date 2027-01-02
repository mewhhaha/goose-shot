# Test exported assets in their consumers

Use the [engine suite](../tests/engine/suite.py) to regenerate assets and
load them outside Goose Shot. For example, the Cascade check pushes the
first domino in Godot, resets the row and switches to clip playback.
The Wayfinder check changes the shield's team material in Godot and
compares its response to a moving light in Blender.

To check an existing delivery, run
`./goose-shot assets --verify DIR --godot` on a
[portable bundle](assets.md#package-and-verify-a-handoff). This checks
the supplied files in a temporary project and leaves them unchanged.

## Set up the tools

Run `./goose-shot setup` from the repository root. The full suite uses
Python 3.12, Node.js 18.3 or newer, Godot 4.7.2 stable and Blender 4.3.2.
Blender 5.3.1 also passes every headless check.
Put `godot` and `blender` on PATH or set `GODOT` and `BLENDER` to their
absolute paths. Install the two independent glTF readers locally.

```sh
npm install --prefix build/engine --ignore-scripts --no-save --no-audit --no-fund gltf-validator@2.0.0-dev.3.10
npm install --prefix build/variants-reader --ignore-scripts --no-save --no-audit --no-fund --no-package-lock @gltf-transform/core@4.2.1 @gltf-transform/extensions@4.2.1
```

## From a first check to the whole suite

Start with two Godot tests. These only need the first npm command and
Godot. The GLB validator checks file structure. The game engine checks
the motion after import.

```sh
python3 tests/engine/suite.py --only cascade postmark
```

Run the following command for all headless checks, including Blender
and the separate glTF Transform reader.

```sh
python3 tests/engine/suite.py
```

Add `--render` to repeat applicable checks with a display and exercise
Godot's Compatibility renderer. For example, check a wind shader and
the transition between actual geometry and a relit tree impostor.

```sh
python3 tests/engine/suite.py --render --only wind impostors
```

On Linux without a display, Xvfb and Mesa can run the graphical checks
in software. Frame times under software rendering do not measure a
physical GPU.

```sh
LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a python3 tests/engine/suite.py --render
```

## Choose checks by workflow

| Checks for `--only` | What they exercise |
| --- | --- |
| `carve` | [Carved cat](carve.md#add-surface-detail) face error against the source mesh with and without relief, normal pixels and tangent orientation in Godot and Blender |
| `check cascade downloads` | Transform and scale comparisons, [live dominoes](cascade.md), editor import and standalone projects |
| `rig actions events viseme postmark` | Skinning, action selection, event loops, mouth shapes, [closed garments, bone and socket alignment and planted feet](postmark.md#measure-foot-slide) |
| `trace` | [Side-view rig](trace.md), clay and projected colour exports, 23 joints, 36 keys and quarter steps in Blender and Godot. Requires FFmpeg and ffprobe. |
| `footfall` | [Three quadrupeds](gallery/footfall-godot.zip), walk-to-trot and gallop clips, a custom impact and reversed lead, socket and bone alignment, quarter-speed contacts, tracking cameras and visible ear and mane colours in rendered frames |
| `joints gesture pinna` | [Ragdolls](joints.md), [arm layers](gesture.md) and [flexed sleeves](pinna.md) |
| `material_keys cutouts variants` | Animated material properties, alpha masking and glTF Transform variant selection |
| `shaders wayfinder decals` | Spatial shader outputs, [team paint](wayfinder.md) and editable or baked [decals](decal_delivery.md) |
| `chunks daylight impostors wind valley` | Tile streaming, sun positions, relit billboards, moving plants and [terrain traversal](valley.md) |
| `sprites vat volume` | Atlas pivots and timing, vertex textures and smoke compositing |
| `cutscene fibers layers breakwater` | Blender camera and light exchange, material extensions, Cryptomatte and [impact effects](breakwater.md) |

Use `--list` for the case names. Repeated `--only` options combine
their selections, running each case once in the order first requested.
Each case prints its own results and
elapsed time. The runner continues after a failed case, reports a retry
command and exits with a nonzero status. Cases run sequentially because
some consumers share the same files under `build/`. Run this suite and
`./goose-shot test --full` separately in a given checkout.

`wayfinder`, `cutscene`, `fibers`, `layers`, `trace` and `breakwater` use Blender.
Only `variants` needs the second npm command. The `downloads` case
imports the published projects in the headless editor, including when
testing gameplay with `--render`. To inspect editor startup on a display
too, use `python3 tests/engine/downloads.py --render --graphical-editor`.
The [WebGPU and OpenGL checks](gpu_preview.md#verify-the-renderer) have separate platform requirements.

## Inspect the Footfall coat in Blender

A foreleg can fold through the chest even when its paw stays planted.
Run the optional [coat check](../tests/engine/footfall_coat.py) on one or
more animated GLBs, separately from the
[stride measurements](run_measurements.md#check-playback-in-blender).

```sh
./goose-shot rig/footfall --set animal=0 --set gait=3 --set stage=0 \
  --export-animation build/dog-run.glb
blender -b --factory-startup -t 1 --python-exit-code 1 \
  --python tests/engine/footfall_coat.py -- --self-test --substeps 2 build/dog-run.glb
```

`--self-test` can run alone. It checks a closed cube and catches a
missing face, two shells touching at a single vertex, disconnected
shells and a corner pushed through the opposite face.

The checker requires one closed, connected, consistently wound manifold
for the `Coat` bind. It imports with **Merge Vertices** so a texture seam
does not count as a split in the skin. It evaluates Blender’s triangles at every
armature key across the clip. `--substeps 2` adds each midpoint, giving
481 poses for a 241-key export. Omit it for keys alone. Each passing file
prints a `Footfall coat` JSON summary. A failure exits nonzero. The first
intersection identifies the file, frame on the 60 Hz timeline, time in
seconds and two zero-based Blender polygon indices.

Only triangles with no shared vertex count as a pair. Blender’s BVH
can miss exactly coplanar overlaps. The check excludes separate
meshes such as ears and cannot rule out crossings between samples.
Both Footfall checks also run in Blender 5.3.1.
