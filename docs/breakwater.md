# Breakwater, a two-second cutscene

[Watch the shot](breakwater/breakwater.mp4) · [Goose film](../examples/game/breakwater.goose) · [Blender rig](../examples/game/breakwater_rig.py) · [Godot player](../examples/game/breakwater/breakwater.gd)

Follow a lifebuoy from the air to the water. A moving Blender camera and three lights frame the same action in Goose Shot and Godot. One clock drives the flexing tube, handline, waves, foam and 144 droplets.

| | Frame 0 | Frame 17 | Frame 48 |
| --- | --- | --- | --- |
| Goose Shot | ![Lifebuoy aloft](breakwater/goose-0.png) | ![Droplets over a flexing ring](breakwater/goose-17.png) | ![Ring floating by the pier](breakwater/goose-48.png) |
| Godot | ![Baked ring in flight](breakwater/godot-0.png) | ![Spray, foam and vertex motion playing in Godot](breakwater/godot-17.png) | ![Last pose in Godot](breakwater/godot-48.png) |

## Run the shot

After `./goose-shot setup`, run these commands from the checkout root. The [included GLB](../examples/game/breakwater.glb) supplies the animated dolly, lights and pier, so you can render or build the game without installing Blender.

```sh
./goose-shot examples/game/breakwater.goose --at f0,f14,f17,f48 --spp 12 --stills build/frames
./goose-shot movie examples/game/breakwater.goose build/breakwater.mp4 --size 640x360 --spp 8
python3 scripts/breakwater_game.py --zip build/breakwater.zip
godot --path build/rescue/game
```

The movie command needs FFmpeg. The [project builder](../scripts/breakwater_game.py) uses the pinned Goose tools and Python. Omit `--zip` for local work. For a teammate, send the ZIP and open its `project.godot` in Godot 4.7.2. The ZIP contains the player, shader, baked assets and license.

| Compression at frame 14 | Scrubbing in Godot |
| --- | --- |
| ![Ring squashed on the water](breakwater/goose-14.png) | ![Breakwater timeline paused at frame 17](breakwater/godot-controls.png) |

Press **Space** to pause or replay. Drag the slider or use **Left** and **Right** to step one frame at a time. **Home** and **End** jump to the first and last poses. The 49 keys run from 0 to 2 seconds inclusive at 24 fps. The movie holds the last key for one frame.

## Change the camera or the impact

The [Blender script](../examples/game/breakwater_rig.py) builds the pier and keys the `Dolly` camera and the blue `Wake` point light. Edit the eye and target tuples to change the move. Keep clip 0, the camera name and the root-level light named `Wake`. Regenerate a scratch GLB and pass it to the game builder.

```sh
mkdir -p build/rescue
blender -b --factory-startup --python-exit-code 1 --python examples/game/breakwater_rig.py -- build/rescue/rig.glb
python3 scripts/breakwater_game.py --rig build/rescue/rig.glb
```

For the film, point `RIG` in the [Goose scene](../studies/breakwater.goose) at the same file. Each draw first samples clip 0 with `load_scene_at`, calls [`cutscene::activate`](cutscene.md) on the camera node with lights enabled, then adds the moving surfaces. Using the CLI's `--input` here would replace the film geometry.

At frame 12 the ring reaches the water. Eight impulses around its footprint excite an 85 × 85 [wave grid](water.md) and each launches 18 [spray candidates](splash.md). Droplets leave foam where they land. The tube follows a prescribed fall and damped bend. Its cross section widens from 226 mm to 321 mm by frame 14. The water receives timed impulses, with no fluid forces fed back into the ring. Try `--set spray=0` on the film to keep the waves and remove the foam and droplets. Change `--set seed=42` to vary their distribution. To change the baked clip too, edit the shared defaults in the scene.

## What the engine reads

[The baker](../bench/breakwater.goose) samples the shot once in frame order. The player pauses Godot's imported animation and seeks it and the [vertex animation textures](vat.md) to the same time. It interpolates between poses and clamps outside the clip. Each mesh already uses shot coordinates.

| File in `build/rescue/game/` | Payload | Reference bytes |
| --- | --- | ---: |
| `harbor.glb` | Pier, camera, lights and transform tracks for 144 instances of one droplet mesh | 594,472 |
| `tube.gsvat` | 1,701 orange tube vertices | 2,726,240 |
| `canvas.gsvat` | 1,797 vertices for four straps and a handline | 2,877,152 |
| `sea.gsvat` | 7,225 wave vertices | 11,659,568 |
| `foam.r8` | One unsigned mask byte per sea animation texel | 356,352 |

Droplet IDs give each particle a permanent node. Inactive slots sit below the opaque water. The keys immediately before launch and after landing continue the droplet’s horizontal motion so interpolation cannot pull it back toward its source. The height of the transition into the water is an approximation at 24 fps. The regular film draws only airborne particles. The GLB and VAT payloads use the same coordinate system and frame times. Keep all five files together and readable as raw files when embedding the player in a game.

The optional mask uses linear weights, stored as `round(255 × weight)` at byte `frame × 7225 + vertex`, then zero-padded to the sea texture's width times height. The [shader](../engine/godot/goose_vat.gdshader) interpolates two mask samples and blends albedo and roughness. The default `mask_color.a` is zero so earlier VAT clips need no extra file. The VAT format itself is unchanged.

Godot Compatibility uses a studio exposure. The player divides the imported photometric values by 683, scales the sun by 0.28 and the point lights by 0.085, and enables shadows on the sun. The two renderers share the shot and motion. Their lighting, material and shadow models differ.

## Composite the impact in Blender

The project builder also writes `build/rescue/impact.exr` with [Combined, Depth and two Cryptomatte pairs per ID type](layers.md). This uses four samples per pixel and preserves scene-linear highlights. Render the same plate directly or choose a nearby frame with airborne droplets. The compositor preset needs the `Spray` matte.

```sh
./goose-shot examples/game/breakwater.goose --at f17 --layers beauty,depth,object,material --matte-pairs 2 --spp 4 --still build/impact.exr
blender -b --factory-startup --python-exit-code 1 --python tests/engine/layers_blender.py -- breakwater build/impact.exr build/compositor
```

| Lifebuoy object | Spray object | Haze from depth |
| --- | --- | --- |
| ![Both fabrics and the tube share a matte](breakwater/buoy.png) | ![Airborne droplets](breakwater/spray.png) | ![Depth haze behind the ring](breakwater/haze.png) |

| Original plate | Warm spray and distant haze |
| --- | --- |
| ![Combined from the multilayer EXR](breakwater/original.png) | ![Blender compositor result](breakwater/fog.png) |

The [compositor](../tests/engine/layers_blender.py) adds linear RGB (0.95, 0.30, 0.07) weighted by `Spray`. Haze mixes toward (0.23, 0.44, 0.61) by `clamp((Depth − 3.2) × 0.48, 0, 1)`. The `Lifebuoy` object matte includes the tube and straps. For the straps and handline alone, select the `Canvas` material. All 12,730 fully covered ring pixels stayed unchanged. Another 490 pixels contained both spray and part of the ring.

## Reproduce the checks

The [engine test](../tests/engine/breakwater.py) regenerates the source in Blender, runs the Goose baker, validates the GLBs, checks the EXR through Blender's compositor, unpacks the game ZIP and runs Godot. The optional second command captures actual shader output. On a desktop you can omit `xvfb-run -a`. Set `BLENDER` and `GODOT` to override the executables.

```sh
npm install --prefix build/engine --ignore-scripts --no-save --no-audit --no-fund gltf-validator@2.0.0-dev.3.10
python3 tests/engine/breakwater.py
LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a python3 tests/engine/breakwater.py --render
```

* Blender 4.3.2 and Goose Shot agreed within 0.000002 on camera position, direction, animated light position and the origin's normalized projection with axial depth at all 49 keys. The included, regenerated and game GLBs each passed Khronos validation with zero errors and zero warnings.
* A direct seek to frame 17 produced the same EXR bytes as baking the sequence. Blender's ring, canvas and spray selections matched the stored coverage at every pixel.
* At one eighth of a frame before the first airborne key and after the last, all 144 Godot spray paths followed the horizontal launch and landing velocities within 0.000001 m. At 24 fps the timeline and slider showed the current frame during playback.
* In Godot 4.7.2 Compatibility with Mesa 25.0.7 llvmpipe software rendering, sampled camera, lamp and vertex vectors agreed with Goose within 0.000001. Returning to frame 17 after the end restored the entire image. Disabling foam and then hiding spray isolated 3,705 pixels brightened by foam and 2,600 by droplets in the 512 × 288 capture.
