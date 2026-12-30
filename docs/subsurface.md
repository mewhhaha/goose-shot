# Subsurface scattering

Sunlight falls through the same shutters in both frames of
[Last light](../examples/game/wax.goose). The long red radius lets
warm light travel into the shaded parts of a candle. The ceramic tray
and the wall use ordinary materials.

![Yellow, ivory and coral candles with soft, warm bands across the wax](wax.png)
![The same candles without scattering, with sharp shadow bands](wax-control.png)

```sh
./goose-shot examples/game/wax.goose --at f0 --spp 96 --size 640x360 --jobs 3 --denoise 0.8 --still build/soft.png
./goose-shot examples/game/wax.goose --at f0 --spp 96 --size 640x360 --jobs 3 --denoise 0.8 --set scatter=0 --still build/hard.png
```

## Choosing a radius

`Material.subsurface` is a weight from 0 to 1. Its default of 0 keeps the
original shading path. `subsurface_radius` holds the maximum distance
light travels along the surface for red, green and blue, in scene units.
A zero in one channel keeps that channel local. Scale these distances
with the object if the effect should keep the same apparent width.
Negative, infinite and NaN distances fail validation.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var stone = Mesh {};
    sphere(stone,0.06,3);
    let jade = Material { albedo:v(0.13,0.64,0.34),roughness:0.31,
        subsurface:0.73,subsurface_radius:v(0.004,0.014,0.008) };
    instance(s,add_mesh(s,stone),Transform {},jade);
    point_light(s,v(0.25,0.12,0.05),rgb(0.29));
    s.camera = Camera { eye:v(0,0,0.29),aim:float3_0,fov:32 };
    var out: float3[>..] = [];
    render(s,Render { width:80,height:80,spp:8 },out);
    assert(save_scene(s,"build/jade-stone.glb") == "");
}
```

For skin start with a small red radius, then try shorter green and blue
radii. For jade try the longest radius in green. Use `--pick X,Y --json`
to inspect the distances on a surface.

## What the renderer samples

The renderer diffuses the directly lit part of the diffuse base at
each bounce. For distance d within radius R the radial kernel is
proportional to `1 − d²/R²` per unit area. It samples a tangent disk
and traces back onto the triangles in world space. This can pick up
light from outside the camera frame. The receiving point supplies
the tint, outgoing view and surface layers. The entry point supplies
the normal (including its normal map), illumination and shadows.

A missing projection or a hit on another instance, material, back
surface or a slope steeper than 60° keeps the local contribution.
This works best with connected, gently curved meshes. Split unrelated
shells into separate instances. The approximation cannot distinguish
disconnected nearby folds within one mesh. A thin sheet scatters on the
illuminated side only. It does not model thickness or backlighting.
Emission, reflected highlights, indirect paths and the transmitted
fraction stay local. Pure metal and fully transmitted glass have no
diffuse base to scatter.

Every distinct nonzero radius needs a projection ray per tap plus a
direct-light visibility check. Channels with equal radii share taps.
The renderer uses four taps per sample at one sample per pixel, two at
two or three, and one at four or more. Raise the sample count to reduce
noise along hard shadows. Use zero weight for inexpensive layout previews.

## Checking the result

[The stripe test](../tests/subsurface.goose) sends a 0.06-unit stripe
onto a white slab. The root mean square distance of the light from the
center was 0.1279, 0.0575 and 0.0272 units for radii of 0.31, 0.135 and
0.051. A slit of width w convolved with this disk has variance
`w²/12 + R²/6` along the measured axis. Each measured variance was
within 1% of that prediction. Doubling the geometry, camera and radii
reproduced the normalized profile. An adjacent slab sharing the same
material stayed dark.

## Game handoff

The GLB and glTF writers keep ordinary base color, roughness, transmission
and other standard channels. Engines that ignore material extras display
those channels with local diffuse lighting, equivalent to setting the
weight to 0. The fallback leaves shadow colors out of the texture so
moving lights still work. Goose also saves and reloads the optional
`material.extras.gooseShotSubsurface` object.

```json
{"version":1,"weight":0.73,"radius":[0.004,0.014,0.008]}
```

An engine with a diffusion shader can read this object, convert the radii
to engine units and use the weight for blending. The optional Godot graph
exporter rejects an active diffusion layer.
