# Build game assets in Goose Shot

Start with a working project, change one setting in Goose and compare
the regenerated asset in the engine. The download links below include
the game scripts, exported assets and Godot project files. Unzip one,
import `project.godot` in Godot 4.7.2 stable and press **F5**.
No compiler is needed to play.

For the original acceptance checks, code and reviews, see the
[index of game features and pull requests](game_features.md).

| [Cascade](cascade.md) | [Postmark](postmark.md) | [Alder Ford](valley.md) |
| --- | --- | --- |
| [![Porcelain dominoes falling](gallery/cascade-game.png)](https://mewhhaha.github.io/goose-shot/gallery/cascade-godot.zip) | [![A red panda courier delivering a letter](gallery/postmark-game.png)](https://mewhhaha.github.io/goose-shot/gallery/postmark-godot.zip) | [![A path through the generated valley](gallery/alder-ford-game.png)](https://mewhhaha.github.io/goose-shot/gallery/alder-ford-godot.zip) |
| [Get the domino project](https://mewhhaha.github.io/goose-shot/gallery/cascade-godot.zip) | [Get the character project](https://mewhhaha.github.io/goose-shot/gallery/postmark-godot.zip) | [Get the valley project](https://mewhhaha.github.io/goose-shot/gallery/alder-ford-godot.zip) |
| Push one tile, then switch to clip playback. | Watch the feet during a wave and a line of silent dialogue. | Follow the trail across the stream as the level loads around you. |

## Make a change

[Install the Goose toolchain](../README.md#first-frame) on Linux. Run
these commands from the repository root with Python 3 and Godot on PATH.

```sh
python3 scripts/cascade_game.py --push 0.82
godot --path build/cascade-game
```

The Cascade, Postmark, Alder Ford and Breakwater builders print a
command you can paste into a shell. If Godot is outside your PATH,
set `GODOT` to the executable's absolute path before running a builder.
Choose a separate path for `--zip`. The builders check for conflicts
with the files they copy and the game assets they generate before
replacing those files.

[The film](../examples/cascade.goose) records a stronger push in the
animation. The live game still uses the original impulse. Press **M**
and **Space** to compare the two. The loader reads the same GLB in both
modes. Its 11 parents each carry a porcelain tile, brass marks and a box
description. Only one system writes their transforms at a time.

## Pick an output

| What the engine needs | Export | Where to start |
| --- | --- | --- |
| Static prop or a snapshot of a deformation | GLB with `--export` | [Meshes, materials and nodes](interchange.md#gltf-20) |
| Moving parts and skinned garments | GLB with `--export-animation` | [Shared skin](rigging.md#animate-weighted-surfaces-and-rigid-props), [local tracks](interchange.md#export-a-transform-animation), [sockets](interchange.md#named-nodes-and-sockets) and [collision shapes](rigid.md#collision-shapes-in-game-engines) |
| Editable skeleton or facial controls | `save_rig` or `save_morphs` | [Skin and inverse bind matrices](interchange.md#export-an-editable-rig) and [shape weights](interchange.md#export-editable-shapes) |
| A fixed-topology simulation | `.gsvat` with `--export-vat` | [Rest mesh, position and normal textures](vat.md) |
| Editable surface effects | GLB and adjacent files with `--export-godot` or `--export-decals` | [Spatial shaders](shader_godot.md) and [decal delivery](decal_delivery.md) |
| A 2D character or effect | Transparent PNG or atlas and JSON | [Alpha](images.md), [isometric tiles](films.md#fixed-scale-isometric-tiles) and [sprite playback](sprites.md) |
| A distant tree or prop | Billboard or octahedral atlas | [Full and half spheres](impostors.md#full-sphere-and-hemisphere-octahedral-views) and [Godot relighting](impostors.md#play-and-light-a-prop-in-godot-4) |

A standard glTF viewer can show the portable parts of a GLB. Keep
sidecars with the model for editable effects, timed events and custom
engine behavior. The [Godot adapters](../engine/godot) show where to
connect them. If a target lacks a feature, try the [texture baker](bake_texture.md)
or export a representative pose.

## Author a character

For four legs, [try the three Footfall builds](https://mewhhaha.github.io/goose-shot/footfall.html).
Each uses the same [joint names](quad.md) with its own measurements
and stride. In the [Godot replay](https://mewhhaha.github.io/goose-shot/gallery/footfall-godot.zip),
switch animals with **1–3** and press **G** to gallop. Compare a
[measured run](run_measurements.md) before changing the stride or the
[bend limits](footfall.md#change-the-body-plan).

[Postmark](postmark.md) blends a greeting over a walk without moving
the planted sole. Change `tall` to alter the leg proportions. Change
`wave` to control how far the forepaw lifts. The two builds share the
same choreography, six weighted surfaces and a removable letter.

Start with [body::adult or your own measurements](body.md). Set the
elbow and knee range, constrain the shoulder's swing and twist, and
give the paw clearance around the head. [Catch](catch.md) isolates the
effect of a weight and an impulse on the biceps and triceps. Run
`./goose-shot recipes pose-biped` or `./goose-shot recipes catch-impact`
for a short walkthrough.

* Define a [skeleton and weights](rigging.md), solve joint limits, or
  [bring in BVH motion](bvh.md) and [retarget the stride](retarget.md).
* [Generate skin weights](body_weights.md) on an A- or T-pose. Check
  for unbound vertices and adjust the bend across each sleeve or knee.
* Blend [actions and joint masks](actions.md). Keep [root motion](interchange.md#named-actions-and-root-motion),
  [keyframe curves](interchange.md#independent-keyframe-tracks),
  [game events](events.md) and [dialogue cues](dialogue.md) on the same clock.
* For [hair and fur](groom.md), test [moving guides](locks.md) on
  a turning head. For a fall, switch to [articulated bodies](joints.md).

### Shape and dress an arm

| [Pinna](pinna.md) | [Atelier](gesture.md) |
| --- | --- |
| [![A sculpted sleeve and its editable topology](gallery/pinna-clay.png)](gallery/pinna-guard.mp4) | ![Muscle, tendon and padding beneath the skin](gallery/gesture-1.png) |
| Compare the loop and clay workflows under the same bend. | Inspect each tissue layer before adding the sleeve. |

Pinna starts with [editable edge loops](cage.md) and [mirrored
extrusions](cage_shape.md), or with [clay brushes](clay.md) and
[guided retopology](retopo.md). Both routes arrive at 120 ordered
quads. Apply [subdivision](subdivision.md) and [multiresolution
detail](multires.md), then flex the elbow. Pinna checks for flipped
triangles throughout the bend before [packing UVs](unwrap.md) and
[baking the relief](normal_bake.md).

Atelier combines [bone landmarks](bones.md), [muscles and tendons](muscle.md),
[fat and contact](fat.md) and [sliding skin](skin.md). The sleeve follows
the final skin. Use `--set mask=47` in [the gesture film](gesture.md)
to hide just the sleeve and inspect the same motion underneath.
Cut [panels](garment.md) on the [fabric grain](weave.md), attach them to a
[moving body](garment-motion.md) and check [self-contact and layers](garment-layers.md).

For a separate example of local volume preservation, compress the
[silicone pad](solid.md) and inspect how its tetrahedral cage deforms
the surface.

## Finish a prop

[Rotate Wayfinder in the browser](https://mewhhaha.github.io/goose-shot/#game-assets)
or [download its GLB](wayfinder/wayfinder.glb). Change teams, then
view just the normal map. Both paints share the same relief. The
[Wayfinder guide](wayfinder.md) compares Goose, Godot and Blender under
a moving light.

Run these commands from the repository root to make your own version.
The first command lists available examples. The second copies the shield
scene into `films/` and keeps the imports connected to this checkout.

```sh
./goose-shot list
./goose-shot new films/banner.goose game/wayfinder
./goose-shot films/banner.goose --at f0 --export build/banner.glb
./goose-shot films/banner.goose --at f5 --variant Ember --set turn=-0.45 --still build/banner.png
```

Open `build/banner.glb` in a viewer with `KHR_materials_variants`
support. The first export contains both paints. The still shows the
second paint from an angle. For an editable rim light, see
[the Aegis spatial shader](shader_godot.md).

| Painted shield | Base color | Roughness | Tangent normal |
| --- | --- | --- | --- |
| ![Northbound with a gold bird](crest.png) | ![Paint and enamel](crest-albedo.png) | ![Fingerprint on the rim](crest-roughness.png) | ![Baked normal detail](crest-normal.png) |

[Northbound](decals.md) projects a bird across a UV seam and adds a
fingerprint that affects roughness alone. Keep [editable decals](decal_delivery.md),
bake permanent marks, or [let a wet track dry over time](marks.md).

* [Bevel edges](bevel.md), paint [vertex masks](vertex_colors.md),
  layer [wear](wear.md), then [bake several channels](channel_bake.md).
* Use [separate roughness maps](roughness.md), [filter highlights at a
  distance](gloss.md), [switch variants](variants.md) and [animate
  material properties](material_keys.md).
* Write [surface programs](shader.md) and [screen passes](screen.md).
  The CPU renderer also supports [anisotropy and sheen](fibers.md),
  [subsurface scattering](subsurface.md), [rough transmission](frost.md)
  and [triplanar mapping](triplanar.md).

## Generate a level

[Alder Ford](valley.md) starts from a seed. Edit the trail and compare
the unchanged placements away from the work area.

1. Tile the [height field](terrain.md), model [erosion and drainage](erosion.md)
   and grade [paths and streambeds](corridor.md).
2. Combine [biome masks](biome.md), [surface scattering](scatter.md)
   and [placement rules](ecology.md) for [rocks](rock.md), [grass](grass.md)
   and [trees](species.md).
3. Add [wind](wind.md), [sunlight and haze](daylight.md). Stream [geometry
   and collision](chunks.md) and check the transition to [lower mesh
   detail](lod.md) or an [impostor](impostors.md).

## Add a cutscene or effect

[Breakwater](breakwater.md) follows a flexing life ring through a splash.
It reads a [Blender camera and lamp](cutscene.md) and exports the deformation
for [vertex texture playback](vat.md). Godot reads a separate mask for
[surface foam](splash.md). The [multilayer EXR](layers.md) shades the foam
into the water and gives the airborne droplets their own `Spray` matte.
Open the EXR in Blender to warm the spray or change the fog without
rerendering the shot.

Other examples cover [smoke, dust and flame](volume.md), [rigid impacts](rigid.md),
[fracture](fracture.md), [bonded debris](bonds.md), [soft bodies](soft.md),
[ripples](water.md), [liquid pours](liquid.md) and [sand and snow](granular.md).

## Build and verify a set

```sh
./goose-shot assets game-assets.json
./goose-shot assets game-effects.json
./goose-shot assets game-effects.json
```

The [first manifest](../game-assets.json) checks a triangle budget and
writes a sprite sheet. The [effects manifest](../game-effects.json)
publishes the shader, decal, vertex animation and compositing outputs.
The repeated command should skip all four IDs. See [incremental builds](assets.md)
for dependency tracking and failure recovery, [budgets](budgets.md) for
limits by platform and [engine checks](engine_checks.md) for playback tests.

For a project-specific format, [register an importer](readers.md),
[convert coordinates and units](mesh_convert.md) and list every external
file it reads. Use the [local catalog](catalog.md) to find signatures
without leaving the project.
