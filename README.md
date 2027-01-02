# Goose Shot

Write a 3D scene in Goose and compile it to one Linux executable. Render a film, export an animated model or build a level you can walk through in Godot.

[![Tide, three glowing paper lanterns reflected in a simulated pool](docs/gallery/tide.png)](examples/tide.goose)

[Visit the website](https://mewhhaha.github.io/goose-shot/) · [Downloads](https://github.com/mewhhaha/goose-shot/releases) · [Agent workflows](docs/agent_features.md) · [Build game assets](docs/game_pipeline.md) · [Watch the 16-second reel](docs/gallery/reel.mp4) · [Twelve example films](docs/gallery/README.md) · [Measured performance](bench/results/README.md)

Goose Shot takes its code-first workflow from [Bloodshot](https://github.com/anomalyco/bloodshot). The scene, modeling tools, CPU renderer, image codecs and film CLI are written in Goose. [goose-to-wasm](https://github.com/mewhhaha/goose-to-wasm) emits Wasm64 and [wtime](https://github.com/mewhhaha/wtime) compiles it ahead of time to x86-64. The resulting film runs without either compiler, a C toolchain or a GPU.

The launcher tries [GPU rendering](docs/gpu_preview.md) first for stills
and movies. If hardware is unavailable or the scene needs a CPU feature,
it runs the Goose renderer. Use `--cpu` to skip graphics drivers or
`--gpu` to fail when hardware cannot draw a requested sample.
`./goose-shot probe --devices --json` lists the available adapters.

## Trace a picture or video

[Open Trace](https://mewhhaha.github.io/goose-shot/trace.html) to paint a silhouette, draw a skeleton and follow the joints through a local clip. Correct doubtful frames, orbit the rounded mesh and save an animated GLB. The [Trace guide](docs/trace.md) covers depth assumptions, local files and automation.

```sh
./goose-shot trace docs/site/trace-cat.json --out build/tabby.glb
./goose-shot orbit --input build/tabby.glb --fit --clip 0 --at f12 --still build/tabby.png
```

## Carve a model from drawings

Give the carver one sheet with a subject drawn from eight sides. It cuts the shape from the outlines, corrects drawings that are off centre and paints the model with them. The [guide](docs/carve.md) covers how to ask an image maker for the sheet and how close the result gets.

[![Eight drawings of a tabby and the model carved from them](docs/gallery/carve-cat.png)](docs/carve.md)

```sh
./goose-shot carve docs/gallery/carve-sheet.jpg --out build/carved.glb --proof build/carved.png
```

Then give it a skeleton. [`bind`](docs/bind.md) finds the joints of any standing person or four-legged animal in a GLB and exports a walk, plus a trot and gallop for animals. A cat also [leaps onto a shelf](docs/feline.md), with muscles that swell, a belly that swings and breath that quickens. Dogs and horses take [steps measured on real ones](docs/gaits.md), and [`footage`](docs/footage.md) copies the steps of an animal you filmed.

[![The carved tabby crouches, leaps and lands on a shelf](docs/gallery/cat-leap.webp)](docs/feline.md) [![The carved tabby running](docs/gallery/cat-run.webp)](docs/feline.md)

```sh
./goose-shot bind build/carved.glb --out build/walking.glb --proof build/walking.png
```

## First frame

Use Linux on an [x86-64-v2 or newer CPU](https://github.com/mewhhaha/wtime/blob/v0.18.59/docs/wtime-aot/x64-abi.md#1-target-platform--isa-policy).
The goose-to-wasm compiler needs glibc 2.38 or newer, available on Ubuntu 24.04 and
Debian 13. Compiled films are statically linked. Run setup from the
repository root to download and verify both pinned releases under
`.tools/` using Bash, curl, tar and sha256sum.

```sh
./goose-shot setup
./goose-shot orbit --at f12 --still build/orbit.png
./goose-shot celadon --preview --size 1920x1080 --at f57 --still build/lighting.png
./goose-shot celadon --at f57 --spp 16 --bounces 3 --denoise 0.9 --still build/cup.png
```

Ask a film for its parameters and adjust them without recompiling. Frames are zero-based. The first 24 frames of Orbit make one second.

```sh
./goose-shot celadon --params
./goose-shot celadon --size 1920x1080 --at f57 --crop 820,358,256,144 --still build/rim.png
./goose-shot bonbon --draft --stills build/contact --at f14,f19,f33
./goose-shot orbit --qa --qa-object 1 --qa-margin 12 --qa-strict
./goose-shot celadon --at f57 --set glaze=0.16 --export build/cup.glb
./goose-shot orbit --at f12 --size 1920x1080 --spp 1 --measure 5
./goose-shot orbit --range 0:23 --size 640x360 --stills build/frames --resume
./goose-shot movie orbit build/orbit.mp4 --size 640x360 --spp 4
```

Use `--draft` for a quick motion check at up to 320 pixels on the long side.
Use [`--preview`](docs/films.md#preview-indirect-lighting) to review indirect
lighting at full size. It shares light paths between nearby pixels and
can soften detail. [Watch the 1080p camera move](docs/gallery/celadon-preview.mp4)
for an example.
Use [`--crop X,Y,W,H`](docs/films.md#render-a-detail) to check a small
region with the full camera, lighting and grade.
Add [`--resume`](docs/films.md#resume-an-interrupted-sequence) from the
first run to keep verified frames when you restart or extend a sequence.

Only movie encoding requires FFmpeg. For the full film, `./goose-shot render orbit` writes `build/orbit.mp4`. Use `movie` to choose another output path, with `.mp4` for H.264 and `.mov` for ProRes. The launcher grants a film access to the current directory and permission to start rendering workers. Run trusted films from your project directory. For other sources use [`./goose-shot sandbox`](docs/sandbox.md), which runs the WebAssembly film in an empty directory without network, workers or access to your files.

To inspect your own GLB, glTF or OBJ, use [`--fit`](docs/interchange.md#frame-an-imported-model)
to frame it and `--pass normal` to see the surfaces independently of the lights.
For an animated glTF, add `--clip 0` to sample its first animation.
To take motion into another 3D tool, [export a transform animation](docs/interchange.md#export-a-transform-animation)
or [download the falling dominoes](docs/gallery/cascade.glb).
To [read the surface under a pixel](docs/films.md#read-picks-and-bounds-as-json-lines)
or follow projected bounds across frames, add `--json` to a pick or scout.

```sh
./goose-shot cascade --export-animation build/dominoes.glb
./goose-shot cascade --input build/dominoes.glb --clip 0 --at f40 --still build/dominoes.png
./goose-shot orbit --input model.glb --fit --pass normal --at f12 --still build/model.png
./goose-shot orbit --size 97x65 --at f0,0.5s,f32 --pick 48,32 --json
```

## Work with an agent

Choose from 19 [runnable recipes](docs/recipes.md) or [search the local
API](docs/catalog.md) for signatures, defaults and usage sites. Both
commands only need Python 3. For an agent working from a brief, start
with the [Goose Shot skill](skills/goose-shot/SKILL.md). Connect a trusted
project to a [local MCP client](docs/mcp.md) or
[try a visibility check in your browser](https://mewhhaha.github.io/goose-shot/agents.html).

```sh
./goose-shot probe --strict --json
./goose-shot recipes raise hand
./goose-shot catalog area light
./goose-shot catalog Material.roughness
./goose-shot catalog sim::cloth --kind fn --json
```

## Animate a character

[Try Postmark in the browser](https://mewhhaha.github.io/goose-shot/postmark.html).
Compare **Yield** and **Resist** at frame 86. With the same load and hit,
the red panda’s wrist sits about 21 cm above the chest in the first take
and 39 cm in the stronger one. The [Goose film](docs/postmark.md) uses a
28-joint rig to keep each planted foot still while the upper body recoils.
Choose **Save GLB** for a three-second animation with your settings or
copy the command below the preview to rebuild it locally.

To build your own character, [start with a height or limb lengths](docs/body.md)
and [generate initial skin weights](docs/body_weights.md) from an A- or
T-pose. You can [attach weighted clothing](docs/rigging.md#animate-weighted-surfaces-and-rigid-props)
and rigid accessories to the same skeleton.
For a closer look at muscle effort, [Catch](docs/catch.md) shows the biceps
and triceps lifting and braking a weight. Compare contact at frame 60,
the dip at 71 and recovery at 90.

```sh
./goose-shot recipes pose-biped
./goose-shot catalog weights::biped
./goose-shot recipes catch-impact
./goose-shot rig/catch --draft --at f60,f71,f90 --atlas build/recovery.png --columns 3 --jobs 1
```

[Try Footfall in the browser](https://mewhhaha.github.io/goose-shot/footfall.html).
Step through a gallop, compare paw and hoof contacts with
[recorded strides](docs/run_measurements.md) and save your own animated GLB.
The [film](docs/footfall.md) fits a dog, a cat and a horse to one
[25-joint skeleton](docs/quad.md). Start from their measurements, fit
[skin weights](docs/quad_weights.md), [change gait](docs/gait.md) or
[gallop on either lead](docs/gallop.md).
The same feet stay pinned when the shoulders take a hit. In the
[Godot project](https://mewhhaha.github.io/goose-shot/gallery/footfall-godot.zip),
press **1**, **2** or **3** to switch animals and **G** to gallop.

| Dog | Cat | Horse |
| --- | --- | --- |
| [![Dog on a trail](docs/gallery/footfall-dog.png)](docs/footfall.md) | [![Tabby walking](docs/gallery/footfall-cat.png)](docs/footfall.md) | [![Horse trotting](docs/gallery/footfall-horse.png)](docs/footfall.md) |

```sh
./goose-shot recipes animate-quadruped
./goose-shot rig/footfall --set animal=2 --set stage=0 --export-animation build/horse.glb
./goose-shot rig/footfall --set animal=2 --set gait=3 --set stage=0 --export-animation build/gallop.glb
python3 tests/run_export.py horse build/gallop.glb
```

[See the character tools added in 0.3.0](docs/game_features.md#character-animation-in-030).

## Take a scene into a game

Search [the procedural prop library](docs/library.md) with
`./goose-shot library plant --json`. Combine a cairn, lantern and succulent
in Goose or build the set with `./goose-shot assets library-assets.json`.

[Rotate the Wayfinder shield](https://mewhhaha.github.io/goose-shot/#game-assets)
in your browser or try one of these Godot projects. Unzip the download,
open `project.godot` with Godot 4.7.2 stable and press **F5**.

| [Cascade](docs/cascade.md) | [Postmark](docs/postmark.md) | [Alder Ford](docs/valley.md) |
| --- | --- | --- |
| [![A row of porcelain dominoes](docs/gallery/cascade-game.png)](docs/cascade.md) | [![A courier in a teal cap](docs/gallery/postmark-game.png)](docs/postmark.md) | [![A trail leading across the stream](docs/gallery/alder-ford-game.png)](docs/valley.md) |
| [Push the first domino ↓](https://mewhhaha.github.io/goose-shot/gallery/cascade-godot.zip) | [Play a character animation ↓](https://mewhhaha.github.io/goose-shot/gallery/postmark-godot.zip) | [Walk through the valley ↓](https://mewhhaha.github.io/goose-shot/gallery/alder-ford-godot.zip) |

To see what changes after a rebuild, make the first domino fall faster.
Run these commands after setup. In Cascade, press **Space** for live
physics, then **M** and **Space** for the stronger push in the baked clip.

```sh
python3 scripts/cascade_game.py --push 0.82
godot --path build/cascade-game
```

The [game pipeline guide](docs/game_pipeline.md) connects modeling,
animation, simulation, shading and engine export. Compare
[a sculpted sleeve with one made from edge loops](docs/pinna.md),
[look under the skin of a moving arm](docs/gesture.md) or
[follow a splash from Blender to Godot](docs/breakwater.md).
For a batch of assets, run `./goose-shot assets game-assets.json`
twice. The [incremental builder](docs/assets.md) skips unchanged outputs.

## Performance

On two scenes with one point light and hard shadows, Goose Shot
[rendered shaded frames](bench/results/78ef118.md#direct-lighting) **12.18× to 18.29× faster**
than Bloodshot’s Linux CPU renderer at 1920 × 1080 after warm-up.
All 40 launch pairs cleared 10× after warm-up. With setup included,
seven of eight cases reached 10× by median time. Skyline at one sample
per pixel on four CPUs reached 9.07× on the first frame.

[Compare workloads in the browser](https://mewhhaha.github.io/goose-shot/#performance)
or see the medians below. Each row covers 15 warm frames over five
launches per engine on an AMD EPYC 9V74.

| Scene | CPUs | Samples per pixel | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| Pottery | 1 | 1 | 1,354.24 ms | 77.74 ms | 17.42× |
| Pottery | 1 | 4 | 5,440.82 ms | 297.56 ms | 18.29× |
| Pottery | 4 | 1 | 445.95 ms | 31.62 ms | 14.11× |
| Pottery | 4 | 4 | 1,649.03 ms | 102.12 ms | 16.15× |
| Skyline | 1 | 1 | 1,710.64 ms | 130.28 ms | 13.13× |
| Skyline | 1 | 4 | 6,642.21 ms | 443.75 ms | 14.97× |
| Skyline | 4 | 1 | 528.13 ms | 43.36 ms | 12.18× |
| Skyline | 4 | 4 | 1,884.30 ms | 132.24 ms | 14.25× |

Goose Shot rasterizes primary visibility. On flat, rough, untextured
surfaces it can interpolate smooth lighting. It resolves shadow edges at
each sample. With [interpolation disabled](bench/results/78ef118.md#per-sample-shading-at-1080p),
seven of eight warm cases reached 10×. The lowest ratio was 9.37×
on Skyline at one sample per pixel with four CPUs.
The engines use different subpixel patterns. At four samples, the 1080p
linear images agreed to 56.32 dB PSNR on Pottery and 51.00 dB on Skyline.

In the earlier [4K test on four CPUs](bench/results/3cd92af.md#4k-on-four-cpus), all four
shaded cases reached 10× with setup included. First-frame speedups ranged
from 12.28× to 16.71× and warm speedups from 15.47× to 19.79×. The depth
passes differed on one hit out of 8,294,400 pixels in Pottery and none
in Skyline.

Small images fall short of those speedups. The [320 × 180 tests](bench/results/122a022.md#preview-setup)
show the effect of optimizing scene setup. At that size Skyline missed
the color tolerance at one sample per pixel and passed at four.
A [check with matched sample positions](bench/bloodshot/center.md)
raised one-sample agreement from 32.58 to 56.46 dB. The speed tests
use the usual sample positions of each engine.

In the [build benchmark](bench/results/78ef118.md#build-and-delivery),
Goose Shot built Pottery in 1.243 seconds with an empty compiler cache,
0.059 seconds with no change and 1.023 seconds after changing roughness.
On three unchanged game films, enabling the
[Wasm cache](bench/results/78ef118.md#launching-game-films) sped up
`--info` launches by 6.83× to 8.65×. Both modes reused the native executable.

The [Celadon film test](bench/results/78ef118.md#camera-move) includes process
launch, two area lights, four samples per pixel, five bounces, denoising
and writing finished PNGs. Full shading traces independent light paths.
The optional [`--preview` preset](docs/films.md#preview-indirect-lighting)
shares paths between similar pixels, which can soften shadows and reflections.

| 1080p delivery | Bloodshot | Full shading | Preview | Full vs Bloodshot | Preview vs Bloodshot |
| --- | ---: | ---: | ---: | ---: | ---: |
| Frame 57 | 13.768 s | 6.116 s | 1.141 s | 2.25× | 12.07× |
| Eight frames | 88.760 s | 50.824 s | 7.822 s | 1.75× | 11.35× |

At 640 × 360 the sequence reached 1.80× in full shading and 8.13×
in preview. [Compare the images](bench/results/78ef118.md#image-checks)
and see how closely each mode followed the 48-sample reference during the move.

## Write a film

Start with a working example. The `new` command copies Orbit by default. Give it a different example name to use that film instead. It creates parent directories, adjusts the library import and leaves existing files alone.

```sh
./goose-shot new films/desk.goose kinetic
./goose-shot films/desk.goose --at f27 --still build/desk.png
```

For a smaller film, save this as `examples/pearl.goose`, then run `./goose-shot examples/pearl.goose --at f24 --still build/pearl.png`.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var pearl = Mesh {};
    sphere(pearl, 0.75, 3);
    instance(s, add_mesh(s, pearl), Transform {}, Material {
        albedo: v(0.06, 0.42, 0.57), roughness: 0.24
    });
    let x = -2.0 + 4.0 * progress(f);
    point_light(s, v(x, 2, 3), v(45, 40, 35));
    s.camera = orbit(float3_0, 3.5, 0, 0.3, 35);
}

fn main() {
    film(Film { title: "Pearl", frames: 48, fps: 24 }, draw);
}
```

`./goose-shot build orbit` writes `build/orbit.wasm` and `build/orbit`. To use the executable directly, pass the runtime permissions before the separator and film options after it.

```sh
build/orbit --allow-files . --allow-fork -- --at f12 --size 1920x1080 --still build/orbit.exr
```

By default wtime targets the build machine's CPU. For a film you can copy
to another Linux x86-64-v2 or newer machine, use
[`SHOT_CPU=generic`](docs/films.md#build-for-another-cpu).

```sh
SHOT_CPU=generic ./goose-shot build orbit
```

## Explore the examples

[![Frames from all twelve films, in reel order](docs/gallery/reel.png)](docs/gallery/reel.mp4)

[Watch the reel](docs/gallery/reel.mp4) or run `./scripts/reel --draft` to
render the same 384 frames at preview quality. The [edit list](docs/gallery/README.md#motion)
gives the exact frame ranges for each shot.

| Film | Frame | What to look at |
| --- | --- | --- |
| [Orbit](examples/orbit.goose) | 12 | A rotating torus, a sphere and a point light |
| [Celadon](examples/celadon.goose) | 57 | The Bloodshot cup study, a lathed profile, glaze and a moving lens |
| [Kinetic](examples/kinetic.goose) | 27 | Inverse kinematics, a skinned cable and a luminous lens |
| [Silk](examples/silk.goose) | 31 | Cloth draping over a sphere, with a controllable breeze |
| [Estuary](examples/estuary.goose) | 38 | A carved sculpture made with signed distance fields |
| [Endgame](examples/endgame.goose) | 29 | Marble and wood on a chessboard, [studio or sunlight](docs/films.md#light-a-scene-with-the-sun) |
| [Tide](examples/tide.goose) | 0 | Paper lanterns reflected in a simulated water surface |
| [Cascade](examples/cascade.goose) | 40 | One impulse felling a row of porcelain dominoes |
| [Puff](examples/puff.goose) | 21 | A chick with thousands of animated strands and a combed crest |
| [Bonbon](examples/bonbon.goose) | 19 | A striped soft body squashing against a plinth |
| [Jade](examples/jade.goose) | 46 | A fractured stone exposing its gold interior |
| [Ember](examples/ember.goose) | 36 | A windblown tree in a ceramic pot |

## Guides

- [Agent workflow index](docs/agent_features.md), [machine-readable diagnostics](docs/diagnostics.md), [rendered visibility](docs/visibility.md), [image comparison](docs/compare.md) and [art direction](docs/direction.md)
- [Game pipeline and sample projects](docs/game_pipeline.md), [key poses in JSON](docs/poses.md), [animation review](docs/motion.md), [steps from a film](docs/footage.md), [character actions](docs/actions.md), [materials](docs/channel_bake.md), [shaders](docs/shader.md) and [engine checks](docs/engine_checks.md)
- [Port a 3D shot from Bloodshot with Celadon](docs/from-bloodshot.md)
- [Breakwater cutscene from Blender to Godot](docs/breakwater.md), [vertex animation textures](docs/vat.md), [impact spray and foam](docs/splash.md)
- [Film controls, cameras and rendering](docs/films.md), [glTF cameras and lighting](docs/cutscene.md), [framing and continuity checks](docs/qa.md)
- [Modeling and sculpting](docs/modeling.md), [edge bevels](docs/bevel.md), [digital clay](docs/clay.md), [guided retopology](docs/retopo.md), [editable polygons and edge loops](docs/cage.md), [organic cage edits](docs/cage_shape.md), [Catmull–Clark](docs/subdivision.md), [rigging](docs/rigging.md), [hair and fur](docs/groom.md), [foliage](docs/foliage.md), [tree species](docs/species.md), [grass and reeds](docs/grass.md), [wind](docs/wind.md)
- [Terrain fields and seamless tiles](docs/terrain.md), [streaming in Godot](docs/chunks.md), [playable Alder Ford](docs/valley.md), [erosion](docs/erosion.md), [roads and streams](docs/corridor.md), [biome masks](docs/biome.md), [rocks](docs/rock.md), [surface scatter](docs/scatter.md), [vegetation rules](docs/ecology.md)
- [Cloth and particles](docs/simulation.md), [rigid bodies](docs/rigid.md), [soft bodies](docs/soft.md), [fracture](docs/fracture.md), [water](docs/water.md)
- [Team shield in Godot](docs/wayfinder.md), [material variants](docs/variants.md), [paint wear](docs/wear.md), [sculpted normal maps](docs/normal_bake.md)
- [Projected decals](docs/decals.md), [footprints and skid marks](docs/marks.md)
- [Textures and environments](docs/textures.md), [daylight and haze](docs/daylight.md), [UV island packing](docs/unwrap.md), [texture baking](docs/bake_texture.md), [grading](docs/grade.md), [image formats](docs/images.md), [multilayer EXR and Cryptomatte](docs/layers.md)
- [GLB, glTF and OBJ interchange](docs/interchange.md), [mesh LODs](docs/lod.md), [asset budgets](docs/budgets.md), [incremental builds](docs/assets.md), [sprite atlases](docs/sprites.md), [impostors](docs/impostors.md)
- [Reproducing the CPU and build benchmarks](bench/README.md), [optional OpenGL preview](docs/gpu_preview.md)
- [Previewing and publishing the GitHub Pages site](docs/site/README.md), [packaging a release](docs/release.md)

## Checking a change

Run `./goose-shot test` with Python 3 installed. The test runner builds and executes the Goose suites under wtime, validates frame zero of every example and exercises the film CLI. With FFmpeg and ffprobe present it also checks a short video. Use `./goose-shot test --full` to validate all 3,453 frames across 58 example films and compile and run the Goose examples in the guides. Run `SHOT_DEBUG=1 ./goose-shot test` to enable Goose's extra runtime checks. The benchmark reference is optional and has [additional build dependencies](bench/bloodshot/README.md).

With Node.js installed, the full suite also rebuilds the browser solver
and compares its preview and downloaded animations against fresh native
exports. Run that check alone with `python3 tests/postmark_web.py`.

To test imported assets, follow the [engine setup](docs/engine_checks.md)
and run `python3 tests/engine/suite.py`. Add `--render` for graphical
checks or `--only cascade postmark` to test two games.

## Scope

The standalone CPU renderer supports point, area
and directional lights, GGX reflection, clearcoat, ideal and [rough refraction](docs/frost.md), indirect
light, motion blur and depth of field. The [optional OpenGL preview](docs/gpu_preview.md)
handles one point light and reports CPU fallback for unsupported scenes.

Use `--export` for a single pose and `--export-animation` for
[transform tracks](docs/interchange.md#export-a-transform-animation).
Use [`rig::attach`](docs/rigging.md#animate-weighted-surfaces-and-rigid-props)
to export skinned surfaces and rigid parts in the same animation.
For editable characters, [`save_rig`](docs/interchange.md#export-an-editable-rig)
writes a skinned mesh and [`save_morphs`](docs/interchange.md#export-editable-shapes)
writes shape targets and weights. [Material exchange](docs/interchange.md#material-textures)
includes two UV sets, alpha masks, clearcoat and transmission. Support
for glTF extensions such as [variants](docs/variants.md) and
[animated material properties](docs/material_keys.md) varies by engine.

[Vertex animation textures](docs/vat.md), [live physics](docs/rigid.md#collision-shapes-in-game-engines),
[custom shaders](docs/shader_godot.md) and [editable decals](docs/decal_delivery.md)
use extra data and [Godot adapters](engine/godot). A standard GLB viewer
can show the base asset without those behaviors.

Bloodshot’s GPU backends, full OpenPBR material set, 2D editor and audio
tools are outside this release.

## Inspirations

- [Bloodshot](https://github.com/anomalyco/bloodshot) gave Goose Shot its
  code-first workflow and the Celadon cup study. It is also the renderer
  in our [benchmarks](bench/README.md).
- [Bloodlathe](https://github.com/Sstobo/bloodlathe) turns drawings of a
  character into a model. It inspired [`carve`](docs/carve.md), which is our
  own implementation in Goose.
- [Blender](https://www.blender.org) is where the [Breakwater](docs/breakwater.md)
  camera move starts. Our [engine checks](docs/engine_checks.md) also import
  models, rigs and render layers into it to test them.

[MIT license](LICENSE) · [Attribution](NOTICE)
