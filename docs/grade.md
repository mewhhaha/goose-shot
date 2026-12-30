# Developing a frame

A render is scene-linear RGB. `Grade` converts those values to display bytes for
PNG and PPM. The default compresses highlights, applies the sRGB transfer and
rounds to the nearest byte. Bloom, vignette and denoising start disabled.

In a film, set the grade once and use `s.exposure` inside the draw function
to animate the exposure. The two exposure values multiply. For example,
this grade gives bright specular reflections a warm or cool halo according
to their source color, with a little falloff toward the frame corners.

```goose
fn main() {
    film(Film {
        title: "Pearl", frames: 120, fps: 60,
        grade: Grade {
            exposure: 1.15, vignette: 0.14,
            bloom: 0.045, threshold: 1.35, bloom_radius: 18.0
        }
    }, draw);
}
```

With a built film, try `--curve aces`, `--curve srgb` or `--curve linear`.
The options `--exposure 2` and `--denoise 0.6` override the corresponding
film settings. The CLI writes raw linear values for EXR and PFM. It also
keeps diagnostic passes independent of the beauty grade.

For PNG, PPM and movies, a changing `s.exposure` weights each beauty
sample before the [shutter samples](films.md#frame-the-shot) are averaged.
For example, if the gain rises linearly from 1 to 1.5 while the shutter
is open, a constant image receives a gain of 1.25. When the scene also
moves, each sample contributes its own radiance times its own gain.
The film grade runs once on the combined image. A scene gain that stays
constant throughout the exposure is applied with the film grade.

## Controls

| Field | Default | Effect |
| --- | --- | --- |
| `curve` | `Curve.ACES` | Filmic fit followed by sRGB transfer |
| `exposure` | 1 | Linear multiplier. Use 2 for one stop brighter or 0.5 for one stop darker |
| `vignette` | 0 | Fraction of light removed at the corners, from 0 to 1 |
| `bloom` | 0 | Gain of the added glow. Try 0.02 to 0.08 |
| `bloom_radius` | 12 | Approximate Gaussian diameter of two standard deviations in full-resolution pixels. Zero disables bloom |
| `threshold` | 1 | Only light above this exposed peak-channel value contributes to the halo |
| `denoise` | 0 | Blend from the original (0) to a full edge-aware filter pass (1) |
| `denoise_range` | 0.20 | Relative RGB tolerance. Higher values smooth more color variation. Zero disables filtering |
| `denoise_passes` | 1 | Number of filtering passes from 1 to 5. More passes can help noisy previews |
| `despeckle` | true | When denoising, soften an isolated bright pixel that has weak support and exceeds every neighbor. Set false to preserve single-pixel highlights. |

The filter also checks individual color channels in smooth areas, where a
single red or blue outlier may be visible even when the total brightness
looks plausible. Isolated peaks fade with the square of the remaining
unfiltered fraction. Adjacent matching highlights protect each other.

For a low-sample preview with indirect lighting, try the following settings.

```sh
./goose-shot celadon --at f57 --spp 4 --bounces 5 --denoise 0.95 \
    --denoise-range 0.3 --denoise-passes 3 --still build/preview.png
```

[Compare one and three passes on the same frame](../bench/results/c2af749.md#preview-quality).

At full shading rate the first 3×3 bilateral pass averages similar colors more strongly near
the center and rejects neighbors beyond twice the local tolerance. A small
floor lets it work in shadows. The optional second pass uses variation
around each pixel to identify unsupported bright and dark outliers. It
samples adjacent pixels. Each later pass doubles the spacing to 2, 4 and
8 pixels. The tolerance drops by a third per pass to protect edges.
These passes use only RGB from the current frame. Fine texture and isolated
points of light can soften. For a detailed final image, increase the sample
count and try a single pass.

When [sharing lighting](films.md#preview-indirect-lighting), the filter
first looks one block away for independent samples. With a group size
of 4 the five available passes use spacings of 4, 4, 8, 1 and 2 pixels.
With a group size of 2 the sequence is 2, 2, 4, 1 and 2. Each pass checks
for outliers if `despeckle` is enabled. A fourth pass can help smooth
boundaries after the wider filters.

The film uses `--jobs` to divide large frames across workers. Filtering
reads the previous pass across strip boundaries, so changing worker count
does not introduce seams. Extra passes use one additional RGB float buffer.

## Using a saved or rendered plate

`develop` accepts a tightly packed row-major slice of `width * height` linear
`float3` values, starting at the top left. Two optional arguments set
the worker limit and the shading block size used to render the plate.
Both default to one. The function resizes the output to exactly
three bytes per pixel in RGB order. The input stays intact, so you can
develop it repeatedly without rendering the scene again.

```goose
import shot from "../src";

fn preview(plate: const float3[:], width: i64, height: i64) -> const u8[:] {
    var pixels: u8[>..] = [];
    let look = Grade { denoise: 0.65, denoise_range: 0.25, exposure: 1.2 };
    develop(plate, width, height, look, pixels);
    save_rgb("preview.png", width, height, pixels)
}
```

The filter runs before the grade's exposure. Bloom extracts the excess over the threshold
with one multiplier for all three channels. A separable Gaussian spreads it
on a grid whose spacing grows with the requested radius. Bilinear weights
for accumulation and reconstruction let a moving highlight cross grid
boundaries smoothly. Vignetting follows a fourth-power radial falloff.

`Curve.ACES` uses [Krzysztof Narkowicz's filmic fit](https://knarkowicz.wordpress.com/2016/01/06/aces-filmic-tone-mapping-curve/)
per channel. It approximates the tone response and does not perform an ACES
color-space conversion. `Curve.SRGB` applies only the standard sRGB transfer.
`Curve.Linear` quantizes the linear values directly. Both clip values outside
0 to 1. For example, a neutral input of 0.18 produces byte values of 141,
118 and 46 respectively at unit exposure.

Each curve uses a lookup table of byte transitions computed once per frame.
The pixel loop resolves the final rounding threshold with one comparison.

Use [full-screen effects](screen.md) for a custom pass chain before the display grade.
