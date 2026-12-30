# Filmmaking on four CPUs at dc6e50d

Rendering, grading and saving eight consecutive 1080p frames of
[Celadon](../../examples/celadon.goose) took **4.856 seconds per frame**
in full shading and **0.778 seconds per frame** in preview.
[Bloodshot](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1)
took 8.919 seconds per frame. The speedups were **1.84×** and
**11.47×** respectively. The [preview preset](../../docs/films.md#preview-indirect-lighting)
shares light paths, which can soften fine detail.

[Goose Shot dc6e50d](https://github.com/mewhhaha/goose-shot/tree/dc6e50db59fb4eabedfef9757be131138ef9f90b)
uses [goose-to-wasm](https://github.com/mewhhaha/goose-to-wasm/releases/tag/v2026.6-35)
and [wtime](https://github.com/mewhhaha/wtime/releases/tag/v0.18.59). This
revision parallelizes the display transform and reduces work in the
denoiser and PNG encoder. Its raw lighting benchmark executable is
byte-identical to [3cd92af](3cd92af.md), which covers direct lighting,
4K, primary visibility, shadow accuracy and startup.

## Camera move

We timed both films on an AMD EPYC 9V74 running Linux, using the same
four logical CPUs. Bloodshot uses its native SIMD CPU renderer with
SwiftShader for Vulkan presentation. The [port](../../docs/from-bloodshot.md)
uses the same moving camera, two area lights, four samples per pixel,
five bounces and zero shutter angle. The films differ in material models,
lens samples, noise filtering and color treatment.

The [timer](../time_celadon.py) counts wall time from process launch
through writing the last PNG, including scene setup and display processing.
Both programs were already compiled. Each result is the median of three
launches, with each mode going first once at each resolution. Each launch
renders frames 50 through 57 in order. The table gives totals for eight frames.

| Resolution | Bloodshot | Full rate | Preview | Full vs Bloodshot | Preview vs Bloodshot |
| --- | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 10.399 s | 5.568 s | 1.171 s | 1.87× | 8.88× |
| 1920 × 1080 | 71.352 s | 38.850 s | 6.221 s | 1.84× | 11.47× |

[Raw sequence measurements](celadon-move-dc6e50d.json) · [Run the comparison](../README.md#time-the-camera-move)

## Single frame

Starting each film for frame 57 alone gives different ratios. In the
batch test the film spreads its startup cost across all eight frames.
Both tests used the same two film executables and identical render settings.

| Resolution | Bloodshot | Full rate | Preview | Full vs Bloodshot | Preview vs Bloodshot |
| --- | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 3.106 s | 0.701 s | 0.159 s | 4.43× | 19.49× |
| 1920 × 1080 | 12.686 s | 5.346 s | 0.955 s | 2.37× | 13.28× |

[Single-frame trials](celadon-dc6e50d.json) · [Run the comparison](../README.md#include-shared-lighting)

## Image checks

All 144 images from the sequence trials and 18 from the still trials
matched the corresponding PNGs from [the previous version](3cd92af.md#moving-camera-over-eight-frames)
byte for byte. Every batch had eight distinct frames. Frame 57 matched
the standalone render in all six combinations of mode and resolution.

For each of the eight 640 × 360 poses we also rendered a 48-sample
Goose Shot reference. The first column measures mean absolute RGB error
on a 0–255 scale. The second compares the change at each pixel between
adjacent frames with the change in the reference over the same interval.
It includes differences along moving edges and in reflections.

| Mode | Mean error per channel | Mean error in frame-to-frame change |
| --- | ---: | ---: |
| Full rate | 0.916 | 0.567 |
| Preview | 1.247 | 0.645 |

At 1080p, frame 57 measured 0.914 for the [full render](celadon/goose_shot-1920x1080.png)
and 1.004 for [preview](celadon/preview-d67133b.png) against the
[48-sample reference](../../docs/gallery/celadon.png). These comparisons
measure the cost of lower sampling within Goose Shot. They do not measure
visual agreement between engines.

[Frame errors](move-quality-dc6e50d.json) · [Still errors](quality-dc6e50d.json) · [Other films](../README.md#audit-the-preview-on-five-films)

## Build and delivery

The [Pottery benchmark](../README.md#film-builds-and-iteration) compares
fresh Goose Shot measurements with the [recorded Bloodshot observations](cli-c2af749.json)
on this host. The cold build was measured once with an empty compiler cache.
The other rows use medians of three trials. The OS file cache was left
intact. The two linters check different scene properties. Both PNG rows
include process launch, scene setup, display and writing a 1920 × 1080 image.
Both Goose Shot outputs matched the [earlier run](cli-3cd92af.json).

| Operation | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: |
| Empty compiler cache | 62.108 s | 0.531 s | 116.96× |
| Rebuild unchanged | 2.310 s | 0.046 s | 50.22× |
| Rebuild after a roughness edit | 7.651 s | 0.502 s | 15.24× |
| Validate 60 poses | 0.019 s | 0.014 s | 1.36× |
| Write a PNG at 1 spp | 6.590 s | 0.101 s | 65.25× |
| Write a PNG at 4 spp | 7.597 s | 0.164 s | 46.32× |

[Raw CLI measurements](cli-dc6e50d.json) · [Direct lighting](3cd92af.md) · [Benchmark index](README.md)
