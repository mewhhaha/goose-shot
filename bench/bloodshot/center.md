# Isolating one-sample RGB error

This optional image check is specific to the static benchmark fixture and
the pinned Linux renderer. It produces no performance measurements.

Follow [Build the reference](README.md#build-the-reference) and the
[Skyline instructions](../README.md#architectural-study). Run the check in the same
shell with the same Bloodshot and library paths.

```sh
make -C bench/bloodshot -f center.mk center
taskset -c 0 python3 bench/bloodshot/center.py --mesh build/skyline.mesh --size 320x180
```

Add `--report build/small.json` to verify the mesh and both regular RGB
outputs against an existing compare.py JSON for the same dimensions,
one sample and default Goose interpolation. Use `--renderer` to select
the original Goose executable.

Bloodshot at c5612c0 has no public center-sample flag for RGB. See
[the Linux sample loop](https://github.com/anomalyco/bloodshot/blob/c5612c0df46951f28f5bdbe543177db1345400e1/src/linux/trace/integrate.c#L461-L474).
Even at one sample, the estimator receives jittered primary rays.
The optional probe includes the unmodified upstream translation unit
directly to access its private `path` estimator. It therefore depends on
private interfaces and should be rechecked when changing the upstream pin.

First the probe runs the official `pt_render`. For each pixel it repeats
the original jittered call to `path` and verifies that the three linear
RGB channels match the official frame bit for bit. It then changes just
the film coordinates to the pixel center, keeping the same estimator,
lighting, geometry, sample index, shutter draw and random seed. A failed
identity check stops the experiment.

The JSON compares both images with the regular Goose output and with
`--exact`, via the same `compare_pixels` function as the timing harness.
Only the regular jittered output is used by the speed benchmark. The RGB
mask counts pixels with a channel above 0.0001, so changes include shadow
edges and shading transitions as well as silhouette coverage.

## Skyline at preview size

In the 320×180 Skyline check with renderer 122a022, the diagnostic
reproduced the regular one-sample hashes from both CPU counts. The
Goose default and `--exact` images were identical at this resolution.

| Bloodshot film samples | Mean absolute channel error | PSNR | RGB mask differences |
| --- | ---: | ---: | ---: |
| Public render with Sobol jitter | 0.00535736 | 32.58 dB | 1,490 |
| Same estimator with center samples | 0.00003710 | 56.46 dB | 30 |

Matching the positions reduced the mean absolute error by 99.3%.
The maximum channel difference was still 0.16788. The original jittered
comparison misses the stated accuracy thresholds and remains unchanged.

[Skyline data](../results/center-skyline-122a022.json) · [Pottery data](../results/center-pottery-122a022.json)
