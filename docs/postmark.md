# Postmark

[Download the interactive Godot replay](gallery/postmark-godot.zip) · [Edit the film in Goose](../examples/rig/postmark.goose)

A red panda courier walks six steps along a pier, waves with one paw and
calls “Mail for you!” while carrying a sealed envelope in the other.
[Watch both builds side by side](gallery/postmark.mp4) for three seconds.
The animation is silent. The mouth follows a small [cue sheet](../examples/rig/postmark.cues).

| Compact, frame 76 | Tall, frame 43 |
| --- | --- |
| ![Short red panda in a teal cap holding a letter and waving mid-step](gallery/postmark.png) | ![The same greeting on longer legs with the opposite foot planted](gallery/postmark-tall.png) |

## Play and inspect the animation

Extract the [526 KiB Godot project](gallery/postmark-godot.zip) into its
own folder. Import `project.godot` in **Godot 4.7.2 stable** and press
**F5**, or run `godot --path .` in the extracted folder. Keep both GLBs
beside the scripts. The project includes the play guide and MIT license.

![The compact and tall couriers paused on frame 76 in the Godot replay](gallery/postmark-game.png)

Press **Space** to pause or resume and **R** to replay. Press **V** to
cycle between both couriers, the compact rig and the tall rig. Drag the
slider to scrub, or use **Left** and **Right** to pause and step one
frame at a time. Switching views keeps the same frame. Each dock tracks
with its courier. Watch the boot against a board edge to check for sliding.

The [replay project](../examples/game/postmark/replay.gd) reads the two
clips at runtime. To regenerate it after changing the film or cue sheet,
run the builder from the repository root. Omit `--zip` for local play
only.

```sh
python3 scripts/postmark_game.py --zip build/postmark-godot.zip
godot --path build/postmark-game
```

The [download check](../tests/engine/downloads.py) rebuilds this archive
and [Alder Ford](valley.md), compares them with the gallery and opens the
extracted projects in Godot. It tests the clock, keyboard controls, slider,
view switching and loop. See [the build instructions](valley.md#rebuild-from-source)
for the optional graphical check.

## Try a different performance

Run the [film](../examples/rig/postmark.goose) from the repository root.
The camera follows the pelvis. Watch the sole against the board edges
to judge the contact in world space.

```sh
film=examples/rig/postmark.goose
./goose-shot "$film" --at f76 --still build/postmark.png --spp 28
./goose-shot "$film" --set tall=1 --at f43 --still build/postmark-tall.png --spp 28
./goose-shot "$film" --set mail=0 --set wave=0.5 --set talk=0 --at f76 --still build/empty-paws.png
```

| Control | Default | Effect |
| --- | ---: | --- |
| `tall` | 0 | Interpolate leg lengths and hip spacing from 0 to 1. |
| `wave` | 1 | Blend from a normal arm swing at 0 to a full wave at 1. |
| `mail` | 1 | Set to 0 to remove the envelope and free the carrying arm. |
| `talk` | 1 | Set to 0 to rest the jaw and mouth. The eyes still blink. |
| `stage` | 1 | Set to 0 to omit the boards and studio from the character export. |

## How the motions fit together

[The performance](../studies/postmark.goose) is a function of seconds.
Every evaluation starts with a fresh pose, so scrubbing backwards and
rendering isolated frames use the same path.

1. `stride` loops once a second on a reference rig with two 23 cm leg
   segments. An [additive action](actions.md) nods the head and moves the
   root 1.62 m along +Z in three seconds.
2. `greeting` has keys for **both** arms. A mask on `action::overlay`
   enables only `ShoulderR`, `ElbowR` and `Paw`. The gain rises from
   0.29 to 0.68 s and falls from 2.10 to 2.54 s. Removing the letter
   exposes the untouched swing on the other side.
3. `rig::reach` solves the reference steps. [Retargeting](retarget.md)
   maps all 17 joint names to the selected build. Each stance lasts 0.5 s
   at a fixed world anchor. During swing the ankle rises 10.6 cm along its
   authored path and blends toward the retargeted arc near the apex.
4. A separate [two-bone reach](rigging.md) places `Grip` relative to the
   chest. [The model](../studies/postmark_model.goose) parents the envelope
   to `Grip/MailSocket/Letter`. Replace the children of `Letter` to change
   the prop while keeping the grip and its orientation.
5. [Dialogue cues](dialogue.md) press, open, widen or round the mouth.
   `viseme::drive` turns `Jaw` and supplies four weights for the lip and
   tongue scales. The cues lead the pose by 12 ms with a 48 ms attack and
   55 ms release. Edit the times and strengths in the cue sheet to retime
   the call. Keep its `M`, `A`, `E`, `O` and `SIL` vocabulary or add
   matching rules in `speak`.

## Regenerate a game asset

```sh
film=examples/rig/postmark.goose
./goose-shot "$film" --set stage=0 --export-animation build/postmark.glb
./goose-shot "$film" --set stage=0 --set tall=1 --export-animation build/postmark-tall.glb
```

Each [transform animation](interchange.md#export-a-transform-animation)
contains one forward pass with 181 samples at 60 Hz, including the end
pose. The 99 named nodes, 25 meshes and 11 materials keep the same layout
across builds. Only the local translation, rotation and scale channels
travel with the rigid pieces. The mask, IK, cue controls and retarget map
remain editable in Goose. There is no skin, audio or runtime solver in
the GLB. The root already moves forward, so applying the same travel in
game code would double the speed.

For [incremental builds](assets.md), include
`"inputs": ["examples/rig/postmark.cues"]` in the asset entry. The film
reads the cue sheet at runtime, so the build needs this path to detect
dialogue edits.

In Godot 4, play the single animation on the imported `AnimationPlayer`.
When loading at runtime with `GLTFDocument` in Godot 4.7.2, the importer
kept the [vertex colors](vertex_colors.md) but left their material switch
off. Enable the colors on the two meshes that share the white
`Markings` material. Here `model` is the result of `generate_scene`.

```gdscript
for part_name in ["Face", "Brush"]:
    var part: MeshInstance3D = model.find_child(part_name, true, false)
    var paint: BaseMaterial3D = part.get_active_material(0)
    paint.vertex_color_use_as_albedo = true
```

## Measure foot slide

[The Goose regression](../tests/postmark.goose) samples every 1/120 s.
Raw drift is the greatest distance from the ankle's first uncorrected
position in the same stance. Planted error compares the solved ankle to
its fixed target. The last column also checks halfway between consecutive
baked keys in Godot, including all four corners of each sole's bounds.

| Build | Thigh / shin | Raw drift | Planted error | Godot between keys |
| --- | ---: | ---: | ---: | ---: |
| Compact | 18 / 22.5 cm | 33.38 mm | <0.001 mm | 0.0451 mm |
| Midpoint | 25.3 / 23.55 cm | 16.90 mm | <0.001 mm | — |
| Tall | 32.6 / 24.6 cm | 67.12 mm | <0.001 mm | 0.0249 mm |

The [Godot check](../tests/engine/postmark.py) overwrites the compact
asset with the tall build, restores the compact controls and compares the
regenerated bytes. It validates both builds plus a quiet, non-waving
control with the Khronos validator. [Playback](../tests/engine/postmark.gd)
checks the hierarchy, leg lengths, root travel, grip, mouth, blink and
foot positions at 361 times per build. The thresholds are 0.01 mm at
keys and 0.1 mm between keys. The optional display run checks the
painted face and raised paw, then seeks back to verify the silhouette.

```sh
./scripts/build tests/postmark.goose build/test-postmark
build/test-postmark --allow-files . --
# Requires Node, npm and Godot 4 on PATH, or set GODOT to its executable.
npm install --prefix build/engine --ignore-scripts --no-save --no-audit --no-fund gltf-validator@2.0.0-dev.3.10
python3 tests/engine/postmark.py
# With a display, also save rendered frames to build/engine.
python3 tests/engine/postmark.py --render
```
