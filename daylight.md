# Daylight and aerial haze

Use one `daylight::Cycle` for the sky, shadows and reflections. A `Rig`
retains one analytic sun and a linear 2:1 panorama in the scene. Call
`setup` again with the same rig and width as time advances. Create a fresh
rig for a new scene. This replaces its environment and leaves other lights alone.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var stone = Mesh {};
    sphere(stone,1,2);
    instance(s,add_mesh(s,stone),Transform {},Material { roughness: 0.18 });
    var sky = daylight::Rig {};
    let day = daylight::Cycle { sunrise: 5.5, sunset: 19, arc: 80, haze: 0.24 };
    let air = daylight::Haze { clear_distance: 3, half_distance: 45, half_height: 10 };
    let cfg = Render { width: 320,height: 180,spp: 4 };
    var pixels: float3[>..] = [];
    assert(daylight::setup(s,sky,day,7,256) == "");
    assert(daylight::render(s,sky,cfg,pixels,air) == "");
    assert(save_frame("build/morning.png",cfg,Grade {},pixels) == "");
    assert(daylight::save(s,sky,"build/morning",air) == "");
}
```

## Control a shot

Hours wrap every 24. Sunrise and sunset define the daylight interval.
The maximum `elevation` occurs halfway between them. `bearing` sets the
midday heading from −Z toward +X. `arc` sets how many degrees the sun
travels across the horizon from sunrise to sunset. The sky darkens
continuously through twilight. This curve is artist directed and makes
no latitude or date assumptions. Use `evaluate` and `radiance` to sample
the curve and diffuse sky without allocating a panorama.

- `irradiance` sets relative linear RGB energy on a perpendicular surface
  before atmospheric dimming and tinting. A white Lambertian surface
  returns irradiance divided by π at normal incidence. The disk radius
  is in degrees. Disk radiance equals instantaneous irradiance divided
  by the projected solid angle `π × sin(radius)²`.
- `sky_strength` scales diffuse sky radiance. `haze` in 0–1 whitens the
  zenith, broadens the glow and dims direct sunlight. `ground` is the
  lower hemisphere's linear reflectance. The EXR omits the direct disk.
  The renderer samples that light analytically for shading and reflections.
  The wrapper draws the disk only where a primary camera ray misses.
- `Haze` controls the separate aerial perspective. Positions and distances
  use scene units. Transmission stays at one for `clear_distance`, then
  halves every `half_distance` at or below `base`. Density halves every
  `half_height` above the base. The sightline integral blends distant
  surfaces toward the diffuse sky along the ray. Set `half_distance` to
  zero to disable this effect while retaining the visible disk.

`daylight::render` adds a depth pass for beauty. Setting
`Render.transparent` or choosing a diagnostic pass automatically skips
the visible disk and haze. The wrapper returns RGB. For PNG cutouts
with alpha, use [`render_covered`](images.md) directly after `setup`
to keep the illumination while preserving geometric coverage. To use an existing linear
frame and raw axial depth, call `daylight::composite` before grading.
The depth lookup uses the pixel center, so antialiased silhouettes and
lens blur can differ from per-sample volumetric rendering. Haze does
not simulate multiple scattering or attenuate secondary rays.

## Match the camera in Godot

The left column shows Goose Shot at 06:33, 12:00 and 17:27 with a
1.25° disk. The right uses the same GLB, exported lighting and camera
in Godot 4.7 Compatibility. The disk moves from upper left to upper
right, outside the frame at noon. Follow the sundial shadow and the
horizon reflected in the sphere.

![Three times of day in Goose Shot and Godot](daylight.jpg)

`save` writes a scene-linear `.exr` with +Y at top, −Z at center
and +X at three quarters width. The version 1 `.sky.json` includes the
direction of light **toward the scene**, instantaneous irradiance, disk
radius and radiance, fog settings, horizon color and camera. Load the
GLB separately. Copy `engine/godot/goose_daylight.gd` and its shader
together. Create an adapter, call `install(parent)`, then call
`configure("res://morning")` with the raw EXR and JSON files available.
Supply both raw files in the exported game. Configure again to change
time. The function returns a Godot error code.

The adapter rebuilds the disk in the visible sky only, omitting it during
environment prefiltering. Godot scales directional lights by π, so the
adapter divides peak channel energy by π. Camera-space exposure is 0.75
in the Godot comparison. Its real-time shadows are sharper, the sphere
reflects the sky probe instead of nearby geometry, and its fog model
approximates the two falloffs without a clear foreground interval.
Expect color and contrast differences across tone mappers and renderers.

With the [engine test dependencies](interchange.md#test-cascade-in-a-game-engine) installed, run
`python3 tests/engine/daylight.py` to validate the GLB and check light
direction, irradiance and disk projection in Godot. Add `--render` on
a machine with a display to verify both disks in actual pixels and
write `build/engine/daylight.jpg`. The standalone Goose scene lives in
`bench/daylight.goose`.
