# Goose Shot and Bloodshot on one Linux host

**[Direct lighting, filmmaking and builds at 78ef118](78ef118.md)** · [Interactive comparison](https://mewhhaha.github.io/goose-shot/#performance)

With one point light, [1080p shaded frames](78ef118.md#direct-lighting) were
**12.18× to 18.29× faster** than Bloodshot after warm-up. With setup
included, 7 of 8 cases reached 10×. Both depth passes agreed on all
hits and misses.

[Eight 1080p Celadon frames](78ef118.md#camera-move) reached **1.75×**
with independent light paths and **11.35×** with shared paths.
Sharing can soften shadows and reflections.
[Frame 57 on its own](78ef118.md#single-frame) reached 2.25× and 12.07×.

The [build test](78ef118.md#build-and-delivery) measured 1.243 seconds with an empty
compiler cache and 1.023 seconds after a material change. The separate
[launcher comparison](78ef118.md#launching-game-films) shows what caching
compiled Wasm saves on three unchanged game films.

## Check the 10× target

Run these commands from the repository root with Python 3 to recalculate
the ratios from the recorded frame times. Each command checks all eight
shaded cases. Add `--per-launch` to check all 40 pairs individually.
The first-frame checks return status 1 when a case misses the target.

```sh
python3 bench/check_speed.py bench/results/pottery-78ef118.json bench/results/skyline-78ef118.json
python3 bench/check_speed.py --first-frame bench/results/pottery-78ef118.json bench/results/skyline-78ef118.json
```

## Reproduce the measurements

- [Build the native Bloodshot reference](../bloodshot/README.md) and [time both renderers](../README.md#timing-and-checks).
- [Replay the float images](../README.md#replay-pixel-checks-without-a-bloodshot-build) with just Goose Shot and the measured mesh.
- [Time compilation and edits](../README.md#film-builds-and-iteration) or [compare film delivery](../README.md#time-the-celadon-port).
- [Audit preview quality](../README.md#audit-the-preview-on-five-films) against higher-sample renders.

## Other studies

| Question | Measurements |
| --- | --- |
| Does direct lighting reach 10× at 4K or with interpolation off? | [4K](3cd92af.md#4k-on-four-cpus) and [per-sample shading](78ef118.md#per-sample-shading-at-1080p) |
| What does splitting lens samples across workers save? | [Seven previews with depth of field](d6961a5.md#small-previews-with-depth-of-field) |
| What changes at small image sizes? | [Preview setup](122a022.md#preview-setup) and [matching sample positions](../bloodshot/center.md) |
| Where does coverage differ? | [The 4K Pottery edge pixel](2b1e303.md#4k-on-four-cpus) |
| What changes in a finished image? | [Celadon comparisons](celadon.md), [lighting preview](preview.md) and [noise filtering](c2af749.md#preview-quality) |
| How much time does dense skin export take? | [Footfall and a four-joint sphere](skin-export.md) |
| What does caching save on a sequence? | [Geometry, models and textures across 48 frames](inputs.md) |

## Earlier runs

[Direct lighting, filmmaking and builds at d6961a5](d6961a5.md) · [Film delivery at dc6e50d](dc6e50d.md) · [Direct lighting and camera motion at 3cd92af](3cd92af.md) · [2b1e303](2b1e303.md) · [98e2868](98e2868.md) · [4c8902f](4c8902f.md) · [122a022](122a022.md) · [c2af749](c2af749.md) · [dc48efa](dc48efa.md) · [ed2be70](ed2be70.md) · [First comparison](first-run.md)
