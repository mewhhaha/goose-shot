# Celadon with full and shared lighting

The [repeat with 4c8902f](4c8902f.md#five-bounces-and-two-area-lights)
reproduced the same images with the revised renderer. At 1080p the
full-rate render was 2.11× faster than Bloodshot and the optional preview
was 11.36× faster.

[Goose Shot 1ed5419](https://github.com/mewhhaha/goose-shot/tree/1ed54194c1538d403750a2d6abdf2352ea2be5e8)
renders the [Celadon port](../../docs/from-bloodshot.md) at two shading rates.
Both modes trace the same camera samples, including depth of field.
The optional preview shares lighting across similar neighboring surfaces.
It trades shadow and reflection detail for fewer light paths.

## Time from launch to PNG

Each number is the median of three fresh processes on the same four
logical CPUs of an AMD EPYC 9V74. The order rotates after each trial.
Each film renders frame 57 with a stationary shutter, four camera samples
per pixel, a five-bounce limit and two area lights. All three PNGs for
each mode at each resolution were byte-identical across repeats.

| Size | Bloodshot | Full rate | Shared | Full vs Bloodshot | Shared vs Bloodshot | Shared vs full |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 3.614 s | 0.887 s | 0.217 s | 4.07× | 16.62× | 4.08× |
| 1920 × 1080 | 13.371 s | 6.791 s | 1.140 s | 1.97× | 11.73× | 5.96× |

Full rate is the Goose Shot default. Its PNG matched the
[previous full-rate run](celadon-c2af749.json) at both resolutions.
Each mode uses seed 191 and applies a 0.95-strength denoiser. Full rate
uses range 0.3 and three passes. The preview uses a maximum block size
of 4, range 0.65 and four passes. All filtering and encoding time counts.

[Bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1)
uses CPU tracing with a Vulkan presentation stage through SwiftShader.
It produces RGBA. Goose Shot produces RGB. The engines use different
materials, lens sampling, filtering and grading. These numbers measure
the complete workflows. See the [direct-light comparison](122a022.md)
for independent linear-buffer measurements with matched geometry.

## 1080p image agreement

Each link opens the original 1080p PNG. The reference is the
[48-sample Goose Shot gallery render](../../docs/gallery/celadon.png)
of the same pose. Errors use all 6,220,800 displayed RGB channels on a
0 to 255 scale. Higher PSNR means lower squared error.

| Four-sample mode | Mean absolute error | RMS error | Maximum error | PSNR |
| --- | ---: | ---: | ---: | ---: |
| [Full rate](celadon/goose_shot-1920x1080.png) | 0.914 | 2.824 | 217 | 39.11 dB |
| [Shared lighting](celadon/preview-1920x1080.png) | 1.249 | 3.263 | 204 | 37.86 dB |

The reference has its own sampling noise and uses a single denoise pass.
The preview can show larger noise patches because several pixels share
a light path. Thin highlights and shadow edges can soften. These numbers
cover one frame. They do not measure motion across a sequence or image
agreement with Bloodshot.

## Verification

[Raw timings and hashes](celadon-1ed5419.json) · [RGB errors](quality-1ed5419.json) · [Reproduction steps](../README.md#include-shared-lighting)

Recheck the published preview images with Python and FFmpeg from the
repository root. This command needs neither compiler.

```sh
python3 bench/check_celadon.py bench/results/celadon --report bench/results/celadon-1ed5419.json
```
