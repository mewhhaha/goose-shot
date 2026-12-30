# Postmark

[Try the live rig](https://mewhhaha.github.io/goose-shot/postmark.html) · [Watch both builds](gallery/postmark.mp4) · [Download the Godot replay](gallery/postmark-godot.zip) · [Edit the film in Goose](../examples/rig/postmark.goose)

A red panda courier walks six steps, waves and calls “Mail for you!”
while carrying a sealed envelope in the other paw. The three-second film
is silent. A [cue sheet](../examples/rig/postmark.cues) drives the lips,
jaw, brows and ears.

| Compact, frame 76 | Tall, frame 43 |
| --- | --- |
| ![Red panda courier in a teal cap holding a letter and waving mid-step](gallery/postmark.png) | ![The same greeting on longer legs with the opposite foot planted](gallery/postmark-tall.png) |

## Try a different performance

In the [browser](https://mewhhaha.github.io/goose-shot/postmark.html),
switch between **Yield** and **Resist**, then use **Replay hit** to slow
down the recovery. **Upward** shows the shoulder turning to keep the paw
clear of the face. Turn on **Bones** to see how hard the waving arm works.
Drag to turn the model or use arrow keys while the view has focus.

**Save GLB** bakes all 181 poses for the selected build and writes the
six control values to `animations[0].extras.gooseShot`. The two films
below the controls show the original takes. The browser uses its own
lighting and runs the same [Goose solver](../bench/postmark_web.goose)
as the command line. The exported animation plays without the solver.

Run the [film](../examples/rig/postmark.goose) from the repository root.
A positive impact knocks the waving paw down. Compare the same 220 g load
and 0.72 N·s impulse with two different strengths.

```sh
./goose-shot rig/postmark --params --json
./goose-shot rig/postmark --set strength=0.55 --set load=0.22 --set impact=0.72 --at f76,f81,f86,f108 --atlas build/yield.png --columns 4
./goose-shot rig/postmark --set strength=1.55 --set load=0.22 --set impact=0.72 --at f76,f81,f86,f108 --atlas build/hold.png --columns 4
```

At frame 76 both wrists are about 46 cm above the chest joint. At
frame 86 the weaker wrist is 21 cm above it and the stronger wrist is
39 cm above it. They approach the same height again near frame 108.
For a view inside a single joint, [Catch](catch.md) shows how the
motor recruits the biceps and triceps to lift and brake a weight.

[Watch both impacts](gallery/postmark-impact.mp4) together at 40% speed.
The [live comparison](https://mewhhaha.github.io/goose-shot/postmark.html#response)
plots wrist height during playback. Download **Data (CSV)** for the two
curves, activation, joint torques and shoulder clearance adjustment.
The comparison always uses the same two presets. The sliders above it
control the live courier independently.

| Control | Default | Effect |
| --- | ---: | --- |
| `strength` | 1 | Torque multiplier, 0.2–2. At 1, the shoulder can exert 3.2 N·m and the elbow 1.25 N·m. |
| `brace` | 0.4 | Co-contraction from 0 to 1. Higher values stiffen the hold, increase damping and keep some tone in the sleeve. |
| `load` | 0 | Extra mass at the waving paw, 0–0.5 kg. It affects inertia and gravity. No visible weight is added. |
| `impact` | 0 | Impulse at the waving paw, −1 to 1 N·s. Negative values kick it upward. |
| `hit_time` | 1.28 | Impact time in seconds, 0–3. Try a time during the greeting. |
| `tall` | 0 | Interpolate leg lengths and hip spacing from 0 to 1. |
| `wave` | 1 | Blend from a normal arm swing at 0 to a full wave at 1. At 0 the effort layer has no influence. |
| `mail` | 1 | Set to 0 to remove the envelope and free the carrying arm. |
| `talk` | 1 | Set to 0 to rest the jaw and mouth. The eyes still blink. |
| `stage` | 1 | Set to 0 to omit the boards and studio from the character export. |

```sh
./goose-shot rig/postmark --at f76 --still build/postmark.png --spp 64
./goose-shot rig/postmark --set tall=1 --at f43 --still build/postmark-tall.png --spp 64
./goose-shot rig/postmark --set mail=0 --set wave=0.5 --set talk=0 --at f76 --still build/empty-paws.png
./goose-shot movie rig/postmark build/kick.mp4 --set impact=-0.65 --set hit_time=1.1 --range 0:179 --spp 7 --temporal 4 --shutter 140 --jobs 3
```

The camera tracks forward travel. A partial wave, a load or a blow
can extend the arm farther sideways. The film allows extra room for
the entire take while keeping the framing fixed at `wave=0`.

## Adapt the rig

1. **Start from measurements.** [Build a biped](body.md) with
   `body::adult(height)` for a human or edit a `body::Shape` for a
   stylized character. In [the choreography](../studies/postmark.goose),
   `proportions` sets the thigh, shin and hip spacing. `skeleton` builds
   an A-pose with a jaw and tail. The default 17 joints are the
   [retargeting](retarget.md) contract.
2. **Plant the feet and attach the prop.** Each foot stays put for
   0.55 s in the source motion and swings for 0.45 s. The pelvis shifts
   over the support side, the chest counter-rotates and the heel rises
   ahead of the toe. `body::reach` limits knee flexion and corrects
   the ankle after retargeting. Another solve holds `Grip` relative
   to the moving chest.
   Replace the children of `Grip/MailSocket/Letter` to change the prop.
3. **Layer a gesture.** The eyes turn before the lift. The wrist follows
   the forearm with a delay. `action::overlay` masks the greeting to
   `ShoulderR`, `ElbowR` and `Paw`. The gain rises over 0.105–0.445 s
   and falls over 2.21–2.62 s. Edit the angle targets in `salute`.
   [Dialogue cues](dialogue.md) supply four lip weights and a jaw angle.
   `LipPlane` separates mouth tilt from contour scaling for Godot.
4. **Limit and protect.** `body::constrain` bounds swing and twist
   relative to the bind pose. `body::avoid` rotates the shoulder just
   enough for three spheres on the wrist, palm and fingertips to clear
   a head-sized sphere. Adjust those dimensions with the model.
5. **Dress the skeleton.** [The garment builder](../studies/postmark_outfit.goose)
   sews both sleeves into the same indexed jacket. A half-angle joint
   carries the centre of each knee and elbow bend. Two shoulder guides,
   two flexor guides and three delayed tail joints bring the count to 28.
   [The model](../studies/postmark_model.goose) uses [rig::attach](rigging.md#animate-weighted-surfaces-and-rigid-props)
   for six deformable surfaces. The soles and envelope have rigid sockets.

The [motors](body.md#tune-the-motor) replay from rest at 240 Hz and
split steps at impact times. They project one linear impulse onto
three hinges, with moment arms of 26, 15 and 35 cm for shoulder,
elbow and torso. The head counters part of the roll. These are
independent spring and damper models with torque limits. Foot targets,
the hand clearance test and the authored weight shifts handle contact.
The model does not solve whole-body dynamics, continuous collision
detection or anatomical tissue deformation.

## Play and inspect the animation

Extract the [Godot project](gallery/postmark-godot.zip). Import
`project.godot` in **Godot 4.7.2 stable** and press **F5**, or run
`godot --path .` in the extracted folder. Keep both GLBs beside the scripts.

![Compact and tall couriers paused on frame 76 in Godot](gallery/postmark-game.png)

Press **Space** to pause or resume and **R** to replay. Press **V** to
cycle between both couriers, the compact rig and the tall rig. Drag the
slider to scrub, or use **Left** and **Right** to pause and step one
frame at a time. Switching views keeps the same frame. Watch the boot
against a board edge to check for sliding.

To play your own take, extract a fresh copy of the project and close
the editor. Save the **Compact** performance from the browser as
`compact.glb` in that copy, or save the **Tall** performance as
`tall.glb`. Keep both files beside `project.godot`. Try **Yield** in
one lane and **Resist** in the other, then seek to frame 86.
In Blender, set the scene to 60 fps before importing the GLB to use
the same frame numbers.

```sh
python3 scripts/postmark_game.py --zip build/postmark-godot.zip
godot --path build/postmark-game
```

The [download check](../tests/engine/downloads.py) rebuilds the project,
compares it byte for byte with the gallery and opens the extracted
archive in Godot. It tests the clock, keyboard controls, slider, view
switching and loop. See [the build instructions](valley.md#rebuild-from-source)
for the optional graphical check.

## Regenerate a game asset

```sh
./goose-shot rig/postmark --set stage=0 --export-animation build/postmark.glb
./goose-shot rig/postmark --set stage=0 --set tall=1 --export-animation build/postmark-tall.glb
./goose-shot rig/postmark --set stage=0 --set impact=0.72 --set load=0.22 --export-animation build/struck.glb
```

Each [animation](interchange.md#export-a-transform-animation) contains
181 keys at 60 Hz including the end pose. The two builds share the same
layout of 131 nodes, 44 meshes and 14 materials. `Armature_0` contains
the 28 corresponding `Skin_0_…` bones for the jacket, trousers, boots
and tail. The ordinary node hierarchy keeps the sockets accessible.
For a runtime bone override, update the matching logical joint too.
The animation includes 1.62 m of forward travel along +Z. Apply it once.

The GLB bakes the result. Edit the rig, mask, cues and effort in Goose.
For [incremental builds](assets.md), include
`"inputs": ["examples/rig/postmark.cues"]` to detect dialogue edits.

Godot 4.7.2's runtime importer can keep the [vertex colours](vertex_colors.md)
without enabling them on the white `Markings` material. Switch them on
for `Face`, `Brush` and `Tunic`. The [playable project](../examples/game/postmark/replay.gd)
includes a small shader to display the linear colour data with the
Compatibility renderer.

## Measure foot slide

[The native regression](../tests/postmark.goose) samples every 1/120 s.
Each step lasts 0.5 s. The source rig holds the foot still for another
25 ms on either side of that step, so both feet support the courier
for 50 ms at each transfer. Contact starts and ends between baked
keys at 60 Hz. Interpolation can lift the boot slightly early or
finish the landing slightly late.

The table covers the central 0.5 s of each contact. Raw drift is the
greatest distance from the ankle's first uncorrected position in that
step. Planted error compares the solved ankle to its fixed target.
The last column checks the ankle and all four corners of each sole's
bounds halfway between consecutive baked keys in Godot.

| Build | Thigh / shin | Raw drift | Planted error | Godot between keys |
| --- | ---: | ---: | ---: | ---: |
| Compact | 18 / 22.5 cm | 31.12 mm | <0.001 mm | 0.0557 mm |
| Midpoint | 25.3 / 23.55 cm | 16.38 mm | <0.001 mm | — |
| Tall | 32.6 / 24.6 cm | 63.86 mm | <0.001 mm | 0.0460 mm |

The [Godot check](../tests/engine/postmark.py) overwrites the compact
asset with the tall build, restores the compact controls and compares the
regenerated bytes. It checks mesh connectivity, face winding and the shared
skin, then validates both builds plus a quiet, non-waving control.
[Playback](../tests/engine/postmark.gd) checks the bone and socket poses,
grip, mouth, blink and feet at 361 times per build. The thresholds are
0.01 mm at keys and 0.1 mm between keys. The optional display run checks
the painted face and raised paw, then seeks back to verify the silhouette.

```sh
./scripts/build tests/postmark.goose build/test-postmark
build/test-postmark --allow-files . --
# Requires Node, npm and Godot 4 on PATH, or set GODOT to its executable.
npm install --prefix build/engine --ignore-scripts --no-save --no-audit --no-fund gltf-validator@2.0.0-dev.3.10
python3 tests/engine/postmark.py
# With a display, also save rendered frames to build/engine.
python3 tests/engine/postmark.py --render
```
