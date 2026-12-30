# Port a 3D shot from Bloodshot

The [Bloodshot study](https://github.com/anomalyco/bloodshot/blob/c5612c0df46951f28f5bdbe543177db1345400e1/src/examples/flagship/celadon.blood)
and its [Goose port](../examples/celadon.goose) follow the rim of the same
ceramic vessel for two seconds. Use them side by side to translate a film.
The source languages and runtime APIs differ. Goose Shot accepts Goose files
and [mesh assets with optional transform, morph and skin animation](interchange.md).

## Start with Celadon

From the repository root, copy the working port and inspect its controls.

```sh
./goose-shot setup
./goose-shot new films/cup.goose celadon
./goose-shot films/cup.goose --params
./goose-shot films/cup.goose --at f57 --scout
./goose-shot films/cup.goose --at f57 --size 640x360 --spp 8 --bounces 2 \
    --set key_width=4.8 --set glaze=0.4 --denoise 0.9 --still build/soft.png
```

Celadon has 120 frames at 60 fps. Frame 57 is 0.95 seconds into the shot.
The camera rise starts at 220 milliseconds by default. Move it earlier with
`--set lift=100`. A wider key spreads the same power over a larger panel,
softening the shadow. The `glaze` control changes the top coat's roughness.

## Translate the scene

| In the Bloodshot example | In Goose Shot |
| --- | --- |
| `Painter.draw` and `stage.scene3d` | `fn draw(s: Scene&, f: Frame)` builds a fresh pose. Pass it to `film(Film { ... }, draw)` in `main`. |
| `Sample.t_ns` | `f.time` is in seconds, including the shutter offset. `f.number` is the zero-based frame number. |
| `FilmParams` | Add a bounded `Param` to `Film.params`, then read `f.param("glaze")`. The control's units belong to the film. |
| `V3`, `Profile3D` | `v(x,y,z)` makes a `float3`. A profile point is a `float2` holding radius and height. |
| `Mesh3D.lathe`, `ring`, `cyclorama` | Start with `var m = Mesh {};` and pass the mesh as the first argument to each builder. |
| `Geometry3D.add` and `Scene3D.instance` | Reuse the ID returned by `add_mesh(s,m)` in `instance(s,id,transform,material)` within that pose. |
| `Transform3D.at` | `at(v(0,0.055,0))` translates the brass foot. For rotation and scale construct a `Transform`. |
| `Material3D.base_ior` | `Material.ior` sets the base index. The clearcoat uses fixed normal-incidence reflectance 0.04. |
| `Camera3D.photograph` | `photograph(eye,aim,focus,sensor_height,focal,stop)` uses the same scene units for all lengths. |
| `Scene3D.area_light` | `area_light(s,position,target,up,width,height,flux,true)` creates a rectangular emitter with the specified flux on each side. Omit both optional flags for a one-sided emitter. |
| `Scene3D.directional` | [`directional(s,direction,radius_deg,irradiance)`](films.md#light-a-scene-with-the-sun) uses the same incoming direction, angular radius and beam-normal irradiance. No panel mesh is needed. |
| `Trace3D` | `Film.render` holds the resolution, sample count, seed, bounces and workers. Set `s.environment` and `s.exposure` inside the draw function. |
| `begin_shutter` | `--shutter 180 --temporal 4` calls the draw function at four times over half a frame. Each time receives the full spatial sample count. |
| `CinemaGrade` | `Film.grade` selects the display curve, bloom, vignette and denoising. EXR preserves the ungraded linear plate. |

For a panorama with zero rotation in Bloodshot, use `--env-rotation 180`
in Goose Shot. This places the center of the image at +Z and the first
quarter at +X. Goose Shot's default center is −Z.

Bloodshot panels cast shadows by default. To reproduce that behavior,
set the last argument of `area_light` to `true`. For example,
`area_light(s,position,target,up,width,height,flux,true,true)` emits on
both sides and blocks other sources. Keep the final argument `false`
for a sky fill in front of a window.

Keep [animation](films.md) independent of which pose rendered last. For
expensive static meshes, [Estuary](../examples/estuary.goose) shows how
to retain a completed mesh and add it to each new scene. For dynamics,
[Silk](../examples/silk.goose) can seek backward and replay a fixed-step
cloth simulation.

## Check the pose before a full render

```sh
./goose-shot films/cup.goose --lint
./goose-shot films/cup.goose --qa --qa-object 0 --range 0:119
./goose-shot films/cup.goose --at f57 --pick 320,180
./goose-shot films/cup.goose --at f46,f57,f92 --pick 320,180 --json
./goose-shot films/cup.goose --at f57 --export build/cup.glb
```

The bowl is instance zero. [QA](qa.md) checks its projected bounds and
motion. The GLB captures the mesh and materials of one pose. A mesh export
does not include the camera animation or a simulation cache.

For a Bloodshot-style highlight check, use `--pick X,Y --json` at the
intended `--size`. Goose Shot writes one record per frame. On a hit,
`position + reflect_dir * d` gives a candidate light position at distance
`d` from the surface in scene units. Check for blockers in a preview.
The [inspection fields](films.md#read-picks-and-bounds-as-json-lines)
describe geometry and sampled materials. Per-light attribution is unavailable.
Add `--scout` to include the projected bounds of every instance.

## Render for review

Use the original lesson's five review times to see how the camera moves.
The output names retain the film's frame numbers.

```sh
./goose-shot films/cup.goose --stills build/cup-review --at f0,f46,f57,f92,f119 --spp 8
```

As in Bloodshot, `./goose-shot render celadon` encodes a full movie.
Here it writes `build/celadon.mp4` at the Goose film's preview settings.
Use `movie` to choose another destination.

The built-in defaults use a 640 × 360 preview and four samples. For
indirect lighting at this sample count, try
`--denoise 0.95 --denoise-range 0.3 --denoise-passes 3`.
[Compare the results](../bench/results/README.md#preview-quality) against
a 128-sample render.

The gallery uses the original study's 1920 × 1080 resolution, 48 spatial samples, five
bounces and seed 191. It takes a still at a single time. The two renderers
have different sampling, material, denoising and display transforms, so the
same settings produce different pixels.

```sh
./goose-shot films/cup.goose --at f57 --size 1920x1080 --spp 48 --bounces 5 \
    --seed 191 --jobs 4 --denoise 0.95 --still build/celadon.png
```

[![Green glazed cup at frame 57](gallery/celadon.png)](gallery/celadon.png)

Use `--measure 5` in place of `--still build/celadon.png` to time this
specific shot. The [paired CPU measurements](../bench/results/README.md)
use separate studies with one point light and a pinhole camera. Celadon
uses two area lights, depth of field and indirect reflections.

See [the end-to-end Celadon timings](../bench/results/98e2868.md#five-bounces-and-two-area-lights)
for both versions of this shot at four samples and five bounces.
