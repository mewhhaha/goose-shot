# Five-bounce lighting preview

[Goose Shot d67133b](https://github.com/mewhhaha/goose-shot/tree/d67133bab8d414bb0141335a6aa8bfb05e52e81d)
rendered a 1080p PNG of [Celadon](../../docs/from-bloodshot.md) in
**1.098 seconds with `--preview`** and 5.751 seconds with independent
lighting at every sample. The corresponding
[Bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1)
film took 13.453 seconds. Full shading reached 2.34× and the preview reached
12.25×. Large untextured surfaces in this shot let many pixels share
lighting. Transmission, sharp reflections and texture maps limit reuse.

## Time from launch to PNG

These are medians of five fresh processes per mode on the same four
logical CPUs of an AMD EPYC 9V74. The launch order rotated each trial.
All five PNGs had identical hashes within each mode at each size.
The [raw results](celadon-d67133b.json) include timings, scene hashes,
executable hashes, trial order and image hashes.

| Resolution | Bloodshot | Full rate | Preview | Full vs Bloodshot | Preview vs Bloodshot |
| --- | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 3.217 s | 0.737 s | 0.180 s | 4.37× | 17.84× |
| 1920 × 1080 | 13.453 s | 5.751 s | 1.098 s | 2.34× | 12.25× |

Both films rendered frame 57 with two area lights, four camera samples per
pixel, five bounces and a closed shutter. CPU tracing, setup, filtering,
grading, encoding and file output are included. Bloodshot uses SwiftShader
for Vulkan presentation and writes RGBA. Goose Shot writes RGB. The
material models, lens samples, filters and grades differ between engines.
The [direct-light tests](2b1e303.md) compare linear buffers separately.

## Image agreement

The [reference](../../docs/gallery/celadon.png) is a 48-sample Goose Shot
render of the same pose. The [image check](quality-d67133b.json) measures
all 6,220,800 displayed RGB channels at 1080p, with values from 0 to 255.
The previous shared preview used the same block size and filter settings.

| Four-sample image | Mean absolute error | RMS error | Maximum error | PSNR |
| --- | ---: | ---: | ---: | ---: |
| [Full rate](celadon/goose_shot-1920x1080.png) | 0.914 | 2.824 | 217 | 39.11 dB |
| [Earlier preview](celadon/preview-1920x1080.png) | 1.249 | 3.263 | 204 | 37.86 dB |
| [Balanced preview](celadon/preview-d67133b.png) | 1.004 | 2.674 | 198 | 39.59 dB |

The [preset](../../docs/films.md#preview-indirect-lighting) samples opposite
pairs on the lens and spreads a block's light samples across each panel.
It reduced mean absolute error by 20% compared with the
[earlier preview](quality-2b1e303.json). Full shading still had lower
mean absolute error. The preview had lower squared error here, but can
soften shadows, smooth fine detail and change the shape of defocused
highlights. The reference itself has noise and uses a different filter.

![Celadon rendered using the full-resolution lighting preview](celadon/preview-d67133b.png)

## Reproduce the comparison

Use the [Celadon setup](../README.md#time-the-celadon-port) with the
linked revisions. Adjust the CPU list to the host.

```sh
./scripts/build examples/celadon.goose
taskset -c 0-3 python3 bench/time_celadon.py "$BLOODSHOT" --trials 5 \
    --include-preview --save-images build/celadon-test >build/celadon-test.json
python3 bench/check_celadon.py build/celadon-test --report build/celadon-test.json
```

To check the published PNGs directly, run this from the current checkout
with Python 3 and FFmpeg.

```sh
python3 bench/check_celadon.py bench/results/celadon \
    --preview-image bench/results/celadon/preview-d67133b.png \
    --report bench/results/celadon-d67133b.json | cmp - bench/results/quality-d67133b.json
```
