# Before the point-light optimization

[Current measurements and reproduction guide](README.md)

On two 1080p CPU studies, Goose Shot reached **10.62× to 12.03×** the
shaded frame rate of Bloodshot on the pottery scene and
**8.81× to 10.19×** on Skyline. These are steady-state measurements of
direct lighting. A one-off image, a smaller frame, a new animation pose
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
divide the medians. [Inspect every paired trial](pottery-ed2be70.json).

| CPUs | Pass | Bloodshot | Goose Shot | Speedup | First frame speedup |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Depth | 549.51 ms | 21.25 ms | 25.87× | 19.30× |
| 1 | Shaded, 1 spp | 1,410.22 ms | 132.79 ms | 10.62× | 12.51× |
| 1 | Shaded, 4 spp | 5,291.62 ms | 497.32 ms | 10.64× | 9.41× |
| 4 | Depth | 133.16 ms | 9.40 ms | 14.17× | 9.97× |
| 4 | Shaded, 1 spp | 439.79 ms | 40.55 ms | 10.85× | 7.66× |
| 4 | Shaded, 4 spp | 1,719.63 ms | 142.92 ms | 12.03× | 9.63× |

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
frames](skyline-ed2be70.json) are 1920 × 1080.

![Stepped towers and trees above an arcade](skyline.png)

| CPUs | Pass | Bloodshot | Goose Shot | Speedup | First frame speedup |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Depth | 606.36 ms | 31.94 ms | 18.99× | 15.26× |
| 1 | Shaded, 1 spp | 1,712.55 ms | 170.83 ms | 10.03× | 8.62× |
| 1 | Shaded, 4 spp | 6,597.14 ms | 647.28 ms | 10.19× | 9.94× |
| 4 | Depth | 174.27 ms | 16.11 ms | 10.82× | 6.67× |
| 4 | Shaded, 1 spp | 518.85 ms | 58.86 ms | 8.81× | 4.64× |
| 4 | Shaded, 4 spp | 1,923.93 ms | 212.00 ms | 9.08× | 7.18× |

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
results](plates-ed2be70.json) and [the comparison code](../check_plates.py).

## Per-sample shading and small previews

With `--exact` Goose Shot evaluates the reflectance at every lit sample.
This separate [five-trial run](exact-ed2be70.json) used Pottery at 1080p.

| CPUs | Samples per pixel | Bloodshot | Goose Shot | Speedup |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | 1,557.72 ms | 181.28 ms | 8.59× |
| 1 | 4 | 6,144.62 ms | 671.39 ms | 9.15× |
| 4 | 1 | 445.90 ms | 59.17 ms | 7.54× |
| 4 | 4 | 1,621.58 ms | 201.37 ms | 8.05× |

Comparing [default and exact RGB](interpolation-ed2be70.json) at both
sample counts, the largest channel difference on this scene was
8.64e-07. The lit masks matched. This check compares only the two Goose
settings. It is separate from the cross-engine errors above.

At [320 × 180](preview-ed2be70.json), Pottery's shaded speedups were
3.85× to 5.36× with defaults. The smaller image still requires the
same geometry and leaves less work per worker.

## Editing and delivery

The [complete CLI test](cli-ed2be70.json) used four CPUs. The empty-cache
build is one observation. Each other entry is the median of three launches.

| Operation | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: |
| Build with an empty compiler cache | 62.108 s | 0.544 s | 114.17× |
| Rebuild unchanged | 2.310 s | 0.062 s | 37.26× |
| Edit the roughness and rebuild | 7.651 s | 0.612 s | 12.50× |
| Validate 60 poses | 0.019 s | 0.021 s | 0.90× |
| Write a PNG, 1 sample | 6.590 s | 0.242 s | 27.23× |
| Write a PNG, 4 samples | 7.597 s | 0.369 s | 20.59× |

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
- [Goose Shot ed2be70](https://github.com/mewhhaha/goose-shot/tree/ed2be7044448e74e7353cf4d39ff1003dcb264ce)
  compiled with goose-to-wasm v2026.6-35, Wasm64, `-O2` and wtime-aot
  v0.18.59 x64 with guard pages, whole-program compilation and huge pages.
- [Bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1)
  built without edits to its CPU renderer using Clang 20.1.8 and
  `-O3 -march=native`. The complete film used Blood 0.0.23-f3fc22cb0,
  wgpu-native v29.0.1.1 and FFmpeg 8.1.3.

[Earlier runs](first-run.md) include the initial 1080p and preview
measurements and Skyline before the per-face occluder lists. The
[intermediate Skyline run](skyline-df3229f.json) at
[df3229f](https://github.com/mewhhaha/goose-shot/tree/df3229f5d4c719933334c77596c1bd64e03d7045)
measured 8.69× to 10.35× before the precision fix.

## Reproduce the measurements

Start from the repository root. See the [benchmark guide](../README.md)
and [Bloodshot build instructions](../bloodshot/README.md) to build the
native reference and its pottery fixture. The renderer and scene sources
for these tables are at [ed2be70](https://github.com/mewhhaha/goose-shot/tree/ed2be7044448e74e7353cf4d39ff1003dcb264ce).
If checking out that exact revision, keep a copy of
[check_interpolation.py](../check_interpolation.py) from this report for
the last step. Substitute CPU IDs available on your machine for 0–3.

```sh
./scripts/setup
./scripts/build bench/render.goose build/render-final
sha256sum build/render-final
./scripts/build bench/scenes/skyline.goose
build/skyline --allow-files . -- build/skyline.mesh build/skyline.png

python3 bench/compare.py --renderer build/render-final --size 1920x1080 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 \
    --json build/pottery-final-1080.json --save-images build/pottery-final-1080
python3 bench/compare.py --renderer build/render-final --size 1920x1080 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 --mesh build/skyline.mesh \
    --json build/skyline-final-1080.json --save-images build/skyline-final-1080
python3 bench/compare.py --renderer build/render-final --size 1920x1080 --trials 5 \
    --cores 1 4 --cpus 0,1,2,3 --modes rgb --spp 1 4 --exact \
    --json build/pottery-exact-final.json --save-images build/pottery-exact-final
python3 bench/compare.py --renderer build/render-final --size 320x180 --trials 7 \
    --cores 1 4 --cpus 0,1,2,3 --modes depth rgb --spp 1 4 --json build/preview-final.json
python3 bench/check_interpolation.py build/pottery-final-1080 build/pottery-exact-final \
    --max-error 0.00001
```

For the remaining tables follow [the CLI and build steps](../README.md#film-builds-and-iteration)
and [the EXR checks](../README.md#check-the-full-film-outputs).
Use `build/pottery-final-1080` for the raw buffer directory in the EXR check.
