# Goose Shot and Bloodshot on one Linux host

**[Direct lighting at d6961a5](d6961a5.md)**

On the [1080p direct-light test](d6961a5.md#direct-lighting), shaded
frames were **12.40× to 19.51× faster** than Bloodshot after warm-up.
Seven of eight cases reached 10× with setup included. The two depth passes agreed on all hits and misses.

## Earlier measurements for dc6e50d and 3cd92af

**[Film timings at dc6e50d](dc6e50d.md)**

For [five-bounce Celadon](dc6e50d.md#camera-move), eight 1080p frames took
4.856 seconds each with full shading and 0.778 seconds each with
shared lighting. The speedups were **1.84×** and **11.47×**.
For a [single launch and one frame](dc6e50d.md#single-frame), the same
settings reached 2.37× and 13.28×. All PNGs matched their earlier
renders. See [the image checks](dc6e50d.md#image-checks) for the effect
of sharing paths on reflections and motion.

The [build test](dc6e50d.md#build-and-delivery) measured 0.531 seconds
with an empty compiler cache and 0.502 seconds after a material change.

**[Direct lighting at 3cd92af](3cd92af.md)**

All eight direct-light cases at 1920 × 1080 reached 10× after warm-up.
Shaded frames were **11.81× to 20.76× faster** than Bloodshot on one
or four CPUs. Seven of the eight cases also reached 10× with setup.
One-sample Skyline on four CPUs reached 9.90× on the first frame.

[At 4K](3cd92af.md#4k-on-four-cpus), all four shaded cases reached 10×
with setup. With [interpolation disabled at 1080p](3cd92af.md#per-sample-shading-at-1080p)
seven of eight warm cases reached 10×. Five reached it with setup.

[Earlier Celadon results](3cd92af.md#moving-camera-over-eight-frames)
measure the same move before improvements to grading, denoising and
PNG output. See the [preview study](preview.md) for stills and error measurements.

[The earlier measurements](2b1e303.md) include a double-precision
check of the single pixel where 4K Pottery coverage differed.
[The previous five-launch comparison](98e2868.md) tested the adaptive
shadow grid. [The earlier run](4c8902f.md) used one process and seven warm
frames per case.

The [input reuse study](inputs.md) compares Goose Shot builds on 48-frame
sequences. Sharing the decoded images reduced the textured preview
from 831 to 717 ms. The control without file inputs was 6% slower.

## Earlier measurements for c2af749

On two 1080p CPU studies, Goose Shot reached **11.94× to 16.64×** the
shaded frame rate of Bloodshot on the pottery scene and
**10.13× to 13.42×** on Skyline. These are steady-state measurements of
direct lighting. **8 of 8** shaded cases reached 10× after warm-up.
**5 of 8** reached it with setup included.
A one-off image, a smaller frame, a new animation pose
or an indirect path has different costs.

The [follow-up on the twelve-film build](122a022.md) reached
11.50× to 17.07× after warm-up with identical 1080p buffers. It also
tests preview setup and reports a one-sample color mismatch on
Skyline at 320 × 180.

Each pair reads the same indexed geometry and normals. The camera, black
environment, single point light, dielectric material, GGX reflection,
IOR 1.5, hard shadows and one lighting bounce match. Both renderers
regenerate visibility for every sample. These timings exclude grading,
denoising, frame history, adaptive sampling and file output.

## Pottery

The study has 21,026 triangles. Each time is the median of seven frames
after one warm-up. For the last column we added preparation and the first
frame for each engine, then divided the Bloodshot time by the Goose Shot
time. That column uses one observation per engine. The other speedups
divide the medians. [Inspect every paired trial](pottery-c2af749.json).

| CPUs | Pass | Bloodshot | Goose Shot | Speedup | First frame speedup |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Depth | 467.47 ms | 19.99 ms | 23.38× | 21.26× |
| 1 | Shaded, 1 spp | 1,497.54 ms | 90.01 ms | 16.64× | 13.33× |
| 1 | Shaded, 4 spp | 5,484.92 ms | 347.50 ms | 15.78× | 15.75× |
| 4 | Depth | 130.44 ms | 8.39 ms | 15.54× | 7.22× |
| 4 | Shaded, 1 spp | 409.90 ms | 34.34 ms | 11.94× | 7.52× |
| 4 | Shaded, 4 spp | 1,542.93 ms | 106.48 ms | 14.49× | 10.37× |

Goose Shot bins projected geometry once for a fixed lens and rasterizes
primary visibility. For a point light it can rule out occlusion of an
entire triangle, test a small set of possible blockers directly or look
up candidates in an angular grid. On flat, rough, untextured triangles
it can interpolate the unshadowed response over a 17-pixel row segment.
Coverage and shadow boundaries are resolved at sample locations.

Bloodshot uses its native SIMD BVH and CPU integrator. Its regular
four-channel output also computes variance. Goose Shot produces RGB.
See the [comparison protocol](../README.md#what-runs) for the sampling
and workload differences.

## A second scene

[Skyline](../scenes/skyline.goose) has 59,774 architectural and landscape
triangles, many overlapping surfaces and fine silhouettes. The image
is a 640 × 360 preview from the benchmark mesh. The [measured
frames](skyline-c2af749.json) are 1920 × 1080.

![Stepped towers and trees above an arcade](skyline.png)

| CPUs | Pass | Bloodshot | Goose Shot | Speedup | First frame speedup |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Depth | 601.71 ms | 30.83 ms | 19.51× | 15.57× |
| 1 | Shaded, 1 spp | 1,770.65 ms | 131.96 ms | 13.42× | 10.53× |
| 1 | Shaded, 4 spp | 6,568.38 ms | 508.38 ms | 12.92× | 13.65× |
| 4 | Depth | 170.80 ms | 12.38 ms | 13.80× | 7.14× |
| 4 | Shaded, 1 spp | 480.41 ms | 47.44 ms | 10.13× | 5.37× |
| 4 | Shaded, 4 spp | 1,868.98 ms | 163.80 ms | 11.41× | 7.22× |

## Image agreement

Both 1080p depth passes agreed on every one of the 2,073,600 hit or miss
decisions. Mean absolute depth error across the frame was
3.53e-07 scene units on Pottery and 4.91e-07 on Skyline.
The largest differences were 0.000264 and 0.245 scene units respectively.

The table compares the linear RGB buffers before display transforms,
using a reference peak of 1 for PSNR. Bloodshot clamps native values to
[0, 65000]. The comparison applies no additional clipping. A pixel counts
as lit if any channel is above 0.0001.

| Scene | Samples per pixel | Mean absolute channel error | Worst channel | PSNR | Pixels with differing lit masks |
| --- | ---: | ---: | ---: | ---: | ---: |
| Pottery | 1 | 0.0002301 | 0.382 | 48.78 dB | 2,845 |
| Pottery | 4 | 0.0000792 | 0.170 | 56.32 dB | 1,257 |
| Skyline | 1 | 0.0010295 | 0.419 | 40.43 dB | 10,457 |
| Skyline | 4 | 0.0002775 | 0.165 | 51.00 dB | 3,789 |

Bloodshot uses per-pixel scrambled Sobol jitter. Goose Shot samples the
pixel center at one sample and a rotated grid at four. The discrepancy
is most visible near silhouettes and shadow edges. Each program gave
byte-identical images across CPU counts in both 1080p comparisons.

We separately rendered Pottery through both film CLIs. Every one of
6,220,800 channels in each EXR matched its renderer's linear buffer at
both sample counts. The check compares Goose's binary32 values bit for bit
and rounds Bloodshot's to its binary16 EXR precision. See [the plate
results](plates-c2af749.json) and [the comparison code](../check_plates.py).

## Per-sample shading and small previews

These additional runs used the [previous build](dc48efa.md). A separate check of the
new build reproduced its one-CPU buffers at both resolutions.

With `--exact` Goose Shot evaluates the reflectance at every lit sample.
This separate [five-trial run](exact-dc48efa.json) used Pottery at 1080p.

| CPUs | Samples per pixel | Bloodshot | Goose Shot | Speedup |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | 1,338.40 ms | 116.60 ms | 11.48× |
| 1 | 4 | 5,173.45 ms | 439.94 ms | 11.76× |
| 4 | 1 | 427.07 ms | 39.11 ms | 10.92× |
| 4 | 4 | 1,618.71 ms | 137.93 ms | 11.74× |

Comparing [default and exact RGB](interpolation-dc48efa.json) at both
sample counts, the largest channel difference on this scene was
8.64e-07. The lit masks matched. This check compares only the two Goose
settings. It is separate from the cross-engine errors above.

The same [per-sample shading test on Skyline](skyline-exact-dc48efa.json)
used five timed frames. It reached 9.22× to 11.49×. Between the two Goose
settings the maximum channel difference was 8.64e-07, the largest mean
absolute error was 6.84e-09 and the lit masks matched.
[View the Skyline buffer checks](skyline-interpolation-dc48efa.json).

| CPUs | Samples per pixel | Bloodshot | Goose Shot | Speedup |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | 1,644.25 ms | 162.56 ms | 10.11× |
| 1 | 4 | 6,420.08 ms | 558.72 ms | 11.49× |
| 4 | 1 | 481.92 ms | 52.29 ms | 9.22× |
| 4 | 4 | 1,879.22 ms | 197.76 ms | 9.50× |

At [320 × 180](preview-dc48efa.json), Pottery's shaded speedups were
3.03× to 6.87× with defaults. The smaller image still requires the
same geometry and leaves less work per worker.

## Editing and delivery

The [complete CLI test](cli-c2af749.json) used four CPUs. The empty-cache
build is one observation. Each other entry is the median of three launches.

| Operation | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: |
| Build with an empty compiler cache | 62.108 s | 0.554 s | 112.11× |
| Rebuild unchanged | 2.310 s | 0.067 s | 34.48× |
| Edit the roughness and rebuild | 7.651 s | 0.530 s | 14.44× |
| Validate 60 poses | 0.019 s | 0.018 s | 1.06× |
| Write a PNG, 1 sample | 6.590 s | 0.165 s | 39.94× |
| Write a PNG, 4 samples | 7.597 s | 0.256 s | 29.68× |

Both tools compiled complete films. Goose reuses an unchanged native
executable after checking the Wasm and wtime fingerprints. These builds
exclude tool installation. The OS page cache was left intact. The two
linters validate different scene properties. Each PNG measurement
includes the process launch, scene, rendering, display transform and
file encoding. The Bloodshot Linux presentation path used Vulkan
through SwiftShader even though the tracing backend was CPU. The earlier
Bloodshot CLI observations were reused for this comparison. The raw
renderer measurements above ran both engines anew.

## The ported Celadon film

The [cup study](../../docs/from-bloodshot.md) has two double-sided area lights,
depth of field, a glossy ceramic coating and a brass foot. Both films
rendered frame 57 with four spatial samples per pixel and five bounces.
Both use zero shutter angle to hold the camera fixed.
These times include a fresh process, scene preparation, CPU tracing,
each film's own filtering and grade, and PNG output. Each row uses the
median of three launches per engine on four CPUs.

| Resolution | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: |
| 640 × 360 | 3.766 s | 0.911 s | 4.13× |
| 1920 × 1080 | 15.429 s | 7.004 s | 2.20× |

Each film produced byte-identical PNGs across its three runs at each size.
The two pipelines use different lens sampling sequences, material
models and postprocessing. Goose Shot ran three denoising passes at
strength 0.95 and range 0.3. Bloodshot wrote RGBA and Goose Shot wrote RGB.
Bloodshot also initializes a Vulkan presentation
path through SwiftShader. These timings describe the complete workflows.
The paired buffer tests above are better for isolating the cost of the
renderer. See [all six pairs](celadon-c2af749.json) and
[how to run the test](../README.md#time-the-celadon-port).

A [three-way repeat](celadon.md) includes the optional shared lighting
preview with full-resolution coverage. At 1080p, the default was
1.97× faster than Bloodshot and the preview was 11.73× faster. Compare
[the original PNGs and their errors](celadon.md#1080p-image-agreement) before
choosing a preview setting.

## Preview quality

These two Celadon previews use the same four samples per pixel and five
bounces. Look at the inside of the bowl and the shadow under its foot.

| One pass, range 0.20 | Three passes, range 0.30 |
| --- | --- |
| [![Celadon with one pass](preview-1.png)](preview-1.png) | [![Celadon with three passes](preview-3.png)](preview-3.png) |

We compared frame 57 at 640 × 360 and seed 191 with two 128-sample
references. One reference has no filtering and the other uses one pass at
range 0.20. All enabled filters use strength 0.95. Mean absolute error
(MAE) is in display RGB levels out of 255. Lower error and higher PSNR
mean closer agreement.

| Samples | Filter | MAE, unfiltered reference | PSNR, dB | MAE, filtered reference | PSNR, dB |
| ---: | --- | ---: | ---: | ---: | ---: |
| 4 | Off | 3.42 | 32.27 | 3.39 | 32.27 |
| 4 | One pass | 2.12 | 35.35 | 2.04 | 35.55 |
| 4 | Three passes | 1.15 | 38.07 | 0.99 | 38.62 |
| 16 | Off | 1.55 | 37.97 | 1.55 | 37.84 |
| 16 | One pass | 0.91 | 41.01 | 0.78 | 41.77 |
| 16 | Three passes | 0.79 | 41.29 | 0.52 | 42.62 |

For this frame, three passes reduced the four-sample error by about half
compared with one pass. Both references still contain noise. Extra filtering
can soften texture in other scenes. See the [grading guide](../../docs/grade.md),
[full results](denoise-c2af749.json) and
[reproduction steps](../README.md#check-the-filter-on-a-noisy-preview).

## Machine and source versions

- Linux x86-64 on an AMD EPYC 9V74, five visible logical CPUs and a
  cgroup quota equivalent to four CPUs. One CPU means affinity to logical
  CPU 0. Four means CPUs 0, 1, 2 and 3. Both processes use the same set.
  Cloud scheduling and CPU frequency vary.
- [Goose Shot c2af749](https://github.com/mewhhaha/goose-shot/tree/c2af74938981fb804f3482ea2ea8543c81e18d07)
  compiled with goose-to-wasm v2026.6-35, Wasm64, `-O2` and wtime-aot
  v0.18.59 x64 with guard pages, whole-program compilation and huge pages.
- [Bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1)
  built without edits to its CPU renderer using Clang 20.1.8 and
  `-O3 -march=native`. The complete film used Blood 0.0.23-f3fc22cb0,
  wgpu-native v29.0.1.1 and FFmpeg 8.1.3.

## What changed

The [previous build](dc48efa.md) also reached 10× in all eight warm
direct-light cases. This revision specializes the ray–box test
for each of the eight direction octants and shares view-dependent reflection terms
between the light samples and the continuation ray. These changes target
area lights and indirect paths. The film CLI also supports a multiscale
denoiser with parallel passes.

The twelve 1080p buffers from each engine were byte-identical to their
respective previous results. Timings on a shared cloud host vary. See
also the [earlier renderer](ed2be70.md) and [initial tests](first-run.md).

## Reproduce the measurements

Start from the repository root. See the [benchmark guide](../README.md)
and [Bloodshot build instructions](../bloodshot/README.md) to build the
native reference and its pottery fixture. The renderer and scene sources
for these tables are at [c2af749](https://github.com/mewhhaha/goose-shot/tree/c2af74938981fb804f3482ea2ea8543c81e18d07).
Use the Python scripts shipped with this report. Substitute CPU IDs available on
your machine for 0–3.

```sh
./scripts/setup
./scripts/build bench/render.goose build/render-next
sha256sum build/render-next
./scripts/build bench/scenes/skyline.goose
build/skyline --allow-files . -- build/skyline.mesh build/skyline.png

python3 bench/compare.py --renderer build/render-next --size 1920x1080 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 \
    --json build/pottery-next-1080.json --save-images build/pottery-next-1080
python3 bench/compare.py --renderer build/render-next --size 1920x1080 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 --mesh build/skyline.mesh \
    --json build/skyline-next-1080.json --save-images build/skyline-next-1080
```

See [the earlier commands](dc48efa.md#reproduce-the-measurements) for
the per-sample shading and small preview tables.

For the remaining tables follow [the CLI and build steps](../README.md#film-builds-and-iteration)
and [the EXR checks](../README.md#check-the-full-film-outputs).
[Time the Celadon port](../README.md#time-the-celadon-port) separately.
Use `build/pottery-next-1080` for the raw buffer directory in the EXR check.

## Check the 10× target

Use [check_speed.py](../check_speed.py) from this report to recalculate
the ratios from the recorded frame times. It checks every shaded case
separately. A speed below the target returns status 1.

```sh
python3 bench/check_speed.py bench/results/pottery-c2af749.json bench/results/skyline-c2af749.json
python3 bench/check_speed.py --first-frame bench/results/pottery-c2af749.json bench/results/skyline-c2af749.json
```
