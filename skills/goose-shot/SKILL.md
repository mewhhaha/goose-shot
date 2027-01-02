---
name: goose-shot
description: Author, render, inspect and deliver Goose Shot films, animations and game assets in Goose. Use for code-first 3D work, named subject checks, reference matching, GLB export and Godot handoff.
---

# Goose Shot

Translate the brief into observable checks. For a courier waving with a
letter, identify the letter, the waving palm and the start and peak poses.
Agree on the target consumer, output size and any required editable parts.

For a model from a photo or clip, open [Trace](https://mewhhaha.github.io/goose-shot/trace.html)
or run `./goose-shot recipes trace-video --json` from the checkout.
Read the [guide](../../docs/trace.md). Save an editable project alongside the GLB.
Check visible paw contacts and occluded joints against the original before
accepting the track. Only project source colours into a shared model when intended.
For offline atlas tools, see [UV samples and masked gutters](../../docs/bake_texture.md#baking-into-an-offline-editors-atlas).
For thickness or voxel bakes, [sample signed crossings](../../docs/bake_texture.md#signed-crossings-through-a-grid)
and check that the winding returns to zero across each closed column.

For offline JS importers, [place a mesh or split chart seams](../../docs/mesh_convert.md#portable-mesh-operations)
and keep the same vertex map for skin weights and shape deltas.
Use [portable skinning](../../docs/trace.md#portable-skinning) to check
the whole pose or prepare a set of contact points for repeated samples.
If a joint remap leaves two weights on the same bone, [combine the
repeated influences](../../docs/trace.md#combine-repeated-influences)
before posing or exporting the four-slot binding.

For a model from a concept picture, run `./goose-shot carve --prompt "SUBJECT"`
and give the text with the picture to an image maker. Carve its eight-view
sheet with [`carve`](../../docs/carve.md) and compare both rows of the proof.
For shallow features, use a matching `--normals` or `--depth` PNG when
available. Check `relief.status` in the report. An ignored sheet leaves
the outline model unchanged. Turn a light across the GLB to see relief.
Redraw any view with a mismatch above 0.2 instead of raising the limit.

To make a model without a skeleton move, run
[`bind`](../../docs/bind.md) on a GLB that stands on its feet. It exports a
walk, and a trot and gallop for animals. A cat also runs and leaps onto a
shelf with [`feline`](../../docs/feline.md). Run the `check` command from its
report for every clip and look at the proof. A bound dog or cat rolls on
the measured outline of each paw. Keep the original animation keys when
checking floor contact between frames.

With a video of the real animal, use [`footage`](../../docs/footage.md).
Look at the frames it cuts out, fill in the joints you see and pass the
solved stride to `bind --stride`. Put any dog, cat or horse clip next to the
film with `beside` before you call it realistic. Dogs and horses move [as
measured](../../docs/gaits.md) without a film.

For hair cards and other [blended surfaces](../../docs/textures.md#blended-coverage),
use `alpha_blend:true` and increase `--spp`. Check the back of each card
and use `double_sided:true` where both faces should be visible. Picks and
depth use the half-opacity contour.

## Start small

Use a trusted checkout and project. A film can read project files and
start workers. Run source from a download, a chat or another agent with
[`sandbox`](../../docs/sandbox.md) until someone has reviewed it. From the checkout root, check the host, find a workflow
and read the closest working example.

```sh
./goose-shot probe --json
./goose-shot recipes raise hand
./goose-shot recipes pose-biped
./goose-shot recipes catch-impact
./goose-shot list --json
./goose-shot catalog name_material --json --limit 1
```

- If the compilers are missing run `./goose-shot setup`, then repeat the
  probe. Use Linux x86-64-v2 or newer, glibc 2.38+ and Python 3.9+.
  [Setup and recovery](../../docs/recipes.md) includes a clean project.
- For trusted image and movie work, default to the [automatic renderer](../../docs/gpu_preview.md).
  Use `--preview-json` for the actual backend per frame, `--gpu` to require
  hardware or `--cpu` for a CPU reference. Inspect available adapters with
  `./goose-shot probe --devices --json`. Keep untrusted films in the sandbox.
- Run the launcher by absolute path from the project directory when
  working outside the checkout. `new --with-assets` copies declared
  runtime files. Imports still reference this checkout. For concurrent
  jobs use distinct `SHOT_WORKER` names and explicit output paths.
- [Catalog](../../docs/catalog.md) results include signatures, defaults
  and `usages` with code and locations. Study the relevant call before
  editing. Use `main` for controls and `draw` for frame-dependent poses,
  lighting and camera. Name tracked nodes with `add_node` and materials
  with `name_material`. Check direct seeks for stateful simulations.
- For a softer [dielectric highlight](../../docs/textures.md#dielectric-reflection),
  lower `Material.specular`. Check `specular` and `specular_color` with
  `--pick X,Y --json` on a mapped surface and again after GLB export.
- For [absorbing glass](../../docs/frost.md#absorption-through-glass),
  use a closed, outward-wound mesh with positive `thickness`, a linear
  `attenuation_color` and a world-space `attenuation_distance`.
  Allow three or more CPU bounces. Scale the mesh to check absorption.
- Search the [prop library](../../docs/library.md) with `recipes make-prop`
  for a seeded GLB workflow. For an [MCP client](../../docs/mcp.md), run
  `./goose-shot mcp --project DIR` on a trusted local project. Add
  `--allow-source-edits` only when the client should change executable
  Goose source. Keep client approval enabled. Only `shot_sandbox` isolates the code it runs.

## Pose a character

- [Key poses in JSON](../../docs/poses.md) are the quickest start. Run
  `recipes keyframe-character`, then edit the sheet and run the film
  again without compiling. Set the extremes and contacts first. A sheet
  also adds a look or a gesture to a [gait](../../docs/poses.md#add-a-pose-to-a-gait).
- After every change run [`motion`](../../docs/motion.md) on the film or
  GLB. It lists frames that snap, feet that slide, animal legs that fold shut
  or lock straight and seams in a loop.
  On a GLB, choose the zero-based animation with `--clip`. It samples
  the combined key times, including cubic tracks. Watch the motion between
  keys too. For a film, render its key poses with `--atlas`.
- [Build a biped](../../docs/body.md) from `body::adult(height)` or an
  editable `body::Shape`. Use the IDs returned by `body::build`. Apply
  root motion before `body::reach` and check its residual in metres.
  A nonzero residual can indicate an unreachable hand or foot.
- For a [skinned GLB](../../docs/characters.md) with stretching or shrinking
  parts, use `character::load_affine`. Give each actor its own
  `character::rest_scales(model)` array and pass it to `sample` and `deform`.
  Check a prop with `character::world_matrices` at a key and between keys.
  For authored tangent frames, size a `float4` array with
  `character::bind_tangents(model,part).len` and pass its slice as the
  last argument to `deform`. Check the sign on mirrored joints.
- [Generate starting weights](../../docs/body_weights.md) with
  `weights::biped(binding,actor,ids,mesh)`. Fit the mesh to the bind pose.
  Correct `binding.unmapped` vertices and inspect the pose at full bend.
- For a [weighted surface](../../docs/rigging.md#animate-weighted-surfaces-and-rigid-props),
  keep the rest mesh and weights fixed. Supply the logical nodes in
  skeleton order to `rig::attach`. Run `recipes pose-biped` to compare
  compact and tall proportions and replay an exported walk.
- For [muscle effort](../../docs/catch.md), run `recipes catch-impact`.
  Measure the lift, dip and recovery separately. At the hit, check
  velocity and activation on the exported `Weight` node. Try `impact=0`
  or `strength=1` as separate controls with the same camera.

- For a [quadruped](../../docs/footfall.md), run `recipes animate-quadruped`.
  For a [gallop](../../docs/gallop.md) set the lead with `gait::gallop` and
  seek with `gait::run`. Choose a [paw profile](../../docs/quad.md#choose-a-paw-profile)
  before fitting custom proportions. Fit the standing mesh with `weights::quadruped`,
  apply the gait, then call `gait::absorb` once. Tune a galloping skin with
  [`weights::StrideFit`](../../docs/quad_weights.md#adjust-a-running-skin-to-the-mesh)
  if the inner legs pull on the torso. In Footfall use `gait=3`
  and `lead_left=1` for the left lead. Check all four contact residuals
  and inspect the armature and skin in an export with `stage=0`.
  [Compare the stride](../../docs/run_measurements.md) with the observed
  landings before retiming. Use the complete 60 Hz clip for this check.
  For a running dog, inspect both forepaws at frames 5, 7 and 8. The
  second should hang as the first extends, then flatten before landing.
  Add `--set gait=3 --set view=0 --set follow_foot=1 --at f11,f12,f13,f14`
  to see the main pad and four toe pads stay down as the wrist yields and rises.
  [Sculpt each paw](../../docs/footfall.md#shape-the-paws) as a single shape.
  On each front leg, put the dewclaw on the inside and the wrist pad higher
  on the back. Paint the pads and toe lines in the [coat texture](../../studies/footfall_coat.goose)
  and check the whole footprint.
  Outside the checkout, use `new --with-assets` to include hair and scenery.
  [Check a horse's carpus, hock and head nod](../../docs/run_measurements.md#trace-the-horse-in-52-images)
  separately from hoof timing. For [hoof breakover](../../docs/gallop.md#roll-a-hoof-onto-its-toe)
  measure the rigid sole with `gait::toe_edge` and set `Run.toe`. Check
  `v(0,-leg.sole,f.toe)` against `f.ground` through the heel rise.
  If a custom pose moves a shoulder, reuse
  `gait::swing_leg`'s ratio with `quad::plant_coupled`.
  With a local copy of a reference, use the [offline side-by-side review](../../docs/run_measurements.md#step-through-the-footage-beside-the-render).
  Keep the resulting HTML private unless you have permission to share it.
  For slow motion, export a second file with `--animation-substeps 8`
  and preserve the 480 Hz samples in the receiving tool.

## Inspect a change

Run in a clean workspace or choose fresh paths. Check the controls
before changing them. Keep overrides consistent across passes.

```sh
./goose-shot new films/courier.goose rig/postmark --with-assets
./goose-shot films/courier.goose --params --json
./goose-shot films/courier.goose --at f0,f30,f60 --lint --json
./goose-shot films/courier.goose --draft --at f0,f30,f60 --atlas build/wave.png --columns 3
./goose-shot films/courier.goose --draft --at f30 --qa --qa-name Paper --qa-strict
./goose-shot visibility films/courier.goose --draft --at f0,f60 --object PalmR --min-rise-px 100
```

Open `build/wave.png`. Look for an intact letter and a readable silhouette
through the gesture. The palm should rise about 136 px. Append `--set wave=0`
to the last command as a negative control. Expect zero rise and exit 3.
Repair [compiler and parameter errors](../../docs/diagnostics.md) from
stderr before assessing the image.

| Question | Evidence |
| --- | --- |
| Which part is it? | `--scout --json` gives paths. `--pick X,Y --lights --json` samples one ray. Copy an exact object path when labels repeat. |
| Is the framing safe? | [QA](../../docs/qa.md) projects geometry. Read the last JSON line for counts and inspect earlier findings. Strict checks exit 3 on issues. |
| Does it move cleanly? | [Motion](../../docs/motion.md) reads the joints. Fix every finding, then judge timing and weight by eye, for an animal next to [a film](../../docs/footage.md#compare). `recipes review-motion` includes a failing control. |
| Is it visible and moving? | [Visibility](../../docs/visibility.md) compares sampled coverage with an isolated render. Check failure previews and blockers. Camera movement and occlusion affect centroid motion. For a planted foot use `recipes check-contact`. |
| Did the image improve? | [Direction](../../docs/direction.md) measures masked color, brightness and framing. [Compare and match](../../docs/compare.md) show changes or try bounded controls against a reference. Inspect the final beauty at delivery resolution. |

When rebuilding [vertex normals](../../docs/trace-mesh.md#refresh-vertex-normals),
match the original area, equal-face or corner-angle weighting.
Check for skipped triangles and undefined directions before export.

For offline visibility and IDs, reuse the
[orthographic canvas](../../docs/trace.md#reuse-the-canvas-rasterizer)
or [projected triangles](../../docs/trace.md#projected-triangles)
with perspective-correct interpolation. For translucent canvas layers,
preserve the [opaque depth](../../docs/trace.md#read-only-depth) and
blend passing samples in submission order.

## Hand off

For typed-array meshes in a browser editor or Node script, use the
[portable GLB writer](../../docs/portable-glb.md) shared with Trace.
Read embedded streams with [openGLB](../../docs/portable-glb.md#read-an-embedded-glb).
It returns raw components. Apply normalization where the accessor requests it.
For [packed edits](../../docs/portable-glb.md#edit-packed-streams), clone
the graph and BIN first. Check for shared keys before changing their values.
Validate the file, then sample the skin and morph tracks in the intended
consumer. Keep the editable project alongside the exported file.

Choose `recipes export-model` for one pose or `recipes export-animation`
for transform tracks. For a [multi-primitive assembly](../../docs/interchange.md),
compare fitted views after reloading the pose. Static export regroups
untouched primitive children. Animation keeps the explicit nodes.
If contacts slip between keys, drive motion with
`Frame.time`, add [`--animation-substeps 2`](../../docs/interchange.md#export-a-transform-animation)
and verify the midpoints in the target engine.
For changing vertices, choose the [rig, morph or
VAT pipeline](../../docs/game_pipeline.md). Reimport the result, seek
representative poses and check scale, materials and animation in the
[target application](../../docs/engine_checks.md).
Keep a [glTF scene](../../docs/interchange.md#gltf-20) intact to preserve
authored tangent frames. Check `--pass normal` on mirrored seams and
deformed poses before and after static export.

For batches start with `recipes build-assets`. Declare runtime reads and
dependencies in the [manifest](../../docs/assets.md). Check `failed` and
`blocked` before trusting existing outputs. A failed build can leave an
older file on disk.
Use `recipes package-godot` to deliver the complete directory. Verify
it after relocation. Distinguish files checked by hash from assets
exercised in Godot.

Report the source revision, exact commands, overrides, selected frames,
outputs and required sidecars. Include a small preview, observed values,
failed checks and any consumer or frame ranges left untested.
