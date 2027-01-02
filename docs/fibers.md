# Brushed metal and cloth

![Two turquoise dials, one brushed across and one brushed vertically, set in gold on burgundy velvet](meridian.png)

[Meridian](../examples/game/meridian.goose) turns the right dial’s anisotropy
by a quarter turn. The two watches use the same mesh, finish and lighting.
Set the angle to zero to align them. Set `grain=0` and `fuzz=0` for smooth
metal on plain fabric.

```sh
./goose-shot examples/game/meridian.goose --at f0 --spp 48 --denoise 0.79 --size 768x432 --jobs 3 --still build/meridian.png
./goose-shot examples/game/meridian.goose --at f0 --set angle=0 --still build/aligned.png
./goose-shot examples/game/meridian.goose --at f0 --export build/meridian.glb
```

## Grain direction

Set `Material.anisotropy` between 0 and 1. The default 0 leaves the original
isotropic response intact. Higher settings widen the highlight along the
tangent. Set `anisotropy_rotation` in radians from the tangent toward the
bitangent. A positive angle follows the UV chart’s handedness. A half turn
gives the same highlight.

For a direction field use a linear `anisotropy_texture`. Decode RG from
[0, 1] to [-1, 1] and normalize before applying rotation. Blue scales the
strength. A zero direction falls back to the tangent. The CPU renderer
uses the imported scene’s authored tangent and bitangent sign when present.
Otherwise it derives a frame from the normal map’s UV set, then the
anisotropy map’s set, then UV0. The glTF importer shares the writer’s
area-weighted fallback when one set is sufficient. A collapsed chart
on a procedural mesh without a frame renders isotropically. Split
mirrored seams into separate vertices.

The two GGX widths are `r² + (1 - r²) * strength²` along the grain and
`r²` across it. The renderer uses both widths for Smith masking, the
visible-normal sampler and the density used to combine area-light and
reflection samples. The multiple-scattering compensation table still
uses the scalar roughness.

## Velvet

Set `sheen_color` to a linear RGB reflectance and `sheen_roughness` to a
value in [0, 1]. Black disables the layer. The renderer uses a Charlie
distribution with Neubelt visibility and an approximate grazing-angle
reduction of the underlying layer. Sheen is below the dielectric coat.
For the strongest effect, view cloth at a shallow angle with a light
on the camera side.

RGB in `sheen_color_texture` uses sRGB. Alpha in `sheen_roughness_texture`
is linear and independent of cutout opacity. A missing alpha plane gives
a multiplier of 1. The brush and sheen inputs clamp sampled channels to
[0, 1], including when you use an HDR texture. Each texture has its own
`uv_sets` choice. The three
new slots use the standard [shared UV transform](interchange.md#material-textures).
Use `--pick X,Y --json` to inspect sampled values, including the direction
before rotation.

## Blender and game export

GLB and glTF preserve the two factors, rotation, tint and image maps in
`KHR_materials_anisotropy` and `KHR_materials_sheen`. Viewers without
those extensions see the underlying metal or fabric. The optional
Godot graph exporter rejects these layers. Inspect the material in the
target engine before relying on its native importer.

With Blender and the [pinned validator](../tests/engine/check.py) installed,
run `python3 tests/engine/fibers.py`. It exports the two effects separately
and together, compares the JSON before and after Goose, validates each
result and imports the results back into Blender. In Blender 4.3.2,
0.2 turns becomes 1.256637 radians and returns to 0.2 turns. Blender
exports a white sheen with weight 0.5 as a white color factor and
reimports it at weight 1.0. glTF has no independent sheen weight.
Roughness returns as 0.4. The lost weight cannot be inferred from that file.

[The rendering test](../tests/fibers.goose) measures the highlight on a
plane, mirrors the second UV set, integrates the reflection independently
of sampling, and compares a grazing cloth swatch to the same material
with black sheen.
