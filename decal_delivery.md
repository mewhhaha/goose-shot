# Delivering painted props

A game can ship [Northbound](../examples/game/crest.goose) with its
[projectors](decals.md) fully baked, all editable or split between the
two. These are albedo frames of the same turned shield. The center
column reloads the actual baked GLB. The last column was rendered by Godot.

| Goose preview | Baked GLB in Goose | Editable in Godot |
| --- | --- | --- |
| ![Projected enamel](crest-goose.png) | ![Baked enamel](crest-roundtrip.png) | ![Godot projector](crest-live.png) |

```sh
scripts/build examples/game/crest.goose build/crest
build/crest --allow-files . -- --at f0 --set baked=2 --export build/guard.glb
build/crest --allow-files . -- --at f0 --set baked=1 --export-decals build/mixed.glb
build/crest --allow-files . -- --at f0 --export-decals build/edit.glb
```

Open `guard.glb` in a glTF viewer to see both marks. The second command
bakes the emblem and leaves the fingerprint in `mixed.decals.json`.
The last command leaves both marks in `edit.decals.json`. Its companion
GLB is still usable in applications that only need the underlying prop.
Keep a model and its matching sidecar together.

## Choose a permanent layer

```goose
import shot from "../src";
import crest from "../studies";

fn main() {
    var s = Scene {};
    crest::shield(s,Transform {});
    let issue = decal::bake(s,0,[11],1024,512,4,0);
    assert(issue == "" && s.decals.len == 1 && s.decals[0].id == 23);
    assert(decal::save(s,"build/mixed-guard") == "");
}
```

The arguments to `decal::bake` are the scene, receiving instance,
selected IDs, width, height, padding and UV set. Empty IDs select
every projector on that receiver. Baked details sit under live
projectors. Select lower layers first if they touch the same material
channel. Independent channels can be baked in either order.

The chart must lie within [0,1] and have positive area on each triangle.
A geometric check rejects overlapping UVs even between texel centers.
Mirrored and disconnected UV islands are fine. Allow room between
islands for the chosen padding. [Pack a second chart](unwrap.md)
if the primary UVs tile. The bake reads the material in its original
UV set, composites linear channels and rotates world-space normals
into the destination tangent frame. It keeps vertex tint, opacity,
occlusion and unrelated instances intact. Green roughness and blue
metalness share a texture. Baking either retains the other channel.

The receiver gets a new material only after all channels pass.
Selected projectors are removed at that point. On failure the scene
retains its previous images, layers and assignments. Unbaked texture
slots require an identity material UV transform. Bake live graphs,
wear or triplanar projections first. Base color and emissive PNGs
use sRGB. ORM and normal PNGs use linear bytes. HDR emissive strength
is stored on the material. Baking captures a pose, so moving a skinned
vertex carries its baked texels along with it.

## Edit a projector in Godot

Copy [goose_decals.gd](../engine/godot/goose_decals.gd) and
[goose_decals.gdshader](../engine/godot/goose_decals.gdshader) into
the same Godot 4 folder. The adapter loads runtime files by prefix.
For example, place `edit.glb` and `edit.decals.json` in the project
root and run this from a Node3D.

```gdscript
const Decals = preload("res://goose_decals.gd")

func _ready() -> void:
    var shield = Decals.new()
    add_child(shield)
    var error = shield.load_bundle("res://edit")
    if error != "":
        push_error(error)
        return
    shield.rotate_y(0.46)
    # Move the fingerprint and lower its weight.
    shield.update_mark(0, 23, Vector3(0.58, -0.52, 0.0924), 0.7)
    # Replace the logo color image. All uses of image 0 see the edit.
    var art = Image.create_empty(384, 384, false, Image.FORMAT_RGBA8)
    art.fill(Color(0.50, 0.20, 0.90))
    shield.replace_image(0, art)
```

Use a same-size, uncompressed image. Pass `false` as the third
argument of `replace_image` for linear data such as a mask. Set
opacity to zero to temporarily remove a mark. A failed bundle load
preserves the previous scene. The adapter changes the target's
material override, leaving its shared mesh and GLB untouched.

### Version 1 format

- The JSON object declares `format` = `goose-shot.decals`, `version` = 1,
  `space` = `instance-local`, `transfer` = `linear` and
  `uv` = `top-left, clamp`. The positive normal direction faces out.
- Each entry of `receivers` links the Goose `instance` to an exported
  glTF `node`, `mesh` and `material`. The `base` object records factors
  and image indices for base color, metallic-roughness and emission.
  The GLB is authoritative for the complete base material.
- Each `stack` is sorted by `order` and then `id`. Its fields mirror
  [Projector and Paint](../src/decal_types.goose). `center`, `outward`
  and `up` define the local frame. `size`, `behind` and `ahead` use local
  units. `cutoff_deg` is measured from the geometric face normal.
  Mask channels 0 through 3 mean RGBA. A map index of −1 selects a
  constant. The `images` array holds one entry per used image ID,
  including width, height and a base64-encoded linear PNG in `png`.
  Keeping sidecar texels linear lets the shader interpolate them in
  the same space as the CPU. Input images must fit [0,1].
- An alpha mask requires a PNG with an alpha channel. Both the Goose
  preview and the Godot adapter reject an RGB image used as an alpha mask.
- The Godot adapter supports all five decal channels, including normal
  detail. It supports up to eight marks per receiver and uses one
  vertically packed image sheet with a white fallback row. The maximum
  width and combined height are 8192 each, with 16,777,216 pixels total.
  The adapter rejects unsupported base features through
  `unsupported_godot`. These include alpha, vertex tint, transformed
  or secondary UVs, base normal maps, AO, layered finishes, custom IOR,
  subsurface response, fibers and material variants. Use a baked GLB
  when a game needs those inputs.

## Verify the handoff

Install Node.js, Python 3 and Godot 4.7.2, then
run the checks from the repository root.

```sh
npm install --prefix build/engine gltf-validator@2.0.0-dev.3.10
python3 tests/engine/decals.py
xvfb-run -a python3 tests/engine/decals.py --render
```

The [fixture](../tests/engine/decals.goose) adds an emissive bump to the
emblem and fingerprint. It checks a front view, translation with rotation,
the back and a nonuniform mirror. Five material passes at 256×256
isolate the surface inputs from differences in lighting. These numbers
are the worst per-pose mean absolute errors in linear RGB, measured
against the original Goose frame with a 2048×1024 bake.

| Path | Albedo | Roughness | Metalness | Normal | Emission |
| --- | ---: | ---: | ---: | ---: | ---: |
| Static GLB reloaded by Goose | 0.00172 | 0.00161 | 0.00128 | 0.00145 | 0.00001 |
| Editable in Godot | 0.00104 | 0.00083 | 0.00280 | 0.00193 | 0.00001 |
| Baked emblem and live detail in Godot | 0.00226 | 0.00102 | 0.00293 | 0.00193 | 0.00001 |

Godot 4.7.2 Compatibility with Mesa llvmpipe 25.0.7 shared 137,992
foreground samples across the four views. Five silhouette samples
differed in coverage. Peak channel error on the shared area was 0.00845
for editable marks. Finite atlas sampling can soften fine edges.
Peak error reached 0.21183 on the static GLB and 0.21113 on the mixed
asset. The test also lifts and moves the fingerprint, swaps the artwork
and checks that an invalid sidecar cannot replace an already loaded prop.
