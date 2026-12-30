# Wayfinder, a team shield for Godot

[Download the shield](wayfinder/wayfinder.glb) · [Goose film](../examples/game/wayfinder.goose) · [Mesh and texture generator](../studies/wayfinder.goose)

Switch the paint in a running game. The raised compass, chips, brass rivets and leather grip stay in place. These two frames come from the same Godot instance.

| Tide, the default | Ember |
| --- | --- |
| ![Turquoise shield in Godot](wayfinder/godot-Tide.png) | ![Vermilion shield in Godot](wayfinder/godot-Ember.png) |

## Rebuild the prop

```sh
./goose-shot examples/game/wayfinder.goose --at f0 --export build/wayfinder.glb
./goose-shot examples/game/wayfinder.goose --at f5 --variant Ember --still build/ember.png
./goose-shot examples/game/wayfinder.goose --at f10 --set turn=-2.7 --size 384x384 --spp 8 --still build/back.png
./goose-shot examples/game/wayfinder.goose --at f9 --set turn=-0.45 --set glow=0.68 --size 384x384 --spp 8 --still build/glow.png
```

| Grip and stitched backing | Tide with a view-dependent glow |
| --- | --- |
| ![Wrapped grip seen from behind in Goose Shot](wayfinder/back.png) | ![Blue edge light seen at an angle in Goose Shot](wayfinder/glow.png) |

Attach the `Wayfinder` root to a hand socket. Its origin lies at the center of the 54 mm grip, with +Y up, +Z toward the opponent and unit node scales. The shield spans 1.046 m. The 1,156,028-byte GLB contains 5,220 triangles in three parts.

* **Enamel** uses 513 vertices and 960 triangles in a shallow dome. The [compass relief](../studies/compass.goose) starts on a 131,072-triangle sculpt. [Normal projection](normal_bake.md) reaches 90 mm outward and 10 mm inward, with five pixels of padding on the 512 × 512 chart. All 192,180 covered texels hit the sculpt, with a peak distance of 72.07 mm. The exported dome gets the facets' highlights from its normal map. Only actual geometry affects the silhouette.
* **Rim** includes the brass edge, 24 front rivets, 12 back rivets and two pinned brackets.
* **Grip** uses a 256 × 256 leather texture for the backing, stitches and wrap.

The [wear layer](wear.md) exposes brass on the compass, along the edges and through scratches in the lacquer. Bake both paints with the same mask. Each has a separate sRGB base color texture. They share the normal map, tangent frame and packed roughness (green) and metallic (blue) map. Only Enamel has [material variant mappings](variants.md). The sculpt and procedural layers stay out of the GLB.

## Switch teams and edit the glow in Godot

Put the raw GLB, [variant adapter](../engine/godot/goose_variants.gd) and [optional glow shader](../examples/game/wayfinder.gdshader) at the root of your Godot project. Keep the GLB bytes accessible to `GLTFDocument` in a packaged game, for example by shipping it as an external file and passing its path to `load_glb`. This adapter targets trusted static Goose Shot GLBs.

```gdscript
extends Node3D
const Teams = preload("res://goose_variants.gd")
var shield := Teams.new()
var glow := ShaderMaterial.new()

func _ready() -> void:
    add_child(shield)
    var issue := shield.load_glb("res://wayfinder.glb")
    if not issue.is_empty():
        push_error(issue)
        return
    shield.select("Ember")
    var face := shield.model.get_node("Wayfinder/Enamel") as MeshInstance3D
    glow.shader = preload("res://wayfinder.gdshader")
    face.material_overlay = glow
    glow.set_shader_parameter("rim_tint", Vector3(1.95, 0.045, 0.32))
```

Use `shield.variants` for the menu. `shield.select("Tide")` applies a per-instance surface override and `shield.select("")` restores the imported default. Unknown names return false. A surface with no mapping for the chosen team reverts to its default. Invalid variant mappings fail before replacing the running model.

On other props with [vertex paint](vertex_colors.md), Godot 4.7.2 can leave the color switch disabled after import. For mapped surfaces the adapter checks for vertex colors and reuses a local material copy when needed. This keeps painted and plain surfaces independent even if they share the same team material.

| Cyan overlay | Pink overlay |
| --- | --- |
| ![Godot live cyan rim over teal enamel](wayfinder/godot-cyan.png) | ![Same Godot instance with a pink rim](wayfinder/godot-pink.png) |

Godot keeps the imported PBR textures in `StandardMaterial3D`. The hand-written additive overlay uses the same [view-angle falloff as Aegis](../studies/lustre.goose). Change `rim_tint` or `width` (0 to 1) at runtime. The brighter edge follows the grazing side of the dome as the camera moves. The optional pass survives team changes. In Goose Shot, use `--set glow` on default Tide for a preview. Leave it at zero for portable GLB export.

The [Godot check](../tests/engine/wayfinder.gd) captures two 384 × 384 orthographic frames with a fixed camera and lights. Switching to Ember shifted 38,175 pixels inside a 0.45 m radius toward red (red rose and blue fell by more than 0.1). All 12,736 samples within the brass band from 0.475 to 0.515 m stayed identical. Switching back restored the entire image byte for byte. The check also moves a perspective camera to both sides, measures the overlay's contribution and swaps its tint. These captures use Godot 4.7.2 Compatibility with Mesa 25.0.7 llvmpipe software rendering.

## Compare a moving light in Goose Shot and Blender

```sh
./goose-shot examples/game/wayfinder.goose --range 0:24 --export-camera --export-lights --export-animation build/wayfinder-rig.glb
```

Both renderers reload this GLB on Tide with the glow off. A point light crosses from x = −1.25 m to +1.25 m in one second at 24 fps. The directional fill and 31° camera stay fixed. Watch the top-left facet darken as the light moves right.

| Renderer | Frame 0 | Frame 12 | Frame 24 |
| --- | --- | --- | --- |
| Goose Shot | ![Goose Shot left light](wayfinder/goose-0.png) | ![Goose Shot center light](wayfinder/goose-12.png) | ![Goose Shot right light](wayfinder/goose-24.png) |
| Blender Cycles, adjusted tangent frame | ![Cycles left light](wayfinder/cycles-0.png) | ![Cycles center light](wayfinder/cycles-12.png) | ![Cycles right light](wayfinder/cycles-24.png) |

**Check the tangent sign before changing a map.** In [the unadjusted Blender import at frame 0](wayfinder/raw-0.png) the compass catches light on the wrong side. The GLB carries `TANGENT.w = -1` on all 513 face vertices. Godot preserves it. Blender 4.3.2 flips V on import and derives a bitangent sign of +1 across this chart. The [Blender comparison](../tests/engine/wayfinder_blender.py) measures both signs. Only when they differ does it insert `1 − G` between the image and the Normal Map node on the enamel. This is a local adjustment for one uniform chart. Check every chart on meshes with mixed signs. The original GLB stays intact.

| Frame | Mean RGB8 error before adjustment | After | Goose Shot brightness center x | Adjusted Cycles center x |
| --- | ---: | ---: | ---: | ---: |
| 0 | 31.38 | 5.70 | 187.50 px | 187.75 px |
| 12 | 26.11 | 4.71 | 196.91 px | 196.63 px |
| 24 | 22.06 | 6.30 | 208.68 px | 206.97 px |

The comparison uses a central disk of radius 109 pixels at 384 × 384. Error is the mean absolute difference per 8-bit RGB channel. The horizontal center weights each pixel by its RGB sum. Goose Shot uses the sRGB curve at four samples per pixel and Cycles uses Standard at twelve samples per pixel. Shading and sampling differ between renderers. The check allows an error below 12 and center differences below four pixels, and requires the center to advance by more than six pixels per step in both renders.

## Reproduce the checks

After `./goose-shot setup`, install the validator and run the [engine test](../tests/engine/wayfinder.py). It builds the film, validates both GLBs, tests the static variant adapter in headless Godot and checks failed reloads. Add the second run for rendered Godot and Blender comparisons. Set `GODOT` and `BLENDER` to override the executables. On a desktop you can omit `xvfb-run -a`.

```sh
npm install --prefix build/engine --ignore-scripts --no-save --no-audit --no-fund gltf-validator@2.0.0-dev.3.10
python3 tests/engine/wayfinder.py
LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a python3 tests/engine/wayfinder.py --render --blender
```

Outputs go to `build/engine/wayfinder/`. Both reference GLBs passed validation with zero errors and zero warnings. [The Goose test](../tests/wayfinder.goose) also checks the baked channels, bevel directions, wear, mesh budget and unchanged rim before and after a GLB round trip.
