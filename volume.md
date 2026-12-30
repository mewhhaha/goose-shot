# Smoke, dust and flame

[Flare](../examples/game/flare.goose) surrounds a brass burner with a
bounded field of particles. A front rail hides part of the flame. You
can change the particle seed, skip directly to any time, and turn the
volume off with `--set volume=0` to inspect the opaque geometry.

| Rising smoke | Dust burst | Flame |
| --- | --- | --- |
| ![A detached white puff above the burner](gallery/flare-smoke.png) | ![Ochre dust travels out from the top of the burner](gallery/flare-dust.png) | ![An orange flame behind a brass guard](gallery/flare-flame.png) |

```sh
./goose-shot examples/game/flare.goose --at f22 --spp 32 --still build/smoke.png
./goose-shot examples/game/flare.goose --set kind=1 --at f16 --spp 32 --still build/dust.png
./goose-shot examples/game/flare.goose --set kind=2 --at f13 --spp 32 --still build/flame.png
./goose-shot examples/game/flare.goose --set kind=2 --stills build/flame
```

## Author a field

A grid spans `lo` through `hi` in scene units. Each dimension counts
sample points **including both endpoints**. Inside the box, density and
density-weighted emission use trilinear interpolation. Outside, both are
zero. Treat a scene unit as a metre when authoring physical lengths.

```goose
import shot from "../src";

fn main() {
    var field = volume::Field {};
    let bounds = volume::Grid { rgb(-1),rgb(1),49,49,49 };
    let medium = volume::Medium { extinction:3,albedo:v(0.7,0.82,0.91),phase:0.2 };
    let sun = volume::Lighting { rgb(0.08),v(0.5,-1,0.3),rgb(9) };
    let settings = volume::Settings { medium:medium,light:sun,step:0.02 };
    let source = volume::Source { v(-0.2,0,0),v(0.57,0.66,0.45),2 };
    let variation = volume::Variation { strength:3,frequency:rgb(6),seed:23 };
    let report = volume::splat(field,bounds,settings,[source],variation);
    if report.status != volume::Status.Ok { fail(volume::reason(report.status)); }

    var layer = volume::Layer {};
    let camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:2 };
    let image0 = volume::render(layer,field,camera,128,128);
    if image0.status != volume::Status.Ok { fail(volume::reason(image0.status)); }
    assert(volume::save("build/puff.exr",layer) == "");
}
```

Use `volume::uniform` for a constant density or `volume::load` for
`nx * ny * nz` voxels with X varying fastest, then Y, then Z. Each
`Voxel` stores dimensionless density and optional extra emission per unit
density. `volume::splat` adds ellipsoids. A point at normalized radius
`r < 1` contributes its source density times `(1 - r²)²`. Keep radii
larger than the grid pitch so kernels reach several nodes.

`volume::particles` takes the output of [sim::particles](simulation.md#particle-timing).
`ParticleStyle` scales the axes, grows the radius toward `expansion` times
its starting value, fades density by a fraction `fade` and interpolates
emission from `hot` to `cool` over a particle's lifetime. `Variation`
modulates the accumulated field with three octaves of seeded noise at
`position * frequency + offset`. `strength` in [0, 8] controls contrast
and `cutoff` subtracts a final density threshold. Animate the offset to
move the noise through the field.

[Flare's three presets](../studies/flare.goose) use deterministic
trajectories in seconds. Smoke rises under drag. Dust spreads horizontally
and falls. Flame combines a bright central kernel with a broader cooling
one. The scene uses a separate animated point light for the glow on metal.
This is a plume model with prescribed trajectories. It does not solve
fluid transport or combustion.

## Light and occlusion

The extinction coefficient is in inverse scene units at unit density.
For density `ρ` and distance `L`, transmittance is `exp(-ρ σ L)`. The
scattering coefficient is `ρ σ albedo`. `albedo` lies in [0, 1] per
channel. Emission is linear radiance per scene unit at unit density.
Zero extinction permits pure additive light. Zero density contributes
nothing, even with emission set.

The ambient term assumes isotropic incident radiance. Directional
irradiance travels along `light.direction`. Each occupied node caches
attenuation back toward that light through the medium. Single scattering
uses a normalized Henyey–Greenstein phase function with `phase` in
[-0.95, 0.95]. Positive values favor forward scattering. The light cache
does not include opaque scene shadows or multiple scattering.

`volume::trace` normalizes the ray direction. Its near and far arguments
are distances in world space, with zero far meaning no far clip.
`volume::pixel` takes a `View` and an optional axial depth. In
`volume::render`, pass a full-size `Pass.Depth` buffer as the final
argument to stop rays at the first visible surface. Zero depth is a miss.
The camera's clip planes still apply. The sampler uses one central camera
ray per pixel, so use one depth sample per pixel at silhouettes. Lens blur,
transparent surfaces and several depth layers need their own integration.

A `Sample` stores integrated linear RGB `C` and scalar transmittance `T`.
`volume::over` and `volume::composite` evaluate **`C + T * background`**.
The latter modifies an existing full-frame linear RGB buffer. Composite
before applying any display transform. The [screen pass](screen.md) in
Flare passes `p.view` and `screen::depth(p)` to `volume::pixel`, then
combines that sample with `screen::color(p)`. Use the view from the
screen pass so the plume follows changes from `--ortho`, `--fit` and
`--input-camera`. The draw function runs before these overrides.
A screen pass leaves geometry coverage unchanged. Use
the isolated layer below for a transparent game effect.

## Budgets

`step` and `shadow_step` are maximum midpoint sample intervals in scene
units. A segment integrates its constant sampled extinction and source
analytically. Halve the step to check convergence on fine features.
`volume::estimate` checks a grid, settings and optional source count
before allocation. `Report` exposes node counts, peak density, payload
bytes, deposition visits, shadow samples, total samples and longest
camera ray. A failed field build invalidates the field. A failed render
clears the output layer.

| `Limits` field | Default | Maximum |
| --- | ---: | ---: |
| `nodes` | 1,048,576 | 8,388,608 |
| `sources` | 16,384 | 65,536 |
| `bytes` | 128 MiB | 512 MiB |
| `steps` per camera ray | 512 | 4,096 |
| `shadow_steps` per occupied node | 256 | 4,096 |
| `samples` per field and rendered frame | 134,217,728 | 2,147,483,647 |

A field uses 16 bytes per node plus 4 when directional scattering is
active. A `Layer` uses another 16 bytes per pixel. These are logical
payloads, excluding allocator capacity, input arrays, the scene and export
buffers. Samples count candidate kernel visits plus shadow and camera
steps. `volume::render` enforces the running total. Individual `trace`
and `pixel` calls have no shared counter. For one screen call per pixel,
preflight the conservative full-frame bound with `volume::screen_budget`.
Use `volume::reason(report.status)` to surface a failure such as
`volume sample budget exceeded`.

## Bake game frames

[The bake program](../bench/flare.goose) renders only the medium with an
orthographic camera and no wall or burner. It records 41 frames at 20 Hz,
including clear start and end frames, and writes frame 13 of each clip
as OpenEXR. It reports mean bake time, peak work and visible margins.

```sh
scripts/build bench/flare.goose build/bake-flare
build/bake-flare --allow-files . --
python3 tests/engine/volume.py
python3 tests/engine/volume.py --render
python3 tests/engine/volume.py --demo
```

Each `build/smoke.gsvol`, `build/dust.gsvol` and `build/flame.gsvol` is
10,747,928 bytes at 128 × 128. `volume::begin` checks a clip budget
(default 256 MiB, maximum 512 MiB), then `volume::record` adds one
matching layer per frame. `volume::save` requires a complete clip. The
format uses a 24-byte header containing ASCII `GSVL` followed by five
little-endian unsigned 32-bit integers for version 1, width, height,
frame count and frames per second. Frames follow in time order, top row
first, with four little-endian 32-bit floats per pixel, `C.r C.g C.b T`.
An uncompressed OpenEXR written by `volume::save(path,layer)` instead
stores `ViewLayer.Combined` RGB with opacity `1 - T` in alpha. Preserve
RGB even when opacity is zero. Multiplying it by opacity again discards
additive emission.

Use `--demo` to play all three clips in a [Godot window](../engine/godot/volume_demo.gd).
Space toggles playback, the arrow keys step through the frames and Escape
exits. The stripe behind the plumes shows how much background is still visible.

In Godot 4, copy [the player](../engine/godot/goose_volume.gd) and
[the shader](../engine/godot/goose_volume.gdshader) into your project
alongside `flame.gsvol`. Include `*.gsvol` in the export preset's
non-resource file filter. Attach this script to a `ColorRect` in a
linear HDR canvas.

```gdscript
extends ColorRect

var plume = preload("res://goose_volume.gd").new()
var elapsed := 0.0

func _ready():
    var error := plume.load_clip("res://flame.gsvol")
    if error:
        push_error(error)
        set_process(false)
        visible = false
        return
    size = Vector2(plume.size)
    material = plume.material

func _process(delta):
    elapsed += delta
    plume.seek(fmod(elapsed, float(plume.count) / plume.fps))
```

The player keeps one packed clip in memory and updates one RGBAF texture
on frame changes. `seek(seconds)` holds the preceding frame and clamps
outside the clip. Directly seek to `0.65` for frame 13. The shader uses
premultiplied blending, with alpha `1 - T`. An 8-bit compatibility canvas
clips highlights above one and blends in the target color space. Use
linear HDR for physically meaningful layering, then tone-map the result.

The engine check compares every uploaded frame with its baked payload
and each EXR channel with frame 13. `--render` requires a display and
compares the actual shader against `C + T * background`, including an
additive-only sample. In one Godot 4.7.2 Compatibility run on Mesa
llvmpipe the largest channel difference on an 8-bit canvas was 0.00463.
