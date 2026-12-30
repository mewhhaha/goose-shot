# Goose Shot 3cd92af and Bloodshot on the CPU

All eight direct-light cases at 1920 × 1080 reached 10× after warm-up.
Shaded frames were **11.81× to 20.76× faster** than Bloodshot on one
or four CPUs. Seven of the eight cases also reached 10× with setup.
One-sample Skyline on four CPUs reached 9.90× on the first frame.

[Goose Shot 3cd92af](https://github.com/mewhhaha/goose-shot/tree/3cd92af3b7f26ea8ae91cca6eb4f6105c069200d)
uses [goose-to-wasm](https://github.com/mewhhaha/goose-to-wasm/releases/tag/v2026.6-35)
and [wtime](https://github.com/mewhhaha/wtime/releases/tag/v0.18.59) on
Linux x86-64. The reference is
[Bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1)
with its native SIMD CPU renderer. Both ran on the same AMD EPYC 9V74
with identical logical CPU sets. The machine limits the process group
to four CPU equivalents. The [comparison protocol](../README.md#what-runs)
defines the scenes, build flags, sample counts and acceptance limits.

## Direct light at 1920 × 1080

Each engine reads the same indexed geometry. Pottery has 21,026 triangles
and Skyline has 59,774. The camera and one point light remain fixed.
We alternated which engine started first over five pairs of fresh processes
per case. Both engines recompute pixel visibility for every frame.

The time columns show medians of 15 warm renders, three from each launch.
The final column compares the medians of five setup-plus-first-render
times, one per launch. These timings exclude file I/O, grading and encoding.
Speedups divide Bloodshot's median by Goose Shot's median.

| Scene | CPUs | Pass | Bloodshot | Goose Shot | Warm speedup | First frame speedup |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| Pottery | 1 | Depth | 440.08 ms | 14.57 ms | 30.20× | 25.00× |
| Pottery | 1 | 1 spp | 1,419.42 ms | 68.36 ms | 20.76× | 19.66× |
| Pottery | 1 | 4 spp | 5,145.08 ms | 261.89 ms | 19.65× | 19.23× |
| Pottery | 4 | Depth | 123.04 ms | 7.26 ms | 16.94× | 11.67× |
| Pottery | 4 | 1 spp | 385.49 ms | 24.75 ms | 15.57× | 14.18× |
| Pottery | 4 | 4 spp | 1,462.91 ms | 84.57 ms | 17.30× | 15.27× |
| Skyline | 1 | Depth | 580.70 ms | 26.97 ms | 21.54× | 18.71× |
| Skyline | 1 | 1 spp | 1,552.97 ms | 112.53 ms | 13.80× | 11.90× |
| Skyline | 1 | 4 spp | 6,123.58 ms | 404.41 ms | 15.14× | 13.77× |
| Skyline | 4 | Depth | 168.36 ms | 10.73 ms | 15.69× | 11.39× |
| Skyline | 4 | 1 spp | 449.73 ms | 38.09 ms | 11.81× | 9.90× |
| Skyline | 4 | 4 spp | 1,759.97 ms | 124.30 ms | 14.16× | 11.68× |

[Pottery trials](pottery-3cd92af.json) · [Skyline trials](skyline-3cd92af.json)

On the first frame of one-sample Skyline with four CPUs, the median
was **77.90 ms** for Goose Shot and **770.87 ms** for Bloodshot.
With the scene prepared, those times fell to 38.09 ms and
449.73 ms. The raw files include every setup, first frame and warm frame.
Times vary between launches on this shared host.

Goose Shot now checks shadow coverage before evaluating a span's
lighting. It can reuse a previous blocker as the first candidate in
the same shadow cell. Each sample still tests its own ray. Flat, rough,
untextured surfaces can use interpolation for the smooth lighting term.

All 120 full-resolution buffers matched their own engine's
[earlier hashes](2b1e303.md). Both engines agreed on every hit and
miss in the two 1080p depth passes. Linear RGB agreement at one and
four samples was 48.78 and 56.32 dB PSNR on Pottery and 40.43 and
51.00 dB on Skyline. The engines use different subpixel positions.

## Verify and reproduce

Check the raw observations in this checkout with Python 3.

```sh
python3 bench/check_speed.py bench/results/{pottery,skyline}-3cd92af.json
python3 bench/check_speed.py --first-frame bench/results/{pottery,skyline}-3cd92af.json
```

The first command should pass. The second exits with status 1 and
identifies the case below 10×. To time new renders, follow the
[build steps](../README.md#build-and-run) and
[build Skyline](../README.md#architectural-study). With the
`3cd92af` sources, run these Bash commands from the repository root.
Adjust the CPU IDs if needed.

```sh
./scripts/build bench/render.goose build/render-3cd92af
for mesh in build/skyline.mesh build/bloodshot/pottery.mesh; do
    python3 bench/compare.py --renderer build/render-3cd92af --mesh "$mesh" \
        --size 1920x1080 --launches 5 --trials 3 --cores 1 4 --cpus 0,1,2,3 \
        --modes depth rgb --spp 1 4 --json "build/$(basename "$mesh" .mesh)-3cd92af.json"
done
```

In a current checkout, check the output of a new Goose Shot binary with
[replay](../README.md#replay-pixel-checks-without-a-bloodshot-build)
and the generated meshes and saved reports.

```sh
python3 bench/replay.py --renderer build/render-3cd92af bench/results/{pottery,skyline}-3cd92af.json
```
