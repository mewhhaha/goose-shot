# Filtering distant highlights

This copper panel has a different slope and roughness every other texel.
The camera travels 0.39 source texels per frame. A pixel near the middle
spans 4.84 texels, enough to move a highlight between bright and dark
samples as the view slides.

| Bilinear, 1 sample | Filtered, 1 sample | Bilinear, 64 samples |
| --- | --- | --- |
| ![Bright narrow bands](grooves-raw.png) | ![Smooth highlight](grooves-filtered.png) | ![Supersampled highlight](grooves-reference.png) |

Run [Grooves](../examples/game/grooves.goose) with the default sampler
and then enable `--filter-gloss` or `Render { filter_gloss:true }`.

```sh
./goose-shot examples/game/grooves.goose --at f8 --still build/raw.png
./goose-shot examples/game/grooves.goose --at f8 --filter-gloss --still build/filtered.png
./goose-shot examples/game/grooves.goose --at f8 --spp 64 --still build/reference.png
./goose-shot examples/game/grooves.goose --at f8 --filter-gloss --pick 78,43 --json
./goose-shot examples/game/grooves.goose --at f8 --set close=1 --size 384x216 --filter-gloss --still build/near.png
```

The pick's `gloss_lod` reports fractional levels for the base
metallic-roughness image, coat roughness image and normal map, in that
order. Here they read `[2.274, 0, 2.274]` and the effective roughness
is 0.428. At close range the footprint fits within a texel. Both versions
of this close-up produced byte-identical PNGs.

![Magnified grooves with distinct alternating bands](grooves-close.png)

## How the filter works

The renderer differentiates the camera ray's intersection with the
triangle plane along the two pixel axes. It converts the resulting
barycentric gradients to UV0 or UV1 for each map and applies UV scale
and rotation. The larger of the two lengths in texels determines
`log2(footprint)`. By default, bilinear samples from adjacent levels
crossfade at fractional levels. An imported nearest-texel or nearest-mip
filter selects that mode on the same chain. Enabling this filter opts
into mipmaps even for an image with a single-level sampler. This is isotropic and can soften detail on surfaces
viewed almost edge-on. The same calculation works in perspective and
orthographic views, crops, surface passes, EXR normals and light probes.

The original image supplies level zero. Area-weighted box reduction
preserves the weight of the last row and column in odd-sized maps.
All finish data is linear. Green stores the mean of squared perceptual
roughness, the GGX width. The filter takes the square root before
multiplying by the material's roughness factor. Coat roughness uses its
own image, UV set and factor. Red coat coverage and blue metallic are
ordinary averages. An [inverted smoothness map](roughness.md) is already
packed into green by the time the renderer reads it.

Normal levels store the mean of decoded unit vectors. A shorter mean
indicates slopes that disappear at this scale. The mean direction
drives tangent-space shading. The length supplies an estimate of
unresolved variance, `max(0, 1 - length² - 0.000002) × normal_scale² × 2/9`.
The small tolerance suppresses roundoff on flat maps. The coefficient
splits variance across two axes and assumes bilinear interpolation
of uncorrelated samples reduces variance by (2/3)². This approximation
adds variance to the square of each active lobe's GGX width. Effective
perceptual roughness is the fourth root of that sum, capped at one.
Strongly correlated textures can require additional camera samples.

The filter is off by default. It affects primary camera hits on UV
image maps. Secondary paths, missing footprints, procedural textures,
triplanar projection, shader graphs and wear blends retain their usual
sampling. A degenerate tangent frame contributes no normal variance.
No levels are added to exported files. Engine samplers decide how to
minify the exported textures.

## Reproduce the measurement

```sh
scripts/build bench/grooves.goose build/grooves-bench
build/grooves-bench --allow-files . --allow-fork --
```

The [benchmark](../bench/grooves.goose) measures scene-linear luminance
inside the same central 64×36 region of each of 17 frames. Temporal RMS
is the root mean square of consecutive pixel differences. Lower is
steadier, though a moving highlight and sample noise also contribute.

| Sampler | Mean luminance | Temporal RMS | Median frame time |
| --- | ---: | ---: | ---: |
| Bilinear, 1 sample | 0.187185 | 0.111722 | 19.96 ms |
| Filtered, 1 sample | 0.182690 | 0.000627 | 29.46 ms |
| Bilinear, 64 samples | 0.187217 | 0.013610 | 149.37 ms for the crop only |

Timings are from a single wtime worker on an AMD EPYC 9V74 after one
warm-up. Each one-sample frame covers 192×108. The reference renders
only the crop to keep the comparison inexpensive. The filtered pass
reduced temporal RMS by 99.44% relative to bilinear at one sample.
Its mean luminance was 2.42% below the reference.

On this run building the two 1024×128 chains took a median 14.19 ms,
and checking the cached images took 0.44 ms. The 20 derived levels,
descriptors and lookup table occupied 1,049,336 bytes of live data.
Retaining a frame cache lets successive views reuse the levels.
`gloss::prepare(shaders,s)` accepts a `Shading` cache and a validated
scene, and returns a `gloss::Report` with `images`, `levels`, `bytes`,
`skipped` and `reused`. A changed source image or binding set refreshes
the cache. Repeated references share one chain per image index and
interpretation (scalar data or normal). The derived pixel budget is
256 MiB per cache. If the next whole chain cannot fit it is skipped
and that slot continues with bilinear filtering. The byte count
excludes spare allocator capacity and original image storage.
