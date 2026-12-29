# Earlier CPU measurements

[Current measurements and reproduction guide](README.md)

On the pottery study, the default Goose Shot renderer delivered **10.68×
to 11.67× Bloodshot's steady-state frame rate** for shaded frames.
This is a measurement of one direct-light workload at 1920 × 1080.
A small preview, a one-off render, a moving camera or an indirect path
can spend a very different share of its time on preparation and shading.

The two programs read the same 21,026 triangles and vertex normals.
They have the same camera, gray-green dielectric material, black
environment, single point light, hard shadows and one lighting bounce.
There was no denoising, frame history, adaptive sampling or grading.
[Reproduce these runs](../README.md) or inspect the raw files below.

## Time per frame

Each cell is the median wall time in milliseconds of seven complete
frames after one warm-up. The multiplier divides the Bloodshot median
by the Goose Shot median. One CPU means affinity to logical CPU 0.
Four means CPUs 0, 1, 2 and 3. Both programs use the same set.

| CPUs | Pass | Samples per pixel | Bloodshot | Goose Shot | Speedup |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Depth | 1 | 555.31 | 21.59 | 25.72× |
| 1 | Shaded | 1 | 1,452.07 | 124.44 | 11.67× |
| 1 | Shaded | 4 | 6,043.45 | 535.34 | 11.29× |
| 4 | Depth | 1 | 139.82 | 10.50 | 13.31× |
| 4 | Shaded | 1 | 452.12 | 42.34 | 10.68× |
| 4 | Shaded | 4 | 1,744.88 | 153.95 | 11.33× |

Goose Shot bins projected geometry once for this fixed lens, rasterizes
primary visibility at every sample, then tests occlusion against an angular
index of triangles. On large flat, rough, untextured triangles it can
interpolate smooth illumination between three anchor points over 17
pixels. Coverage and shadows remain per sample. Bloodshot uses its
native SIMD BVH and CPU integrator, including a fourth variance channel.
See [1080p.json](1080p.json) for each trial, the executable hashes, launch
order, timings, image errors and tolerances.

### First frame

The following timings include preparation and the first frame after
loading the mesh, before writing files. Each is a single observation.

| CPUs | Pass | Samples per pixel | Bloodshot ms | Goose Shot ms | Speedup |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Depth | 1 | 754.95 | 26.28 | 28.73× |
| 1 | Shaded | 1 | 2,283.82 | 155.37 | 14.70× |
| 1 | Shaded | 4 | 6,978.66 | 640.68 | 10.89× |
| 4 | Depth | 1 | 163.50 | 20.58 | 7.94× |
| 4 | Shaded | 1 | 804.06 | 84.07 | 9.56× |
| 4 | Shaded | 4 | 2,072.85 | 205.10 | 10.11× |

### Other settings

With `--exact`, Goose evaluates the reflectance separately at each lit
sample. A separate [five-trial 1080p run](1080p-exact.json) gave these
steady-state medians.

| CPUs | Samples per pixel | Bloodshot ms | Goose Shot ms | Speedup |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | 1,579.17 | 202.50 | 7.80× |
| 1 | 4 | 5,614.61 | 696.82 | 8.06× |
| 4 | 1 | 489.77 | 57.85 | 8.47× |
| 4 | 4 | 1,721.29 | 199.01 | 8.65× |

At [320 × 180](320x180.json), shaded speedups ranged from 1.80× to
5.58× with defaults. The same geometry must be processed at both
resolutions. At small sizes there are fewer pixels per triangle, and
worker startup accounts for a larger share of the total time.

## A second scene

[Skyline](../scenes/skyline.goose) uses the same one-light setup for
59,774 architectural and landscape triangles. It has more overlapping
surfaces and thin silhouettes. Here is a 640 × 360 preview from the
shared input. Measurements below are at 1920 × 1080.

![Stepped towers and trees above an arcade](skyline.png)

The [first seven-trial run](skyline-627948c.json) at
[627948c](https://github.com/mewhhaha/goose-shot/tree/627948c832aff43159a93aeae12df4b6ead79881)
met the same image tolerances. The table gives steady-state medians.

| CPUs | Pass | Samples per pixel | Bloodshot ms | Goose Shot ms | Speedup |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Depth | 1 | 598.76 | 36.39 | 16.45× |
| 1 | Shaded | 1 | 1,668.47 | 179.55 | 9.29× |
| 1 | Shaded | 4 | 6,427.25 | 688.53 | 9.33× |
| 4 | Depth | 1 | 180.36 | 17.60 | 10.25× |
| 4 | Shaded | 1 | 495.62 | 57.32 | 8.65× |
| 4 | Shaded | 4 | 1,864.35 | 221.31 | 8.42× |

All 1,554,760 hits and 518,840 misses agreed. Mean absolute depth error
was 4.91 × 10⁻⁷ scene units. The worst depth difference was 0.245 units.
Color PSNR was 40.43 dB at one sample and 51.00 dB at four. Both renderers
produced identical bytes across worker counts for their own image.
The [generator and comparison commands](../README.md#architectural-study)
can reproduce this case.

## Pottery image checks

Every one of the 2,073,600 hit/miss decisions in the depth pass agreed.
The mean absolute depth error across the image was 3.53 × 10⁻⁷ scene
units. The color comparison measures the linear float RGB buffers before
display transforms, with a reference peak of 1 for PSNR. Bloodshot limits
its native output to [0, 65000]. The comparison applies no additional
clipping. Both images peaked below 0.58.

| Samples per pixel | Mean absolute channel error | Worst channel | PSNR | Pixels with differing lit masks |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 0.000230 | 0.382 | 48.78 dB | 2,855 |
| 4 | 0.0000793 | 0.170 | 56.32 dB | 1,263 |

The sample locations differ. Bloodshot uses scrambled Sobol jitter.
Goose uses a centered single sample and a rotated four-point pattern.
This matters at silhouettes and shadow edges. The lit mask checks if any
channel exceeds 0.0001. The geometric hit mask uses depth only.
Comparing Goose's default and `--exact` renders directly, the largest
channel difference was 8.65 × 10⁻⁷ or less for this scene. The Goose
output was byte-identical across worker counts in every reported case.

We also generated EXRs through both full film CLIs, independently of
the timing harnesses. [Every one of 6,220,800 channels per image](plates.json)
matched its own renderer at both sample counts. The check compares
Goose's binary32 values bit for bit and rounds Bloodshot's values to
its binary16 EXR precision. See [check_plates.py](../check_plates.py).

## Editing and delivery

The [complete CLI test](cli.json) used four CPUs. Wall times are in
seconds. The empty-cache build is one observation. The other entries
use the median of three launches.

| Operation | Bloodshot | Goose Shot | Speedup |
| --- | ---: | ---: | ---: |
| Build with an empty compiler cache | 62.108 | 0.470 | 132.14× |
| Build again, unchanged | 2.310 | 0.064 | 36.09× |
| Edit roughness and rebuild | 7.651 | 0.476 | 16.07× |
| Validate 60 frames | 0.019 | 0.017 | 1.12× |
| Write a 1080p PNG, 1 sample | 6.590 | 0.175 | 37.66× |
| Write a 1080p PNG, 4 samples | 7.597 | 0.298 | 25.49× |

Both tools compiled complete films. Goose reuses unchanged native
executables after checking the Wasm and wtime fingerprints. The builds
exclude tool installation and the OS page cache was left intact. The
two linters check different scene properties. Each PNG measurement
includes the process launch, scene, rendering, display transform and
file encoding. The Bloodshot Linux presentation path used Vulkan
through SwiftShader even though the tracing backend was CPU. The raw
comparison above isolates the renderer more closely.

## Software and machine

- Linux x86-64, AMD EPYC 9V74, five visible logical CPUs, cgroup quota
  equivalent to four CPUs. Cloud scheduling and CPU frequency vary.
- Goose Shot renderer at [e02a327](https://github.com/mewhhaha/goose-shot/tree/e02a3277c5d85d5b6936d1eef7a6cf53cacd5d17)
  and film CLI at [dc3bd32](https://github.com/mewhhaha/goose-shot/tree/dc3bd32c1fe56f7c9e5b6b7ac7d3ba895382b1dc).
  Goose-to-Wasm v2026.6-35, Wasm64, `-O2`, wtime-aot v0.18.59 x64 with
  guard pages, whole-program compilation and huge pages.
- [Bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1),
  Linux CPU sources built with Clang 20.1.8, `-O3 -march=native`.
  Blood 0.0.23-f3fc22cb0 for the separate film, wgpu-native v29.0.1.1 and
  FFmpeg 8.1.3. We made no changes to the upstream renderer.

## Reproduce the recorded versions

The [benchmark guide](../README.md) runs against the current sources.
To reproduce the specific binaries above, use a full checkout and an
empty directory for a snapshot. The renderer sources are identical at
the two measured revisions. Rebuilding the renderer at `dc3bd32` produced
the same SHA-256 digest as the recorded executable. The two Python
postprocessors arrived with the results.

```sh
snapshot=$(mktemp -d)
git archive dc3bd32c1fe56f7c9e5b6b7ac7d3ba895382b1dc | tar -xf - -C "$snapshot"
cp bench/check_plates.py bench/cli_results.py "$snapshot/bench/"
cd "$snapshot"
./scripts/setup
./scripts/build bench/render.goose
sha256sum build/render
```

In the snapshot, follow the [reference setup](../bloodshot/README.md).
Then run these commands on a host with CPU IDs 0 through 3 available.
The [full film and build steps](../README.md#film-builds-and-iteration)
use the same snapshot.

```sh
python3 bench/compare.py --size 1920x1080 --trials 7 --cores 1 4 --cpus 0,1,2,3 \
    --modes depth rgb --spp 1 4 --json build/report.json --save-images build/raw
python3 bench/compare.py --size 1920x1080 --trials 5 --cores 1 4 --cpus 0,1,2,3 \
    --modes rgb --spp 1 4 --exact --json build/report-exact.json --save-images build/raw-exact
python3 bench/compare.py --size 320x180 --trials 7 --cores 1 4 --cpus 0,1,2,3 \
    --modes depth rgb --spp 1 4 --json build/report-preview.json
```
