# Check an art brief against rendered pixels

Measure first, then choose targets that suit the shot. Without targets
`direction` reports measurements and makes no aesthetic judgments. It
runs on a PNG, a P6 PPM or a directory of numbered frames using the
same [input rules as compare](compare.md#inputs-and-checks).

## Check the signal lamp

The brief is to show a bright yellow alarm on the left of the panel.
Measure only the lamp by rendering an object pass beside the beauty
frames. The point (98,82) is on the left lens in the first mask.

```sh
./goose-shot game/signal --draft --at f0,f12 --stills build/lamps
./goose-shot game/signal --draft --at f0,f12 --pass object --stills build/mattes
./goose-shot direction build/lamps --mask build/mattes --mask-at 98,82
```

With this camera the lens covers about 2.57% of the frame. Its mean
relative luminance rises from 0.062 to 0.794. At frame 12 its mean
display RGB is about (253,231,106). This test of the lit pose passes.

```sh
./goose-shot direction build/lamps/f000012.png --mask build/mattes/f000012.png \
    --mask-at 98,82 --area 0.02:0.03 --center-x 0.28:0.34 \
    --luminance 0.70:0.90 --color FDE76A:12 --out build/lit-review
```

Apply the same lighting and color brief to both frames to see a
deliberate failure. Only frame zero falls outside the targets.

```sh
./goose-shot direction build/lamps --mask build/mattes --mask-at 98,82 \
    --luminance 0.70:0.90 --color FDE76A:12 --out build/lamp-review
```

The versioned JSON on stdout lists the input file, frame number,
`measurements` and `findings` for each pose. A finding gives the metric,
expected range or color, observed value and reason. Exit codes are 0 for
success, 3 for unmet targets and 2 for invalid inputs. Use `--out` with
a new or empty directory. Review PNGs dim excluded pixels and mark the
selected bounds and centroid in cyan for measurements, green for passing
targets and red for failures. An empty selection has no markers.

## Choose a selection

- The default measures every RGB pixel, including RGB under transparent
  pixels. Limit any selection with `--region X,Y,W,H`, measured from
  the upper left. For example, `--region 90,76,15,12` on frame 12 samples
  the middle of the lamp without a mask.
- `--alpha` uses the image's own alpha as a fractional weight. Use this
  for [transparent sprites](images.md#transparent-sprites). Choose either
  alpha or an external mask.
- `--mask PATH` takes grayscale coverage, from 0 for excluded to 255 for
  fully selected. A mask's alpha is ignored. A single mask is reused on
  every frame. A directory must have the same frame numbers as the input.
  Source and mask must have identical dimensions.
- Add `--mask-at X,Y` to sample an RGB key in the **first** mask and
  select that exact color across the sequence. Use `--pass object --spp 1`
  with a closed shutter and one-to-one framing. Mixed edge colors from
  multisampling can drop out. Instance colors depend on slot order and
  can collide. Check the selection in the review image. For named,
  sample-weighted coverage, use a grayscale matte from
  [Cryptomatte](layers.md).

## Define the targets

All limits are inclusive. Supply only the targets that describe this
shot. An empty selection has zero area. Its other measurements are null,
which fails any requested target for an unavailable measurement. For
example, frame 5 of Pickup intentionally goes blank. Test it separately.

```sh
./goose-shot game/pickup --transparent --at f0,f5 --stills build/gems
./goose-shot direction build/gems/f000000.png --alpha --area 0.08:0.15 --center-x 0.4:0.6
./goose-shot direction build/gems/f000005.png --alpha --area 0:0
```

| Target | Measurement |
| --- | --- |
| `--area LOW:HIGH` | Sum of weights divided by **full-frame** area, even for a region. `coverage_px` is the weighted pixel count. |
| `--center-x LOW:HIGH`, `--center-y LOW:HIGH` | Weighted pixel-center coordinates divided by full width or height. The first pixel center is (0.5,0.5). Bounds include every nonzero weight. |
| `--luminance LOW:HIGH` | Weighted mean relative luminance from 0 to 1 after sRGB decoding. |
| `--shadows LOW:HIGH`, `--highlights LOW:HIGH` | Fractions of selected weight below 0.05 and above 0.90 relative luminance respectively. |
| `--color RRGGBB:TOLERANCE` | Weighted mean of encoded sRGB bytes. Each unrounded channel must be within the specified number of levels of the target. |

Measurements use all selected pixels. For luminance, sRGB decoding is
followed by Rec. 709 weights of 0.2126, 0.7152 and 0.0722. This measures
the display image after grading. Profiles are ignored. Linear diagnostic
maps, HDR lighting and perceptual color differences need separate
interpretation. Small masks and low sample counts can make highlights
noisy. Compare shots at matched sampling, grade and resolution.

Run `python3 tests/art_direction.py` for known-color fixtures, fractional
coverage, a moving mask and the intentional blink.
