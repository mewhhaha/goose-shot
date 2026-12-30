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

## 4K on four CPUs

At 3840 × 2160 all four shaded cases passed 10× with setup included.
The first-frame ratio ranged from **12.28× to 16.71×**. Warm
ratios ranged from **15.47× to 19.79×**. We used the same geometry,
cameras, lighting and acceptance limits. Each engine ran three fresh
processes per case with two timed frames each. The table compares
the median of six warm renders and the median of three first frames.

| Scene | CPUs | Pass | Bloodshot | Goose Shot | Warm speedup | First frame speedup | Image agreement |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Pottery | 4 | Depth | 503.16 ms | 16.46 ms | 30.56× | 19.30× | 1 mask difference |
| Pottery | 4 | 1 spp | 1,581.25 ms | 83.77 ms | 18.88× | 15.95× | 50.84 dB |
| Pottery | 4 | 4 spp | 5,777.08 ms | 291.94 ms | 19.79× | 16.71× | 56.21 dB |
| Skyline | 4 | Depth | 644.78 ms | 25.36 ms | 25.42× | 18.19× | 0 mask differences |
| Skyline | 4 | 1 spp | 1,868.15 ms | 120.77 ms | 15.47× | 12.28× | 43.42 dB |
| Skyline | 4 | 4 spp | 6,869.78 ms | 380.62 ms | 18.05× | 14.70× | 53.48 dB |

[Pottery 4K trials](pottery-4k-3cd92af.json) · [Skyline 4K trials](skyline-4k-3cd92af.json)

All 36 buffers matched their own renderer's [previous 4K results](2b1e303.md#4k-on-four-cpus).
Skyline's depth passes agreed on all 8,294,400 hits and misses.
On Pottery, pixel `(917, 719)` at the left edge of the floor was the
only disagreement. Goose Shot recorded a hit and Bloodshot recorded
a miss. The [double-precision check](2b1e303.md#4k-on-four-cpus)
places the ray about 0.0001 pixel inside the floor.

## Per-sample shading at 1080p

With `--exact`, Goose Shot evaluates the material and lighting at every
lit sample. It still rasterizes primary visibility. This test used three
launches per case with two timed frames each. We checked all 48 linear
RGB hashes against each renderer's [earlier per-sample results](2b1e303.md#per-sample-shading-at-1080p).
Every buffer matched. **7 of 8** cases reached 10× warm and
**5 of 8** reached it with setup included. At one sample on four
CPUs, Skyline measured 8.59× after warm-up. Its median rose from
47.57 ms in the earlier test to 51.30 ms here, while Bloodshot's
median fell from 472.37 to 440.50 ms. Both effects reduce the ratio.

| Scene | CPUs | Pass | Bloodshot | Goose Shot | Warm speedup | First frame speedup | Image agreement |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Pottery | 1 | 1 spp | 1,322.93 ms | 96.17 ms | 13.76× | 15.32× | 48.78 dB |
| Pottery | 1 | 4 spp | 5,208.99 ms | 389.52 ms | 13.37× | 13.42× | 56.32 dB |
| Pottery | 4 | 1 spp | 411.51 ms | 34.06 ms | 12.08× | 12.15× | 48.78 dB |
| Pottery | 4 | 4 spp | 1,495.35 ms | 121.70 ms | 12.29× | 11.71× | 56.32 dB |
| Skyline | 1 | 1 spp | 1,596.16 ms | 128.88 ms | 12.38× | 9.64× | 40.43 dB |
| Skyline | 1 | 4 spp | 6,184.81 ms | 490.85 ms | 12.60× | 12.52× | 51.00 dB |
| Skyline | 4 | 1 spp | 440.50 ms | 51.30 ms | 8.59× | 8.36× | 40.43 dB |
| Skyline | 4 | 4 spp | 1,754.74 ms | 154.29 ms | 11.37× | 9.80× | 51.00 dB |

[Pottery per-sample trials](pottery-exact-3cd92af.json) · [Skyline per-sample trials](skyline-exact-3cd92af.json)

## First frames across Goose builds

In paired tests on four CPUs, Goose Shot 3cd92af was faster on the first
frame than [2b1e303](2b1e303.md) in all eight cases. We alternated launch
order and compared medians of 12 fresh processes per build. Every pair
produced identical linear RGB. These times include setup and one
exposure. They exclude loading the mesh and writing the result to disk.

| Scene | Pixels | Samples | 2b1e303 | 3cd92af | Speedup |
| --- | --- | ---: | ---: | ---: | ---: |
| Pottery | 1920 × 1080 | 1 | 47.98 ms | 41.00 ms | 1.17× |
| Pottery | 1920 × 1080 | 4 | 108.11 ms | 96.41 ms | 1.12× |
| Skyline | 1920 × 1080 | 1 | 81.23 ms | 77.36 ms | 1.05× |
| Skyline | 1920 × 1080 | 4 | 175.55 ms | 161.31 ms | 1.09× |
| Pottery | 320 × 180 | 1 | 17.84 ms | 16.64 ms | 1.07× |
| Pottery | 320 × 180 | 4 | 22.72 ms | 21.15 ms | 1.07× |
| Skyline | 320 × 180 | 1 | 40.79 ms | 37.50 ms | 1.09× |
| Skyline | 320 × 180 | 4 | 48.14 ms | 46.02 ms | 1.05× |

[1080p trials](setup-3cd92af.json) · [320 × 180 trials](small-setup-3cd92af.json)

The smaller runs measure improvements between Goose builds. In a separate
[comparison with Bloodshot](122a022.md#preview-setup), the one-sample
Skyline preview missed the image threshold at 320 × 180. The
[matched-sample test](../bloodshot/center.md) isolates the effect of
the different sample positions.

## Five bounces and two area lights

[Celadon](../../docs/from-bloodshot.md) measures the full time from
film launch through PNG output. Both engines render frame 57 at 0.95
seconds with four spatial samples per pixel and zero shutter angle.
Each time is the median of five launches on four CPUs. We rotated the
three commands' starting order. Full-rate shading traces an independent
path per camera sample. The [preview preset](../../docs/films.md#preview-indirect-lighting)
shares light paths across similar nearby surfaces.

| Resolution | Bloodshot | Full rate | Preview | Full vs Bloodshot | Preview vs Bloodshot |
| --- | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 2.991 s | 0.686 s | 0.170 s | 4.36× | 17.61× |
| 1920 × 1080 | 11.360 s | 4.901 s | 0.947 s | 2.32× | 11.99× |

The two engines use different material models, lens samples, grades
and filters. Bloodshot uses SwiftShader for Vulkan presentation here.
Every PNG matched the corresponding output from the [previous run](preview.md).
At 1080p, mean absolute channel error against the 48-sample Goose Shot
[gallery still](../../docs/gallery/celadon.png) was 0.914 for
[full shading](celadon/goose_shot-1920x1080.png) and 1.004 for
[preview](celadon/preview-d67133b.png) on a 0–255 scale. Shared paths
can soften shadows, reflections and small details.

[Raw trials](celadon-3cd92af.json) · [Display errors](quality-3cd92af.json) · [Preview quality on five films](../README.md#audit-the-preview-on-five-films)

## Moving camera over eight frames

To check the cost of a sequence, we rendered frames 50 through 57
from one process per film. The camera moves through the lift, and
two area lights illuminate the cup. Every frame uses four spatial
samples, five bounces and a closed shutter. Full-rate shading traces
independent paths. The optional preview shares nearby paths.

The table reports total wall time for eight finished PNGs on four
CPUs, including startup, shading, grading, filtering and writing. Each
number is the median of three launches, with each mode going first once.
The [timing script](../time_celadon.py) comes from [aa7517f](https://github.com/mewhhaha/goose-shot/tree/aa7517f7e4abf15061fc7ac59aa4273f9c0809b9).
It runs the same two film binaries used for the separate frame 57 test.

| Resolution | Bloodshot | Full rate | Preview | Full vs Bloodshot | Preview vs Bloodshot |
| --- | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 10.084 s | 5.263 s | 1.264 s | 1.92× | 7.98× |
| 1920 × 1080 | 78.104 s | 41.345 s | 7.992 s | 1.89× | 9.77× |

At 1080p the median time per frame was 9.763 seconds
for Bloodshot, 5.168 for full shading and
0.999 for the preview. Multi-frame rendering
spreads startup over more images. The single-frame ratio does not predict
the sequence ratio.

The [batch checks](../check_move.py) covered 144 PNGs. Each batch
contained eight distinct images. All repeated sequences were byte-identical.
For each resolution and mode, the last frame matched the individually
rendered PNG. We compare repeatability within each mode because the
two engines use different materials and display transforms.

### Image error during the lift

For a separate quality check we rendered all eight poses at 640 × 360
with 48 samples per pixel and five bounces in Goose Shot. The first
column of errors is the mean absolute difference from these references
in displayed RGB values from 0 to 255. The second compares the change
at each pixel between consecutive frames with the change in the
reference. It covers seven frame pairs. Lower values are closer to the
reference. Fine edges, noise and blur can all affect this measure.

| Goose Shot mode | Image error | Error in frame-to-frame changes |
| --- | ---: | ---: |
| Full rate | 0.916 | 0.567 |
| Preview | 1.247 | 0.645 |

[Batch timings and SHA-256 hashes](celadon-move-3cd92af.json) · [Frame errors](move-quality-3cd92af.json) · [Reproduction commands](../README.md#time-the-camera-move)

## Build and delivery

The [Pottery CLI comparison](cli-3cd92af.json) uses fresh Goose Shot
measurements and reuses the [earlier Bloodshot CLI observations](cli-c2af749.json)
on this host. The cold build starts with an empty compiler cache.
It is a single measurement. The remaining rows show medians of three
launches. The operating system's file cache was left intact. Both
tools build a complete film. The linters check different scene properties.
The PNG rows include process launch, scene setup, display and file writing.

| Operation | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: |
| First build with empty compiler cache | 62.108 s | 0.574 s | 108.20× |
| Rebuild unchanged | 2.310 s | 0.047 s | 49.15× |
| Rebuild after a roughness edit | 7.651 s | 0.530 s | 14.44× |
| Validate 60 poses | 0.019 s | 0.014 s | 1.36× |
| Write a PNG at 1 spp | 6.590 s | 0.122 s | 54.02× |
| Write a PNG at 4 spp | 7.597 s | 0.156 s | 48.70× |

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

Follow the [film comparison setup](../README.md#time-the-celadon-port)
before timing Celadon. Set `BLOODSHOT` to the root of your Bloodshot checkout.
The second command checks the two published 1080p renders against the
48-sample reference, independently of the timing run.

```sh
taskset -c 0-3 python3 bench/time_celadon.py "$BLOODSHOT" --trials 5 \
    --include-preview --save-images build/celadon-test >build/celadon-test.json
python3 bench/check_celadon.py bench/results/celadon \
    --preview-image bench/results/celadon/preview-d67133b.png \
    --report bench/results/celadon-3cd92af.json | cmp - bench/results/quality-3cd92af.json
```

Reproduce the two additional comparisons with the same executables.

```sh
for mesh in build/skyline.mesh build/bloodshot/pottery.mesh; do
    study=$(basename "$mesh" .mesh)
    python3 bench/compare.py --renderer build/render-3cd92af --mesh "$mesh" \
        --size 1920x1080 --exact --launches 3 --trials 2 --cores 1 4 --cpus 0,1,2,3 \
        --modes rgb --spp 1 4 --json "build/$study-exact-3cd92af.json"
    python3 bench/compare.py --renderer build/render-3cd92af --mesh "$mesh" \
        --size 3840x2160 --launches 3 --trials 2 --cores 4 --cpus 0,1,2,3 \
        --modes depth rgb --spp 1 4 --json "build/$study-4k-3cd92af.json"
done
```

To compare first frames with [2b1e303](https://github.com/mewhhaha/goose-shot/tree/2b1e303a59dde20fde17bfbb075d5b4b12907e3b),
build each renderer against its own source tree.

```sh
export PATH="$PWD/.tools/goose-to-wasm-v2026.6-35/bin:$PWD/.tools/wtime-v0.18.59:$PATH"
for rev in 2b1e303 3cd92af; do
    mkdir -p "build/src-$rev"
    git archive "$rev" src scripts bench | tar -x -C "build/src-$rev"
    (cd "build/src-$rev" && scripts/build bench/render.goose "../render-$rev")
done
for size in 1920x1080 320x180; do
    taskset -c 0-3 python3 bench/compare_setup.py build/render-2b1e303 build/render-3cd92af \
        build/bloodshot/pottery.mesh build/skyline.mesh --size "$size" --launches 12
done
```

See the [film build and iteration instructions](../README.md#film-builds-and-iteration)
to time the compiler and complete PNG delivery.
