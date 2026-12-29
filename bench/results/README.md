# Goose Shot and Bloodshot on one Linux host

On two 1080p CPU studies, Goose Shot reached **13.43× to 16.65×** the
shaded frame rate of Bloodshot on the pottery scene and
**10.75× to 13.01×** on Skyline. These are steady-state measurements of
direct lighting. **8 of 8** shaded cases reached 10× after warm-up.
**5 of 8** reached it with setup included.
A one-off image, a smaller frame, a new animation pose
or an indirect path has different costs.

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
divide the medians. [Inspect every paired trial](pottery-dc48efa.json).

| CPUs | Pass | Bloodshot | Goose Shot | Speedup | First frame speedup |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Depth | 462.57 ms | 17.32 ms | 26.70× | 17.92× |
| 1 | Shaded, 1 spp | 1,352.60 ms | 85.81 ms | 15.76× | 14.95× |
| 1 | Shaded, 4 spp | 5,375.59 ms | 322.94 ms | 16.65× | 15.37× |
| 4 | Depth | 139.05 ms | 8.41 ms | 16.53× | 9.10× |
| 4 | Shaded, 1 spp | 399.36 ms | 29.44 ms | 13.57× | 8.67× |
| 4 | Shaded, 4 spp | 1,507.66 ms | 112.26 ms | 13.43× | 10.82× |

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
frames](skyline-dc48efa.json) are 1920 × 1080.

![Stepped towers and trees above an arcade](skyline.png)

| CPUs | Pass | Bloodshot | Goose Shot | Speedup | First frame speedup |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Depth | 589.71 ms | 30.74 ms | 19.19× | 14.90× |
| 1 | Shaded, 1 spp | 1,661.73 ms | 127.75 ms | 13.01× | 11.68× |
| 1 | Shaded, 4 spp | 6,709.30 ms | 525.98 ms | 12.76× | 11.34× |
| 4 | Depth | 182.31 ms | 13.75 ms | 13.26× | 6.82× |
| 4 | Shaded, 1 spp | 513.94 ms | 46.17 ms | 11.13× | 5.41× |
| 4 | Shaded, 4 spp | 1,827.18 ms | 170.04 ms | 10.75× | 8.37× |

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
results](plates-dc48efa.json) and [the comparison code](../check_plates.py).

## Per-sample shading and small previews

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

The [complete CLI test](cli-dc48efa.json) used four CPUs. The empty-cache
build is one observation. Each other entry is the median of three launches.

| Operation | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: |
| Build with an empty compiler cache | 62.108 s | 0.548 s | 113.34× |
| Rebuild unchanged | 2.310 s | 0.048 s | 48.12× |
| Edit the roughness and rebuild | 7.651 s | 0.413 s | 18.53× |
| Validate 60 poses | 0.019 s | 0.015 s | 1.27× |
| Write a PNG, 1 sample | 6.590 s | 0.177 s | 37.23× |
| Write a PNG, 4 samples | 7.597 s | 0.221 s | 34.38× |

Both tools compiled complete films. Goose reuses an unchanged native
executable after checking the Wasm and wtime fingerprints. These builds
exclude tool installation. The OS page cache was left intact. The two
linters validate different scene properties. Each PNG measurement
includes the process launch, scene, rendering, display transform and
file encoding. The Bloodshot Linux presentation path used Vulkan
through SwiftShader even though the tracing backend was CPU. The earlier
Bloodshot CLI observations were reused for this comparison. The raw
renderer measurements above ran both engines anew.

## Machine and source versions

- Linux x86-64 on an AMD EPYC 9V74, five visible logical CPUs and a
  cgroup quota equivalent to four CPUs. One CPU means affinity to logical
  CPU 0. Four means CPUs 0, 1, 2 and 3. Both processes use the same set.
  Cloud scheduling and CPU frequency vary.
- [Goose Shot dc48efa](https://github.com/mewhhaha/goose-shot/tree/dc48efaf963db6a803be731fa3edb351d78dd69a)
  compiled with goose-to-wasm v2026.6-35, Wasm64, `-O2` and wtime-aot
  v0.18.59 x64 with guard pages, whole-program compilation and huge pages.
- [Bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1)
  built without edits to its CPU renderer using Clang 20.1.8 and
  `-O3 -march=native`. The complete film used Blood 0.0.23-f3fc22cb0,
  wgpu-native v29.0.1.1 and FFmpeg 8.1.3.

## What changed

The [previous renderer](ed2be70.md) used the same visibility algorithm.
This revision passes borrowed slices together to keep the point-light
shader within wtime's fast calling convention. It reuses the reflection
term when all three colors share the same Fresnel response. For bounded
pixel and table coordinates it converts integral floating-point values
by extracting the significand at a scale where the spacing is exactly one.

Every Goose Shot output buffer in the four original renderer studies had the
same SHA-256 digest as the corresponding run on ed2be70. Skyline with
per-sample shading is new. See also the
[first set of trials](first-run.md). Paired timings on a shared cloud
host vary between runs.

## Reproduce the measurements

Start from the repository root. See the [benchmark guide](../README.md)
and [Bloodshot build instructions](../bloodshot/README.md) to build the
native reference and its pottery fixture. The renderer and scene sources
for these tables are at [dc48efa](https://github.com/mewhhaha/goose-shot/tree/dc48efaf963db6a803be731fa3edb351d78dd69a).
Use the Python scripts shipped with this report. They include checks
added after the renderer revision. Substitute CPU IDs available on
your machine for 0–3.

```sh
./scripts/setup
./scripts/build bench/render.goose build/render-release
sha256sum build/render-release
./scripts/build bench/scenes/skyline.goose
build/skyline --allow-files . -- build/skyline.mesh build/skyline.png

python3 bench/compare.py --renderer build/render-release --size 1920x1080 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 \
    --json build/pottery-release-1080.json --save-images build/pottery-release-1080
python3 bench/compare.py --renderer build/render-release --size 1920x1080 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 --mesh build/skyline.mesh \
    --json build/skyline-release-1080.json --save-images build/skyline-release-1080
python3 bench/compare.py --renderer build/render-release --size 1920x1080 --trials 5 \
    --cores 1 4 --cpus 0,1,2,3 --modes rgb --spp 1 4 --exact \
    --json build/pottery-exact-release.json --save-images build/pottery-exact-release
python3 bench/compare.py --renderer build/render-release --size 1920x1080 --trials 5 \
    --cores 1 4 --cpus 0,1,2,3 --modes rgb --spp 1 4 --exact --mesh build/skyline.mesh \
    --json build/skyline-exact-release.json --save-images build/skyline-exact-release
python3 bench/check_interpolation.py build/skyline-release-1080 build/skyline-exact-release
python3 bench/compare.py --renderer build/render-release --size 320x180 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 --json build/preview-release.json
python3 bench/check_interpolation.py build/pottery-release-1080 build/pottery-exact-release \
    --max-error 0.00001
```

For the remaining tables follow [the CLI and build steps](../README.md#film-builds-and-iteration)
and [the EXR checks](../README.md#check-the-full-film-outputs).
Use `build/pottery-release-1080` for the raw buffer directory in the EXR check.

## Check the 10× target

Use [check_speed.py](../check_speed.py) from this report to recalculate
the ratios from the recorded frame times. It checks every shaded case
separately. A speed below the target returns status 1.

```sh
python3 bench/check_speed.py bench/results/pottery-dc48efa.json bench/results/skyline-dc48efa.json
python3 bench/check_speed.py --first-frame bench/results/pottery-dc48efa.json bench/results/skyline-dc48efa.json
```
