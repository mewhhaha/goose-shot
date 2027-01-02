# Directing a film

Run `./goose-shot list` to see every example. Each line is a film name
you can pass to the launcher. Use `orbit` for `examples/orbit.goose` or
`game/wayfinder` for `examples/game/wayfinder.goose`. Use a file path with
the `.goose` suffix for a film in your own project.

```sh
./goose-shot orbit --help
./goose-shot rig/postmark --info
./goose-shot game/wayfinder --at f5 --set glow=1 --still build/banner.png
```

Builds use the final part of the name, so `./goose-shot build game/wayfinder`
produces `build/wayfinder` and `build/wayfinder.wasm`. The launcher checks
the source, `src/`, `SHOT_CPU` and `SHOT_DEBUG` for top-level examples
that import only Shot. For nested examples, films with more imports and
explicit file paths, Goose checks dependencies on each run using its
incremental cache. This picks up edits even to modules imported by a
shared study.

The launcher keeps Goose's compiled Wasm cache in `build/.goosew/`
under the working directory. Delete that directory to reclaim space,
use `SHOT_WASM_CACHE=/path/to/cache` to move it, or set
`SHOT_WASM_CACHE=` to skip this cache. `scripts/build` uses it only
when a cache directory is specified. [Asset manifests](assets.md)
have separate dependency receipts and compiled films.

If the Wasm bytes, wtime compiler, flags and last executable
still match, `scripts/build` reuses that executable. Delete its `.aot`
sidecar and run `./goose-shot build FILM` to force a fresh native compilation.

## Isolate concurrent builds

Give each running job its own `SHOT_WORKER` name. For example, two films
named `scene.goose` can render concurrently from the same directory.

```sh
SHOT_WORKER=props ./goose-shot props/scene.goose --at f0 &
SHOT_WORKER=rig ./goose-shot rig/scene.goose --at f0 &
wait
```

Each job keeps its executable, Wasm, compiler cache and implicit still or
movie under `build/workers/NAME/`. The first still above is
`build/workers/props/scene.png`. A worker name can contain up to 96 letters,
digits, dots, dashes or underscores and must start with a letter, digit or
underscore. Use different names for simultaneous jobs. Choose separate
destinations for explicit paths such as `--still` and `--export`. These,
asset manifests and a manually set `SHOT_WASM_CACHE` keep their usual paths.
Working directories and runtime inputs stay the same.

## Build for another CPU

`SHOT_CPU=native` lets wtime select instructions for the local machine.
When sharing a film with other Linux users, pick a CPU level all the
target machines support. `generic` and `x86-64-v2` select the baseline.
`x86-64-v3` and `x86-64-v4` require [additional CPU features](https://github.com/mewhhaha/wtime/blob/v0.18.59/docs/wtime-aot/x64-abi.md#1-target-platform--isa-policy).

```sh
SHOT_CPU=generic ./goose-shot build orbit
cp build/orbit build/orbit-portable
build/orbit-portable --allow-files . --allow-fork -- --at f12 --still build/orbit.png
```

An executable built for an unsupported CPU exits with `Unsupported CPU ISA`.
Rebuild it with `SHOT_CPU=generic` for the widest compatibility.

Copy the executable and any assets your film reads. The executable contains
the wtime runtime. It can render without the compilers or the Wasm file.
Changing `SHOT_CPU` selects a new native build and leaves the Wasm code
unchanged. A later `./goose-shot orbit` uses the default target again
unless you export `SHOT_CPU` in your shell.

## Start a film

Browse [the film API](catalog.md) with `./goose-shot catalog`. Search for
a name such as `./goose-shot catalog photograph` to see its signature
and find a film that uses it.

```sh
./goose-shot new films/river.goose tide
./goose-shot films/river.goose --at f20 --size 480x270 --spp 2 --still build/river.png
```

Choose any name from `./goose-shot list` as the second argument or omit
it to start from Orbit. The copy keeps the title, parameters and defaults
of the example. Change them in `main` and edit the geometry, lights and
camera in `draw`.

```sh
./goose-shot new films/banner.goose game/wayfinder
./goose-shot films/banner.goose --info
```

This copies the Wayfinder film and rewrites its imports relative to
`films/`. It still uses this checkout's `src/` and `studies/` packages,
so edits to shared modules reach the copy too. By default only the film
source is copied. Runtime paths stay relative to your working directory,
including `examples/game/breakwater.glb` for Breakwater and the cues,
motion files or pose sheets for `rig/dialogue`, `rig/mannequin`,
`rig/mocap`, `rig/playbow` and `rig/postmark`. Both `rig/footfall` and
`rig/playbow` read `examples/rig/shorthair.jpg` for their coat texture.
Footfall also reads `examples/game/footfall/meadow.jpg` for the scenery.

To work from a separate project, run the launcher from that directory
and add `--with-assets` (Python 3). For example, set `SHOT` to the absolute
path of the launcher, then run

```sh
"$SHOT" new films/harbor.goose game/breakwater --with-assets
"$SHOT" films/harbor.goose --at f0 --still build/harbor.png
```

This creates `films/harbor.goose` and `examples/game/breakwater.glb` under
the current directory. Identical data is reused. A different file, a
symbolic link in the runtime path or an existing film stops creation.
Use plain `new` to keep custom inputs. With Python available, it reports
which files to copy if any are missing. `list --json` lists the required
inputs for each template.

## Choose the renderer

The launcher tries hardware for stills, sequences, atlases and movies.
The compiled film still runs on its own using the CPU. Use
`--preview-json` to check the renderer on each frame and see why a
particular feature needed the CPU. With a movie pipe the log goes to
standard error.

```sh
./goose-shot orbit --preview-json --at f4 --still build/orbit.png
./goose-shot orbit --cpu --at f4 --still build/reference.png
./goose-shot movie orbit build/loop.mp4 --gpu
```

`--cpu` skips the graphics driver. `--gpu` requires hardware. It fails
on a missing adapter, an unsupported effect or a failed draw. Use the
[GPU guide](gpu_preview.md) to choose an adapter or replay a frame in
a browser. Inspection and model export use the film directly.

## Review motion quickly

`--draft` caps the longer side at 320 pixels and preserves the aspect
ratio. It uses one sample per pixel and one bounce, so reflections and
indirect lighting will differ from a final render. Frame numbers, timing,
the scene and the grade stay the same. Explicit `--size`, `--spp` and
`--bounces` values take priority in either order.

```sh
./goose-shot bonbon --draft --stills build/contact --at f14,f19,f33
./goose-shot movie bonbon build/bounce.mp4 --draft
./goose-shot jade --draft --spp 4 --at f46 --still build/cuts.png
```

## Preview indirect lighting

For a lighting review at delivery resolution, `--preview` sets four
samples per pixel, five bounces and four denoising passes at strength
0.95 and range 0.65. The CPU shares shading across a 4×4 block.
WebGPU shades each hit separately. This works best on large surfaces
lit by panels. For a direct-light shot, the usual one-bounce renderer can
be faster. Compare the preview with the same shot at full shading rate.

```sh
./goose-shot celadon --cpu --preview --at f57 --size 1920x1080 --still build/lighting.png
./goose-shot celadon --cpu --preview --at f57 --size 1920x1080 --shade-block 1 --still build/full.png
```

Explicit options override the preset in either order. The size, shutter
and film grade stay as authored apart from the denoiser. Choose one of
`--draft` and `--preview`. Both work on movies and single frames.

At four samples and 4×4 shading the preset uses opposite pairs of lens
samples at 71% of the pupil radius. The four projected offsets balance
around the focus plane for a circular pupil. Shared paths visit different
parts of each panel as the representative pixel changes. For final shots
with defocused highlights, raise `--spp` to sample the whole aperture.
Changing the sample count or block size restores the usual sampling.
In Goose, opt in with `Render.balanced_preview`. Both `--info` and
`--measure` report whether the sampling pattern is active.

[`--filter-gloss`](gloss.md) reduces specular shimmer from distant roughness
and normal maps. This works independently of sample count and shading rate.

`--shade-block 2` and `--shade-block 4` group pixels into blocks up to 2×2
and 4×4 respectively. Each camera sample keeps its own coverage, depth and
lens projection. The renderer shifts the blocks across samples. Within
each block, a pixel can reuse a representative's lighting if the object
and material match, reciprocal depth differs by at most 2% and the face
normals agree within about 5.7°. Textured surfaces, transmission and
reflections with roughness below 0.12 keep individual light paths.

The preview traces fewer independent light paths. Shadows, highlights
and reflections can soften or show correlated noise. This also applies
to a raw beauty plate. The [display filter](grade.md) can reduce block
patterns on PNG, PPM and movies. The default `--shade-block 1` keeps
independent shading and the fast single-point-light path. Diagnostic
passes always use 1. In Goose, set `Render.shade_block`. Use `--exact` or
`Render { interpolate: false }` to disable both sharing and interpolation.

## Render a detail

Use `--crop X,Y,W,H` to check a surface or a reflection in the finished
shot. The first two numbers locate the upper-left pixel, starting from
zero. The last two give the width and height in pixels. The rectangle
must fit inside the image specified by `--size` or the film's defaults.

```sh
./goose-shot celadon --at f57 --size 1920x1080 --crop 820,358,256,144 \
    --spp 4 --bounces 5 --denoise 0.95 --still build/rim.png
./goose-shot orbit --size 3840x2160 --crop 1800,950,320,240 --pass depth --still build/depth.exr
```

The first command writes a 256 × 144 PNG. The camera, random samples,
light paths and display effects match those pixels in the full frame.
Cropping works with stills, sequences, movies and `--measure`. Cropped
EXR and PFM files contain just the linear rectangle with a local origin.
Inspection coordinates, camera fitting, `--info` and timing dimensions
still refer to the full frame. The JSON reports include `crop` when set.

The renderer skips strips above and below the region and limits shading
within it. It keeps complete shared-lighting blocks and reserves space for
neighboring samples used by denoising and bloom. Wide filters can reach
the whole frame. Scene preparation, projection, the output buffer and
the image size limit still use the full dimensions. Timing with
`--measure` covers the linear rectangle before any display filtering.

In Goose, `render(scene, settings, pixels, Window { 820,358,256,144 })`
returns a compact row-major array of linear RGB values. Check user-supplied
rectangles with `valid_window(area, settings.width, settings.height)`
before rendering. Omit the window to render the full frame.

## Check settings before rendering

```sh
./goose-shot orbit --info --draft
./goose-shot celadon --params --set glaze=0.16
```

`--info` reports the film title, length, frame rate and effective render
settings as JSON. `--params` lists the controls with their current values
and bounds. Put either flag anywhere in the command. The first example
reports 320 × 180, and the second shows a glaze value of 0.16.

Add `--json` to `--params` or `--lint` for [parameter bounds, effective
values, checked frames and structured errors](diagnostics.md).

The film validates the full command before printing settings, help or
the reader list. Invalid options return status 2 with no standard output.
A query can include output paths without writing files or creating
directories. It skips loading inputs and drawing the scene. Run other
inspections, timing and streaming separately.

## Select and inspect a pose

```sh
./goose-shot celadon --lint
./goose-shot orbit --qa --qa-object 1 --qa-margin 12 --qa-strict
./goose-shot celadon --range 12:20 --scout
./goose-shot celadon --at 0.95s --size 640x360 --pick 320,180
./goose-shot celadon --at f57 --set lift=200 --set key_x=-3.1 --still build/lift.png
```

`--lint` builds and checks geometry, material and camera data for every selected frame. `--scout` reports projected instance bounds and whether vertices fall outside the view. Clipping is normal for studio floors and backdrops. `--pick` traces the center ray for one pixel and prints the object, material, triangle, axial depth, shading normal and UV. Use these commands before committing to a long render.

For [framing and continuity checks](qa.md), `--qa` examines the selected poses without rendering. The example above follows object 1, the orange sphere, through every frame and checks a 12-pixel inset. It emits one JSON line per pose and a summary. With `--qa-strict`, any finding sets the exit status to 3.

### Read picks and bounds as JSON Lines

```sh
./goose-shot orbit --size 97x65 --at f0,0.5s,f32 --pick 48,32 --json
./goose-shot orbit --size 97x65 --at f12 --scout --pick 0,0 --json
```

The first command follows the center pixel at frames 0, 12 and 32. The
second writes three `scout` records in instance order, then one `pick`
record for the upper-left pixel. A miss looks like this.

```json
{"type":"pick","frame":12,"width":97,"height":65,"x":0,"y":0,"hit":false}
```

Each stdout line is a separate JSON object. Use `--pick`, `--scout` or
both with `--json`. Supply `--at` or `--range` to select poses. The default
is frame zero. Queries use the nominal frame time, the lens center and
zero-based pixel centers. Run rendering, shutter sampling, exports, lint,
QA and timing commands separately.

| Record | Fields |
| --- | --- |
| Scout | `object`, `mesh` and `material` are zero-based scene indices. `bounds` is `[[min_x,min_y],[max_x,max_y]]` in pixels. `depth_range` gives the nearest and farthest axial depths. Both use referenced vertices between the near and far planes. |
| Scout clipping | `clipped` means at least one referenced vertex lies outside the camera depth interval or the image. When all lie outside the depth interval, `behind` is true and both ranges are null. These bounds do not test occlusion. |
| Pick hit | `hit` is true. The same three indices identify the surface, and `triangle` indexes the posed world triangles. `position` is the world point. `front` reports a front-facing hit. |
| Surface coordinates | `face` is the zero-based triangle index in the object's own mesh. `weights` contains three barycentric weights in that face's original corner order, even on a mirrored instance. |
| Scale | `depth` measures along the camera axis. `distance` measures from the pixel’s ray origin. `units_per_pixel` gives the width of one pixel in scene units on a plane parallel to the image at this depth. |
| Directions | `geometric_normal` is the face normal oriented toward the eye. `normal` includes smooth shading and normal mapping. `view_dir` points back along the primary ray. `reflect_dir` points from the hit toward a mirror reflection. All are world-space unit vectors. |
| Texture and material | `uv` is the interpolated mesh UV. `texture_uv` includes the material transform before wrapping. `albedo` and `emission` are linear RGB. These colors and `roughness`, `metallic`, `clearcoat`, `coat_roughness` and `transmission` include map samples. The other factors are `ior` and `normal_scale`. |

To follow the same spot as a mesh bends, keep the picked face and weights.
For corners A, B and C, the local point in a new pose is
`A * weights.x + B * weights.y + C * weights.z`. Apply the instance
transform to get its world position. This works while the mesh keeps
the same face and corner order. The global `triangle` number can change
when another object enters the shot or a triangle collapses.
Use [`rig::sample_pin`](rigging.md#attach-a-badge-to-a-moving-surface)
to get both the position and orientation of an attachment.

### Inspect the lights at a pixel

```sh
./goose-shot celadon --size 640x360 --at f57 --pick 320,180 --lights --json
```

At the center of the cup, 52 of the first panel's 64 samples face the
surface and 50 reach it. The second panel has no eligible samples. Moving a
blocker cannot bring that light above the shading horizon.

Leave out `--json` for one text line per light. In JSON, `--lights` adds
a `lights` array to each pick. A miss or a scene without explicit lights
gives an empty array. Indices start at zero. Each entry has these fields.

| Fields | Meaning |
| --- | --- |
| `index`, `kind`, `slot` | Report order follows `s.lights` (`point`, `spot` or `panel`), then `s.suns` (`sun`). `slot` indexes the corresponding scene array. |
| `samples`, `tested`, `visible` | Total samples, samples facing both receiver and emitter, and how many of those reached the light. Shadow tests include camera-hidden meshes and panels with `cast_shadow` enabled. |
| `visibility`, `occluded`, `partially_occluded` | Visibility is `visible / tested`. When `tested` is zero it reads zero and both flags are false. Otherwise the flags mean all or some tested rays were blocked. |
| `rgb`, `unoccluded_rgb`, `luma`, `unoccluded_luma` | Direct scene-linear RGB and luminance with and without blockers. Highlights and distance affect each sample's brightness, so a half-visible light can lose more than half its energy. |
| `angle_from_reflect_deg`, `in_reflection` | Angle between `reflect_dir` and the light center, in degrees. The flag means the mirror ray reaches an emitting panel or a finite sun disk. Points and zero-radius suns have no visible extent. |

The probe uses the picked normal and sampled material. A point or
zero-radius sun takes one sample, or 64 in a scene with [blended
coverage](textures.md#blended-coverage) to estimate partial shadows.
Panels and finite suns always use 64 samples, keyed by pixel and `--seed`, independent of
`--spp` and `--bounces`. Very narrow highlights may need a render to judge.
The estimate excludes the sky, material emission, indirect paths, exposure
and grading. When the sensor and a lamp are inside [absorbing glass](frost.md#absorption-through-glass),
both the lamp-to-surface and surface-to-sensor paths attenuate the reported RGB.

### Animate a pose

A film defines `frames` and `fps`. The draw function receives a fresh `Scene` and a `Frame` with the zero-based frame number, time in seconds, frame rate, duration in frames and parameter table. Animate continuous motion with `f.time`. For stepped animation, use `f.number`. `progress(f)` runs from 0 to 1 inclusive.

```goose
let keys = [
    Key<float3> { time: 0.0, value: v(-2,1,1) },
    Key<float3> { time: 0.5, value: v(0,2,0), curve: Ease.Linear },
    Key<float3> { time: 1.0, value: v(3,1,0) }
];
let position = track(f.time,keys);
```

List keys in increasing seconds. Each key sets the outgoing easing. The hold, linear, smooth, in and out modes use `Ease.Hold`, `Ease.Linear`, `Ease.Smooth`, `Ease.In` and `Ease.Out`. For custom timing use `bezier(t,x1,y1,x2,y2)`. The helper solves the time coordinate of the cubic before evaluating its value.

## Fixed-scale isometric tiles

![Two isometric tiles with pine trees and a cabin](isometric.png)

Set `Camera.ortho_height` or `--ortho HEIGHT` to a positive vertical span
in world units. The horizontal span is `HEIGHT × width / height` and every
world unit spans `height / HEIGHT` pixels on either camera axis. The scale
is independent of depth. Zero restores the perspective default.

[The example](../examples/game/isometric.goose) aims down a cube diagonal
with Y up. Frame 0 contains both tiles. Frames 1 and 2 render the same
geometry one tile at a time, keeping the camera and tile origins fixed.

```sh
./goose-shot examples/game/isometric.goose --at f0 --still build/crossing.png
./goose-shot examples/game/isometric.goose --at f1,f2 --stills build/tiles --ortho 3.64
./goose-shot orbit --at f0 --size 160x96 --ortho 3 --pick 80,48 --json
```

With a span of 3 at 160×96, each pixel covers 1/32 of a unit. A crop keeps
this scale. Use `camera_origin(cam,x,y)` and `camera_ray(cam,x,y)` together.
Parallel rays start at different points on the plane through the eye and
travel along the camera axis. Both `distance` and `depth` in a pick measure
the distance from that plane. Geometry closer than `near` is clipped for
both projections.

Orthographic cameras ignore field of view, aperture, pupil shape and focus
during rendering. Keep valid lens settings for switching back to perspective.
Shutter blur and spatial antialiasing still work. With `--input`, `--fit`
adjusts the span for each pose. Omit it to preserve the scale across tiles.
For independent layers, use linear depth to choose the nearest covered
pixel when they overlap. Shadows cast onto another tile require both tiles
in the lighting scene. The [pixel comparison](../tests/orthographic_export.py)
uses albedo and depth at one sample to isolate projection from lighting.

## Frame the shot

Use [glTF cameras and punctual lights](cutscene.md) to import or export
the framing and direct light nodes. `Camera.aspect` optionally fixes the
gate ratio and `Camera.far` sets an upper clip distance. Zero defaults to
the viewport ratio and unlimited far depth respectively.

The world is right-handed with Y up. `Camera.fov` is vertical in degrees. The camera looks from `eye` to `aim`. `near` clips triangles against the image plane. `focus` is axial distance, and `aperture` is a lens radius. `photograph(eye, aim, focus, sensor_height, focal, stop)` computes the lens from a sensor and f-stop. Use the same length units for sensor height, focal length and scene coordinates. `orbit(aim, radius, yaw, rise, fov)` takes yaw in radians.

```sh
./goose-shot orbit --at f12 --aperture 0 --spp 4 --still build/sharp.png
./goose-shot orbit --at f12 --shutter 180 --temporal 6 --spp 4 --still build/moving.png
```

A positive shutter angle enables motion blur. Each temporal sample rebuilds the scene at the midpoint of a slice of the exposure, starting at the nominal frame time. Specifying just a positive angle selects four time samples. Specifying just a count above one uses a 180° shutter. An explicit `--shutter 0` gives one unshifted pose. With a positive angle and `--temporal 1`, the single pose is at the midpoint of the exposure. Spatial samples and temporal samples multiply. One spatial sample uses the center of the pixel and lens. Depth always uses the pixel center and lens center at each time.

Use the same shutter settings with `--lint` to validate every pose that
the render will sample. For example, `--at f12 --shutter 180 --temporal 4`
checks offsets of 1/16, 3/16, 5/16 and 7/16 of a frame after frame 12.
A validation error identifies the frame and the sample, counting from 1.

With these settings, `--export` and the text forms of `--pick` and
`--scout` use the first midpoint, 1/16 of a frame after frame 12. The
pose stays the same when you also request an image. This includes imported
animations and `--fit`. Use `--shutter 0` for the nominal pose. JSON
queries, QA and timings require a closed shutter.

### Keep a moving subject on a third

Use `move_camera` to translate along the camera's right, up and forward
axes with `truck`, `pedestal` and `dolly`. It then pans right, tilts up
and rolls clockwise. The angle fields use degrees. The lens, focus
distance and distance from eye to aim stay fixed. For an overhead shot
with the default up vector, screen right is world +X at the pole.

`pin_subject` slides the camera parallel to its sensor to place a world
point at normalized coordinates from the top left. The point can come
from a joint, a [surface attachment](rigging.md) or an animated position.
The function returns `false` and leaves the camera unchanged if the point
is behind the near plane or the requested framing cannot be represented.
`f.width` and `f.height` include size overrides and describe the whole
image even when rendering a crop.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    let p = v(1.5*trig::sin(f.time*2),0.7,0);
    var pearl = Mesh {};
    sphere(pearl,0.3,2);
    instance(s,add_mesh(s,pearl),at(p),Material { albedo: v(0.9,0.3,0.05) });
    var floor = Mesh {};
    plane(floor,25,25);
    instance(s,add_mesh(s,floor),Transform {},Material {});
    let base = Camera { eye: v(0,1.8,4), aim: v(0,0.7,0), focus: 4.15 };
    s.camera = move_camera(base,CameraMove { roll_deg: 6*progress(f) });
    assert(pin_subject(s.camera,p,f.width,f.height,1.0/3.0,0.5));
    point_light(s,v(2,5,3),rgb(95));
}

fn main() {
    film(Film { title: "Tracking", fps: 24, frames: 72 },draw);
}
```

### Shape out-of-focus highlights

A circular pupil is the default. To give background lights a seven-sided
outline, set `s.camera.blades = 7;` after calling `photograph` in `draw`.
Use `s.camera.blade_angle_deg = 15;` to turn the first vertex 15° from
camera right toward camera up. A blade count of 3 through 64 inscribes a
regular polygon in the aperture circle. Set it to 0 for a disk.

For vertical oval highlights, set `s.camera.anamorphic_squeeze = 2;` on
a circular pupil. This divides the pupil width by two. Values from 1 to 4
also work on polygons, after rotation. All shapes sample uniformly by
area and preserve the framing, focus plane and exposure. Use a positive
aperture and several spatial samples, such as `--spp 64`, to resolve the
shape in a still.

## Illuminate the scene

Colors are linear RGB. `point_light(s, position, intensity)` follows inverse-square falloff. `area_light(s, center, aim, up, width, height, flux)` is a one-sided rectangular emitter with total flux in each channel. Changing its dimensions changes the penumbra while preserving flux. Pass `true` after `flux` to emit the same power on the reverse side, as in [Celadon](../examples/celadon.goose). The panels contribute to reflections and lighting but stay invisible to the camera. Add emissive geometry for visible light fixtures.

The last two `area_light` arguments control emission and shadows independently.
Both default to `false`. A panel with `cast_shadow` enabled blocks direct
light, reflections and the environment on both faces. The camera can still
see through it. When layering lights, choose the behavior deliberately.

| Arguments after `flux` | Emission | Blocks other lights |
| --- | --- | --- |
| `false, false` | Front | No |
| `true, false` | Both faces | No |
| `false, true` | Front | Yes |
| `true, true` | Both faces | Yes |

### Light a scene with the sun

`directional(s, direction, radius_deg, irradiance)` casts light from
infinity. The direction points **from the sun toward the scene**. Its
length has no effect. Set the irradiance in linear RGB for a surface
perpendicular to the incoming rays. Moving that surface farther away
leaves its brightness unchanged.

Use a radius of 0 for parallel rays with sharp shadows. Earth's sun has
an angular radius of about 0.266°. A wider source softens shadow edges
and broadens reflections. The allowed range is 0° to 90°. The disk lights
the scene and appears in reflections. Camera misses show the environment,
so leave the solar disk out of the environment map if it already contributes
to indirect light.

The two [Endgame](../examples/endgame.goose) stills below have the same
light direction and power. Compare the rook's shadow and the highlights
on the king's gold trim.

| 0.266° radius | 12° radius |
| --- | --- |
| [![Narrow sun casting crisp shadows on the board](gallery/sun-0.266.png)](gallery/sun-0.266.png) | [![Wide sun casting soft shadows across the same board](gallery/sun-12.png)](gallery/sun-12.png) |

```sh
./goose-shot endgame --at f29 --set sunlight=4.5 --set sun_radius=12 \
    --aperture 0 --spp 48 --bounces 2 --denoise 0.95 --size 576x324 --still build/day.png
```

Set `sunlight=0` to restore the studio lighting.

### Choose a material and bounce count

`Material` exposes albedo, metallic, roughness, emission, IOR, clearcoat, coat roughness and transmission. Use `ior: 1.0` on a matte dielectric for pure diffuse reflection. Transmission defaults to ideal refraction with an air boundary and entry tint. Turn on [rough transmission](frost.md) to frost or etch the glass. Use consistent outward winding on closed volumes and allow enough bounces to leave them. Shadow rays treat geometry as opaque. Nested media and refractive caustics are unsupported.

At one bounce, the renderer counts visible emission and direct light from points, panels and suns. The environment is visible on a miss. Select two or more bounces for indirect illumination, reflected geometry and light from the environment. The path pass samples diffuse and visible GGX normals. It combines light and material samples with multiple importance sampling, then uses Russian roulette on long paths. Sharp surfaces also sample reflected panels and sun disks on the final bounce so a tiny highlight can be resolved without tracing another full path. Increase samples for small sources, glossy highlights and deep paths.

```sh
./goose-shot tide --at f0 --bounces 3 --spp 32 --denoise 0.9 --still build/tide.png
./goose-shot orbit --at f12 --export build/orbit.glb
./goose-shot orbit --input build/orbit.glb --at f12 --still build/imported.png
```

For motion, [export an animation](interchange.md#export-a-transform-animation)
with `./goose-shot orbit --export-animation build/orbit-motion.glb`.
Add `--range` or `--at` to choose keys. This captures object transforms
at each frame time and keeps the original meshes and materials. Use
`--animation-substeps 2` to sample `Frame.time` halfway between each pair
of selected keys without changing playback speed.

### Shape light with a hidden card

Set `Material { albedo: float3_0, camera_visible: false }` on a panel to
block light without putting the panel in the shot. For a bright strip
in a polished surface, give the panel `emission: rgb(5)` and render at
least two bounces. The panel remains geometry for shadow, reflection
and refraction rays. Emissive geometry contributes when a path hits it.
Use an area light for a source sampled directly at each surface.

All primary passes, including object IDs and depth, see through the
card. So do `--pick`, `--scout` and camera fitting. Other objects keep
their original instance and triangle numbers. Exported geometry includes
the panel. OBJ and glTF do not carry the camera visibility setting.

### Override material maps and the sky

Preview a [named material variant](variants.md) with `--variant NAME`. Export keeps the default and every mapping.

For external images, `--map 0=wood.png` modulates the first material. `--environment studio.hdr --env-rotation 45 --env-strength 1.3` sets a latitude-longitude background with a Y rotation in degrees. See the [texture guide](textures.md) for image conventions.

For a sequence, pass `--input`, `--map` and `--environment` on a single
command. The film reads those files once and [reuses the decoded data](../bench/results/inputs.md)
across frames and shutter samples. The CLI checks the decoded pixels once
and shares them read-only. Each pose still checks the image dimensions,
map indices and any pixels the film creates. The library functions
`load_scene` and `load_scene_at` give the scene its own copy of the pixels.
[Animated models](interchange.md#sample-a-transform-animation)
still follow film time. To change the input path on every frame, call
`load_scene` or `load_scene_at` inside your draw function.

## Resume an interrupted sequence

The local launcher allows up to 16 GiB of file writes per `--stills`
invocation across all frames. For larger jobs, use successive `--range`
values with the same directory and `--resume`. Single images keep the
runtime default of 256 MiB. The sandbox has its own output limit.

Start with a fresh directory and include `--resume` on the first run.
Repeat the same command after an interruption. You can also extend the
range or change the worker count.

```sh
./goose-shot orbit --stills build/frames --resume --range 0:11 --jobs 2
./goose-shot orbit --stills build/frames --resume --range 0:23 --jobs 4
```

In the second command, frames 0 through 11 print `reused` when their
checks pass. The film draws and validates each shutter pose again, then
skips lighting, grading and image encoding for matching frames. Missing
images render as usual. This works with PNG, PPM, EXR and PFM.

Each image has a small hidden receipt such as `.f000000.png.shot`.
It records checksums of the compiled film, render settings, evaluated
scene, decoded input pixels and finished image. The film needs read
access to its own executable, which the launcher grants by default.
Keep the receipts with their images. Use one writer per frame.

An untracked or damaged image stops the command before that image can
be overwritten. Move the affected image and its receipt aside to render
it again. Use another directory for a changed film, asset or grade.
The check covers only the requested frames. A normal `--stills` command
without `--resume` replaces its outputs and skips these checks.

To keep frames for an interrupted movie, give `movie` or `render` the
same pair of options. The frames are uncompressed display PPM files.
A minute of 1080p footage at 24 fps takes about 9 GB in this directory.

```sh
./goose-shot movie orbit build/loop.mp4 --size 640x360 --stills build/loop --resume
```

Restart with the same command after an interruption. FFmpeg starts
encoding at the beginning, and Goose Shot streams verified frames from
disk alongside newly rendered frames. A successful movie is published
only once. To encode a second copy, choose a different movie filename.
Use `--pipe --stills DIR --resume` for the same behavior with your own
encoder. You can also prepare frames ahead of time with `--stills DIR
--format ppm --resume`.

## Choose an output

Export a pose to a different file from its animated source. The compiled
film rejects a destination that refers to a file passed with `--input`,
`--map` or `--environment`, including a hard link. It checks each
`--stills` destination before rendering that frame. Keep output files
separate from any external images or buffers referenced inside a model.
Other existing stills and model exports can be replaced.

`--still FILE` defaults to frame zero. `--stills DIR` defaults to the whole film. `--range 10:19` includes both endpoints. For sparse review frames, use an increasing, comma-separated list such as `--at f0,0.5s,f32`. Use `--stills DIR`, [`--atlas FILE`](sprites.md), `--pipe` or a movie command for multiple frames. Sequence names have six digits and preserve original frame numbers. With `--stills`, select `--format png`, `ppm`, `exr` or `pfm`. For one `--still`, the extension selects the format. PNG and PPM carry display RGB by default. Add [`--transparent`](images.md#transparent-sprites) for RGBA PNGs. EXR and PFM hold linear floating-point values before grading. `--exposure` is a multiplier. See [grading](grade.md).

| Pass | Output |
| --- | --- |
| `beauty` | Shaded radiance |
| `albedo` | Base color after material texture lookup |
| `normal` | World-space shading normal after mapping, encoded from −1…1 to 0…1 |
| `geometric` | Camera-facing face normal, encoded from −1…1 to 0…1 |
| `position` | World-space intersection point. Use EXR or PFM for signed values |
| `roughness` | Material roughness after texture modulation |
| `metallic` | Metallic weight after texture modulation |
| `emission` | Emitted radiance before lighting |
| `depth` | Positive distance along the optical axis, zero on a miss. PNG and PPM show near as white, fading to black at `--depth-range` |
| `object` | A deterministic color per instance |
| `uv` | Fractional texture coordinates in red and green |

Use [`--layers all`](layers.md) for a multilayer OpenEXR with scene-linear beauty, center depth, signed normals, emission and sample-weighted Cryptomatte object and material IDs.

```sh
./goose-shot silk --at f31 --pass normal --still build/normals.png
./goose-shot estuary --at f38 --pass depth --still build/depth.exr
./goose-shot movie kinetic build/arm.mov --range 10:39 --spp 4
```

Run `./goose-shot render kinetic` for a full H.264 film at `build/kinetic.mp4`. The `movie` command accepts a custom output path and selects the encoder by extension. Both use the film's frame rate. The launcher streams binary PPM frames to FFmpeg while rendering. Odd dimensions get one pixel of padding for the encoder. Only the encoded file is staged on disk. A successful encode creates the requested file without replacing an existing movie. The renderer reports progress on standard error. Use `--quiet` to suppress frame timings.

H.264 MP4 and ProRes 422 HQ MOV use video-range YCbCr with Rec.709
primaries and matrix. The transfer tag follows the display pass. ACES
and sRGB beauty use the sRGB transfer, as does albedo. Linear beauty and
other diagnostic passes use the linear transfer. Both encoders start
with the same 8-bit display RGB as a PPM still. For scene-linear values
above white or below black, render an EXR or PFM sequence.

Use `--pipe` to feed other tools directly. It reserves standard output for the binary frames, so send any messages from your draw function to standard error. For example, to create a WebM with VP9 at Orbit's 24 fps, run

```sh
./goose-shot orbit --range 0:23 --pipe | \
    ffmpeg -f image2pipe -framerate 24 -vcodec ppm -i pipe:0 -an -c:v libvpx-vp9 build/orbit.webm
```

## Measure a pose

Every film exposes the timing routine used by the CPU benchmark. Try
this before and after a geometry change.

```sh
./goose-shot orbit --at f12 --size 1920x1080 --spp 1 --jobs 4 --measure 7
./goose-shot orbit --range 8:12 --pass depth --jobs 1 --measure 5
```

`--measure N` prints one JSON record per selected frame. Each record
contains the effective `shade_block`, the transformed vertex and triangle
counts, `setup_ms`, the first
exposure's `warmup_ms`, their sum in `first_frame_ms`, all N warm timings
and their median. Preparation includes projecting geometry and building the
lighting and visibility structures. Each timed exposure computes all pixels
from scratch. This measures rendering after the Goose draw function runs.
It excludes compilation, scene validation, image grading and file I/O.

Use 1 to 1,000 trials. The selected frame defaults to zero. A depth pass
always uses one centered sample. `jobs_requested` is the worker limit.
Small frames and runtime permissions can reduce the actual count. For
a pose measurement omit shutter sampling, exports and other output modes.

## Rendering and parallelism

The compiler embeds [the GGX reflectance table](../src/ggx.f32) in each
film. Its 28 roughness rows and 28 viewing angles depend only on the
material model. The first lit pose unpacks all 6,272 bytes, so later
materials and roughness maps can use the same values. The
[regression test](../tests/energy.goose) recomputes all 784 entries
with 512 samples each and checks every bit. To regenerate and verify the
two little-endian floats per entry after editing the integral, run

```sh
./scripts/build tests/energy.goose
build/energy --allow-files . -- --write
cmp build/ggx.f32 src/ggx.f32
```

The CPU renderer transforms indexed vertices once per pose. It clips and bins projected triangles in strips of 16 rows and computes perspective-correct surface points. A fixed pinhole camera can reuse projected edges across all spatial samples. For a finite aperture it reprojects from each lens position. A binned bounding-volume hierarchy handles secondary rays. A single fixed point light can use an angular index with conservative coverage bounds and exact candidate tests.

On large scenes entirely above or below one point light, workers build independent horizontal bands of the shadow grid. The parent sets up the camera, materials and output buffer while the other workers start on the grid. A triangle can skip a shadow test only when every band it covers rules out all blockers. If the grid exceeds its work or storage limit, the renderer uses the scene hierarchy instead.

For multi-frame and open-shutter renders the film keeps the previous
sample's prepared geometry. When only the camera moves, it updates the
projection and reuses the shadow grid, hierarchy and surface data.
Unchanged cameras also reuse the pinhole projection. Every sample
still computes visibility and shading, including current texture pixels,
the sky and the current random seed. Each call to `draw` still runs.

The renderer compares the actual geometry, placements, lights and
materials before reusing them. A static `--input` model already owns its
geometry, so only lights and materials need comparing. The film skips
reuse when a snapshot would exceed 32 MiB. A single-frame render with a
closed shutter needs no snapshot.

For one direct point source, sufficiently long spans of a flat, rough, untextured surface can interpolate smooth lighting quadratically across 17 pixels. The endpoints and midpoint anchor the response. Coverage and occlusion remain per sample. Use `--exact` or `Render { interpolate: false }` to disable this approximation.

`--jobs 1` runs serially. The CLI defaults to `--jobs 4`. Up to four wtime processes normally render separate strips into shared output pages. A binary started without `--allow-fork` finishes the work in its parent process.

For small images of dense meshes with a finite aperture, a worker can render a whole lens sample. This avoids repeating the same projection in every process. It applies when two to four samples match the requested worker count, the frame has at most 262,144 pixels and averages at most six pixels per triangle, and the window spans at least one strip per worker. The parent joins the workers and adds the samples in serial order, using up to 9 MiB of extra storage. The direct point shader keeps the strip layout to preserve the order of its emission and reflection terms. For a given scene, parameter set, sample count and `--seed`, worker scheduling leaves the image unchanged.

For library use call `validate(scene)`, then `render(scene, settings, pixels)` with a `Render` and a `float3[>..]` output. Consume the pixels in row-major order from the top left. The renderer retains process-local shared output capacity for reuse. Call it sequentially from the main program. It manages parallelism internally.
