# Textures and environment maps

Use [triplanar projection](triplanar.md) to tile images across rocks and cliffs without UVs.

[Vertex paint](vertex_colors.md) can tint a shared texture or supply an alpha mask.

Set [the grain of brushed metal or the sheen of cloth](fibers.md) with image maps or constant factors.

Use [dielectric reflection](#dielectric-reflection) to soften a fabric highlight or tint a ceramic glaze.

Try [subsurface scattering](subsurface.md) to soften shadows on wax, skin or jade.

Project [decals](decals.md) across UV seams or polish just the roughness of a prop.

Use [wear masks](wear.md) to mix paint and exposed metal on each instance.

The [Endgame](../examples/endgame.goose) film uses two marble patterns for
its board and a single walnut pattern for the rook, pawn and second king.
Render the albedo pass to see the grain without lights, shadows or reflections.
Increasing `grain` makes the growth rings closer together.

```sh
./scripts/build examples/endgame.goose
build/endgame --allow-files . -- --at f29 --still build/grain.png --pass albedo --set grain=3
build/endgame --allow-files . -- --at f29 --still build/beauty.png --spp 16 --bounces 3
```

The snippets below fit inside `draw(s: Scene&, f: Frame)` with
`import shot from "../src";`. Each texture belongs to one scene. Load or
create it once per scene and share its index across any number of materials.
A material multiplies the sampled color by its linear RGB `albedo`. Use
`albedo: float3_1` for the original colors or leave `texture: -1` for solid
color. The default albedo is 0.6 in all three channels.

## Procedural color

```goose
let grain = pattern_texture(s, Pattern {
    kind: PatternKind.Wood, seed: 39, warp: 0.75,
    a: v(0.026, 0.006, 0.002), b: v(0.27, 0.073, 0.019),
    scale: v(1.8, 0.75, 1.8), offset: v(0.58, 0, 0.19)
});
var wood_block = Mesh {};
rounded_box(wood_block, v(1.7, 1.2, 1.2), 0.08, 4);
instance(s, add_mesh(s, wood_block), at(v(0, 0.6, 0)), Material {
    texture: grain, albedo: float3_1, roughness: 0.39, clearcoat: 0.21
});
point_light(s, v(-2.0, 3, 3), v(92, 83, 75));
```

| `PatternKind` | Sampling behavior |
| --- | --- |
| `Checker` | Two by two checks per UV square. The upper left starts with `a`. |
| `Noise` | Four frequencies of smooth value noise blend `a` and `b`. |
| `Marble` | Fine veins of color `b` travel through a base of color `a`. |
| `Wood` | Growth rings around the Y axis with fine vertical fibers. |

A pattern evaluates `coordinate * scale + offset`. Higher scale gives finer
features. A fixed `seed` reproduces the same variation across frames and
render jobs. Use `warp` to bend the wood rings or marble veins. Zero gives
regular rings or straight veins.

The checker always uses UV coordinates. The other patterns use world space
by default, so adjacent static meshes can share continuous grain. Moving a
mesh through this field changes which part of the pattern it samples. Set
`use_uv: true` to follow a moving mesh using its UVs as `(u, v, 0)`. To keep
a three-dimensional pattern attached during a translation by `delta`, subtract
`delta * scale` from the pattern's offset.

## Image maps

```goose
let map, err = load_texture(s, "assets/fabric.png");
if err.len != 0 { fail(err); }
var rug = Mesh {};
plane(rug, 3.0, 2.0);
instance(s, add_mesh(s, rug), Transform {}, Material {
    texture: map, albedo: float3_1, roughness: 0.84,
    uv_scale: float2 { 3, 2 }, uv_rotation: 0.2, uv_offset: float2 { 0.1, 0 }
});
```

The image has its origin at the top left. U increases rightward and V
downward. Material UVs are scaled per axis, rotated around the origin in
radians and then translated. These transforms also apply to UV patterns.
By default, image maps repeat across both axes, including negative UVs. Bilinear
filtering blends the four nearest texel centers in linear light. The first
center is at `(0.5 / width, 0.5 / height)`.

- `load_texture(s, path)` decodes PNG, JPEG or P6 PPM color as sRGB. Use
  `load_texture(s, path, false)` for bytes already in linear space. PNG
  alpha stays linear. Radiance HDR, RGBE and PFM maps always use
  linear RGB and can contain values above one.
- `texture_rgb(s, width, height, bytes)` takes interleaved RGB bytes, top
  row first. The optional final argument also defaults to sRGB decoding.
- `texture_linear(s, width, height, pixels)` takes one finite, nonnegative
  `float3` per pixel in row order. Both constructors copy their input.

Each returns a texture index and an error string. On failure the index is
`-1`, the error is nonempty and the scene retains its previous textures.
Images are limited to 65,535 pixels per axis and 67,108,864 pixels total.

## Material maps

The material slots share scale, rotation and offset. Each selects UV set 0
or 1 with [`Material.uv_sets`](interchange.md#lightmap-uvs-and-packed-occlusion).
Each slot accepts a scene texture index or `-1` for its constant value.
Sample PNG, JPEG and PPM data maps with `load_texture(s, path, false)` to
preserve the numeric values. For normal or roughness maps, a lossless
format such as PNG avoids JPEG compression artifacts. HDR and PFM are
always read as linear.

| Material field | CLI assignment | Interpretation |
| --- | --- | --- |
| `texture` | `--map 0=clay.png` | Linearized RGB multiplies `albedo` |
| `normal_texture` | `--map 0.normal=detail.png` | Raw RGB encodes a tangent-space normal |
| `metallic_roughness_texture` | `--map 0.metallic-roughness=surface.png` | Raw green multiplies `roughness` and blue multiplies `metallic` |
| [`roughness_map`](roughness.md) | `--map 0.roughness=finish.png` | Override just roughness or invert a smoothness channel |
| `occlusion_texture` | `--map 0.occlusion=surface.png` | Raw red controls indirect light |
| `emission_texture` | `--map 0.emission=glow.png` | Linearized RGB multiplies `emission` |
| `clearcoat_texture` | `--map 0.clearcoat=glaze.png` | Raw red multiplies `clearcoat` |
| `coat_roughness_texture` | `--map 0.coat-roughness=glaze.png` | Raw green multiplies `coat_roughness` |
| `transmission_texture` | `--map 0.transmission=glass.png` | Raw red multiplies `transmission` |

Use `metallic: 1.0, roughness: 1.0` to take both factors directly from a
packed map. Use a nonzero emission factor to light up the emissive map.
To use the red channel for ambient occlusion, set `occlusion_texture` to
the same index as `metallic_roughness_texture`. Indirect light is multiplied
by `1 + occlusion_strength * (red - 1)`. The strength defaults to 1 and
must be in [0, 1]. Zero preserves the original light. Direct light and
emission remain unchanged. You can also generate a pattern in Goose and
pass its index to any of these fields.

For thin highlights on moving props, [filter gloss](gloss.md) with a
projected footprint and a shared set of mip levels.

For patchy varnish, put coating coverage in red and coating roughness in
green. Load the image once with `load_texture(s, "glaze.png", false)` and
use its index for both coat slots. Set `clearcoat: 1.0, coat_roughness: 1.0`
to use the channels directly. The default `clearcoat` and `transmission`
are zero, so assigning a map alone leaves those effects off. Transmission
controls the refracted fraction. See [rough transmission](frost.md) for etched masks. Give the path enough bounces to leave the object.
For [absorbing glass](frost.md#absorption-through-glass), `material_thickness(s,m,pt)`
reads the green channel of `thickness_texture` for the mesh-space
estimate. CPU rendering uses the distance traveled inside the glass.

The tangent frame uses the triangle's UV derivatives, orthogonalized
against the interpolated normal. It preserves mirrored UV handedness.
Normal maps follow glTF's positive Y convention. Set `normal_scale` to
scale the X and Y components before normalization. At zero strength, on
collapsed UVs or when the mapped normal points away from the viewer,
shading falls back to the original surface normal.

Transfer raised edges or sculpted detail onto a simpler mesh with a
[high-to-low normal bake](normal_bake.md).

Inspect the result with `--pass normal`, compare it with `--pass geometric`
or use `--pick X,Y --json` to read sampled factors. See [baking](bake_texture.md)
to turn procedural color into an image for a GLB.

## Dielectric reflection

`Material.specular` controls the strength of the dielectric reflection
from zero to one. Lower values let more light reach the diffuse or
transmitting layer. The metallic response and separate clearcoat stay
unchanged. Set `specular_color` to a nonnegative linear RGB tint.
Values above one are allowed. The renderer clamps the tinted normal
incidence reflectance before applying the strength. Both controls
default to one. See the [Khronos material definition](https://github.com/KhronosGroup/glTF/tree/main/extensions/2.0/Khronos/KHR_materials_specular).

Use the alpha channel of `specular_texture` as a linear multiplier.
An RGB-only image supplies a strength of one. The RGB of
`specular_color_texture` uses sRGB. Both can sample the same RGBA
image. Choose `uv_sets.specular` and `uv_sets.specular_color` separately.
`--pick X,Y --json` reports both sampled factors on a custom material.
Use CPU rendering. The GPU preview and the Godot shader and decal
bundles cannot reproduce this response. The regular glTF writer
records it as `KHR_materials_specular`.

The four spheres share the same shape, roughness and base color.
Their strengths are 0, 0.38, 1 and 1. The last uses a warm tint.
Both frames use the Bonbon lighting setup at frame zero.

| Without the extension | With the extension |
| --- | --- |
| ![Four similar blue highlights](gallery/reflection-previous.png) | ![Matte, reduced, full and tinted highlights](gallery/reflection-fixed.png) |

## Latitude and longitude panoramas

```goose
let sky_error = load_environment(s, "assets/studio.hdr", 1.57079633, 0.65);
if sky_error.len != 0 { fail(sky_error); }
```

Use an equirectangular image, typically twice as wide as it is high. With
zero rotation, the center faces −Z, the right quarter faces +X and the
left quarter faces −X. Longitude wraps at +Z. Latitude clamps to the top
row at +Y and the bottom row at −Y. A positive rotation in radians adds to
the sampled longitude. The quarter turn above places the +X sample at −Z.
The last argument scales the panorama's linear radiance.

To reuse an image index, set `s.environment_texture` directly and adjust
`s.environment_rotation` and `s.environment_strength`. Reset the index to
`-1` for the constant `s.environment` color. The direct pass shows the sky
on camera misses. Use `--bounces 2` or higher for indirect rays to collect
light from the environment, and increase `--spp` for small bright sources.

## Cutout materials

For a leaf card or fence, supply a PNG to `load_texture` or interleaved
RGBA bytes to `texture_rgba(s,width,height,bytes)`. Bind its index to
`Material.texture` and set `alpha_mask: true`. The camera, depth pass,
picking and shadow rays discard the surface when the base color's
linear alpha multiplied by `Material.alpha` falls below `alpha_cutoff`.
Equality is visible. The defaults are factor 1 and cutoff 0.5. RGB maps
and procedural pigments contribute alpha 1. Alpha uses the color map's
UVs and sampler. `sample_material` returns the product
and `--pick --json` reports it for the first visible surface.

Default glTF `OPAQUE` keeps every surface visible regardless of alpha.
`MASK` round-trips the threshold and alpha factor. The point-light path
uses ray visibility for scenes with cutouts or blended surfaces.
[The checkerboard test](../tests/cutouts.goose) places a green object
behind a red fence. After [engine setup](interchange.md#test-cascade-in-a-game-engine)
run `python3 tests/engine/cutouts.py` to verify the imported Godot material.

## Blended coverage

Use `Material { alpha:0.5, alpha_blend:true }` for a partially transparent
card. As in glTF `BLEND`, set `double_sided:true` to see both faces.
`alpha_mask` and `alpha_blend` are mutually exclusive. Both GLB and glTF
preserve the mode, material factor, base map alpha, vertex alpha and sidedness.

The CPU renderer samples the product of those three alpha values independently
at each crossing. Two half-opaque cards transmit one quarter of the background
on average. This works for overlapping layers, shadows and reflections. A
single sample is noisy. Increase `--spp` for smooth coverage. A single depth
or pick uses the 50% contour. Use transmission for refractive glass.

![Three overlapping inks rendered opaque, masked and blended](blend.png)

Reproduce the three modes from left to right with the same camera and colours.

```sh
./goose-shot bench/blend.goose --size 240x240 --spp 256 --jobs 2 \
  --at f0,f1,f2 --columns 3 --atlas build/blend.png
```

Use [surface shaders](shader.md) to mix textures with typed parameters, time or the viewing angle.


## Image samplers

A glTF image can supply several independently sampled textures. Each
[glTF sampler](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#samplers)
selects repeat, mirrored repeat or clamp to edge for S and T. The
decoder shares pixels between samplers. Color and linear data roles
still decode separately. The exporter keeps distinct sampler records
without duplicating the embedded PNG.

Ordinary CPU shading, alpha masks, blended coverage and pick rays use
the base level with nearest or linear magnification. This path has no
minification footprint. Both filter fields survive export. The optional
[gloss filter](gloss.md) uses the minification selection on its supported
maps. A sampler with custom wrapping or nearest magnification makes the
OpenGL preview use its CPU fallback. A panorama still wraps longitude and
clamps latitude.

The panels below use one two-by-two image. From left to right they repeat,
clamp both axes, then mirror S and clamp T with nearest magnification.
The orthographic camera and UVs are the same in each render.

| Previous reader | Per-texture sampling |
| --- | --- |
| ![One repeating image on three panels](gallery/sampler-before.png) | ![Repeat, clamp and mirror panels](gallery/sampler-after.png) |

Run `python3 tests/texture_samplers.py` after building the Orbit example as
`build/tests/orbit`. Supply `--before PATH` with an original Orbit executable
to produce both comparison images.

Run `python3 tests/texture_metadata.py` with the same executable to check
the [image, texture and sampler labels](interchange.md) at every binding.
It renders the three panels again before and after the GLB round trip.
The images should match even when the labels differ. An image comparison
alone cannot detect a missing label.

An absent sampler or filter leaves the filter choice to the consumer.
The file reader represents an omitted `magFilter` or `minFilter` as
`AUTO_FILTER` in the corresponding `TextureSampler` field. CPU sampling
still uses linear filtering for that choice. Export omits each automatic
field independently. Anonymous samplers with automatic filters and
repeat wrapping need no sampler index. Named samplers and extras survive.
Scene-created `TextureSampler {}` continues to write explicit linear
filters. Assigning a specific code to either field overrides that choice.

The left panel has no sampler. The centre explicitly requests trilinear
minification. The right explicitly requests linear minification without
mips. In Three.js r187, the left panel should match the centre. Setting
an absent `minFilter` to 9729 turns off mip generation there. This can
be invisible in the CPU albedo pass.

| Source in Three.js | Previous export | Export with automatic filters |
| --- | --- | --- |
| ![Two filtered panels and a sharp one](gallery/filters-source.png) | ![Only the centre is filtered](gallery/filters-before.png) | ![Two filtered panels and a sharp one](gallery/filters-after.png) |

For this optional check, run `python3 tests/texture_samplers.py` first
to write the panel inputs. With locally installed `three@0.187.0`,
`playwright@1.63.0` and `esbuild@0.28.2`, run
`node bench/check_filters.mjs [OLD_ORBIT]`. Set `CHROMIUM` to a local
Chromium executable if Playwright's browser is unavailable. The page
runs offline in SwiftShader, with the same orthographic camera, unlit
colour map and UVs for all three frames. The script checks mip generation
and exact PNG equality and writes `build/samplers/filters-*.png`.
