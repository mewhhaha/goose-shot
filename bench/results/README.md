# Goose Shot and Bloodshot on one Linux host

**[Direct lighting at d6961a5](d6961a5.md)**

On the [1080p direct-light test](d6961a5.md#direct-lighting), shaded
frames were **12.40× to 19.51× faster** than Bloodshot after warm-up.
Seven of eight cases reached 10× with setup included. The two depth passes agreed on all hits and misses.

The [Celadon film test at dc6e50d](dc6e50d.md) includes process launch,
two area lights, five bounces, denoising and PNG delivery. The 1080p
camera move reached **1.84×** with independent light paths and **11.47×**
in preview. Sharing paths can soften fine detail.

## Check the 10× target

Run these commands from the repository root with Python 3 to recalculate
the ratios from the recorded frame times. Each command checks all eight
shaded cases. Add `--per-launch` to check all 40 pairs individually.
The first-frame checks return status 1 when a case misses the target.

```sh
python3 bench/check_speed.py bench/results/pottery-d6961a5.json bench/results/skyline-d6961a5.json
python3 bench/check_speed.py --first-frame bench/results/pottery-d6961a5.json bench/results/skyline-d6961a5.json
```

## Reproduce the measurements

- [Build the native Bloodshot reference](../bloodshot/README.md) and [time both renderers](../README.md#timing-and-checks).
- [Replay the float images](../README.md#replay-pixel-checks-without-a-bloodshot-build) with just Goose Shot and the measured mesh.
- [Time compilation and edits](../README.md#film-builds-and-iteration) or [compare film delivery](../README.md#time-the-celadon-port).
- [Audit preview quality](../README.md#audit-the-preview-on-five-films) against higher-sample renders.

## Other studies

| Question | Measurements |
| --- | --- |
| Does direct lighting reach 10× at 4K or with interpolation off? | [4K](3cd92af.md#4k-on-four-cpus) and [per-sample shading](3cd92af.md#per-sample-shading-at-1080p) |
| What changes at small image sizes? | [Preview setup](122a022.md#preview-setup) and [matching sample positions](../bloodshot/center.md) |
| Where does coverage differ? | [The 4K Pottery edge pixel](2b1e303.md#4k-on-four-cpus) |
| What changes in a finished image? | [Celadon comparisons](celadon.md), [lighting preview](preview.md) and [noise filtering](c2af749.md#preview-quality) |
| What does caching save on a sequence? | [Geometry, models and textures across 48 frames](inputs.md) |

## Earlier runs

[Film delivery at dc6e50d](dc6e50d.md) · [Direct lighting and camera motion at 3cd92af](3cd92af.md) · [2b1e303](2b1e303.md) · [98e2868](98e2868.md) · [4c8902f](4c8902f.md) · [122a022](122a022.md) · [c2af749](c2af749.md) · [dc48efa](dc48efa.md) · [ed2be70](ed2be70.md) · [First comparison](first-run.md)
