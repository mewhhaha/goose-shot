# OpenGL preview on Mesa llvmpipe

This run used **software rendering on the CPU**. The Linux runner exposed no physical GPU. These measurements exercise the complete OpenGL path, including startup, uploads and readback. A hardware speedup would need a separate run on a GPU.

The native CPU path had the lower warm median in three cases. Software OpenGL had the lower warm median for the 320×180 tile. At 960×540 the native CPU warm medians were 46.15 ms for Orbit and 72.19 ms for the tile, versus 103.72 ms and 84.74 ms through llvmpipe. Automatic device selection keeps the CPU path on this machine.

- The host was an AMD EPYC 9V74, Linux 6.18.64 x86-64, Python 3.12.14, with a four-CPU quota. Other tasks shared the runner.
- The EGL renderer was llvmpipe (LLVM 19.1.7, 256 bits), OpenGL 4.5 core, Mesa 25.0.7-2+deb13u1. ModernGL 5.12.0 and glcontext 3.0.0 provided the optional bindings.
- Both paths used the same Goose-to-Wasm and wtime film binary per scene, frames 0 through 11, one exact sample, one bounce, one point light, seed 191 and linear PFM output. Each received four workers via `--jobs 4` or `LP_NUM_THREADS=4`. Mesa's shader disk cache was disabled.

These timings used the preview implementation on top of `44900cb`, with the pinned goose-to-wasm v2026.6-35 and wtime v0.18.59. The recorded file fingerprints identify the preview sources.

Follow [preview setup](../../../docs/gpu_preview.md), then run the following from the checkout.

```sh
python3 bench/preview.py --device software --output build/preview-results
```

[Raw sessions, source fingerprints and all errors](report.json) include the GL renderer and driver for each context. Use `--device cpu` for the CPU benchmark alone. Use `--device auto` or a numeric EGL index to test hardware. The comparison rejects an unexpected CPU fallback.

## Delivery times in milliseconds

Each case alternated backend order over three fresh sessions. First delivery is the median wall time from launching the Python host through receipt of the first frame's save notification. It includes Python startup, device discovery, context and program setup, film launch, pose preparation, rendering, transfers and file output. The film was already compiled. Warm values cover the next eleven frames per session, 33 samples per row, from pose evaluation through the atomic PFM save. Percentiles use linear interpolation.

| Film | Size | Backend | First | Warm p10 | Warm median | Warm p90 |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| Orbit | 320×180 | Goose CPU | 74.79 | 18.81 | 22.26 | 24.74 |
| Orbit | 320×180 | llvmpipe | 1656.37 | 41.66 | 47.75 | 60.37 |
| Orbit | 960×540 | Goose CPU | 93.40 | 39.40 | 46.15 | 66.28 |
| Orbit | 960×540 | llvmpipe | 1842.44 | 90.09 | 103.72 | 145.38 |
| Tile | 320×180 | Goose CPU | 80.56 | 15.42 | 19.91 | 96.63 |
| Tile | 320×180 | llvmpipe | 1604.98 | 13.71 | 17.25 | 30.74 |
| Tile | 960×540 | Goose CPU | 149.16 | 64.14 | 72.19 | 93.31 |
| Tile | 960×540 | llvmpipe | 1698.29 | 61.25 | 84.74 | 108.86 |

## Where time and memory went

Setup is the median host device-opening and shader-program time, including the optional imports. Mesa can also compile on first draw, included in first delivery above. The other times are warm medians. Upload includes buffer updates and uniforms. Draw and readback include GL completion fences. Request and reply measure the host's reads and writes on the local pipes. Each column covers one operation and the full delivery timing also includes work in Goose.

| Film | Size | Setup ms | Upload ms | Draw ms | Readback ms | Request ms | Reply ms | GL peak MiB | Host RSS peak MiB |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Orbit | 320×180 | 136.36 | 0.385 | 23.787 | 0.159 | 8.916 | 0.763 | 4.01 | 123.6 |
| Orbit | 960×540 | 173.09 | 0.393 | 52.390 | 0.760 | 2.473 | 7.117 | 12.80 | 138.8 |
| Tile | 320×180 | 153.49 | 0.181 | 7.006 | 0.161 | 0.489 | 1.329 | 1.59 | 118.5 |
| Tile | 960×540 | 163.58 | 0.160 | 31.369 | 0.857 | 0.397 | 19.667 | 10.38 | 133.8 |

GL peak is the highest tracked live allocation across the three contexts. It sums the nine actual buffer capacities and 20 bytes per pixel for RGBA32F plus the depth target, allowing four bytes for depth. It excludes private driver allocations, code and temporary copies. llvmpipe uses system memory. Dedicated VRAM consumption was unavailable. The final column is the highest Linux `ru_maxrss` for the Python host including Mesa, excluding the separate film process.

## Color and depth accuracy

Each of the 48 poses at the two resolutions was compared in scene-linear RGB and positive axial depth. Standalone depth runs verify the saved depth pass separately from timed beauty delivery. An additional five poses test a second-light CPU fallback, return to OpenGL, orthographic projection and a light between two surfaces. The tile camera moves through frame 3. Surface factors change at frame 4 and image texels change at frame 5 with the camera fixed. Both backends changed color while keeping depth byte-identical across the two edits.

The following entries are worst single-frame values for each case. MAE means mean absolute error. Relative depth divides the absolute difference by the largest of 1, CPU depth and OpenGL depth. All pixels count, including the background. A visibility change can move a pixel from a far plane to zero, so both absolute and relative depth are useful.

| Film | Size | RGB MAE | Depth MAE | Relative depth MAE | RGB outliers | Depth outliers | Hit disagreements |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Orbit | 320×180 | 1.96e-06 | 0.00191 | 3.75e-05 | 4 | 3 | 1 |
| Orbit | 960×540 | 6.79e-07 | 0.000458 | 9.15e-06 | 20 | 7 | 2 |
| Tile | 320×180 | 9.04e-06 | 0.000204 | 3.47e-05 | 4 | 2 | 2 |
| Tile | 960×540 | 6.9e-07 | 3.89e-05 | 7.76e-06 | 5 | 4 | 4 |

Every frame must have RGB MAE and mean relative depth error at most 0.0005. At most 0.1% of pixels may exceed 0.002 in any RGB channel. At most 0.1% may exceed 0.0001 relative depth error. Hit and miss disagreement must stay at or below 0.05%. Rasterizer subpixel rounding can change which surface wins at an edge even when neighboring colors agree.

## Difference images

The top row of each sheet shows the CPU reference on the left and OpenGL on the right, both with the default Goose display transform. The bottom row shows absolute RGB error on the left and relative depth error in cyan on the right. Magenta marks hit disagreements. For visibility the sheets encode the square root of the error times 40,000 for RGB or 160,000 for depth, clamped to one before the square root. All measurements above use the original float values.

### Orbit at frame 0

![Orbit color and depth comparison](orbit-320x180-f0.png)

### Glazed tile before and after the camera move

![Tile at frame 0](tile-320x180-f0.png)

![Tile at frame 3](tile-320x180-f3.png)

### Material and texture edits

![Edited roughness and albedo at frame 4](tile-320x180-f4.png)

![Replaced texels at frame 5](tile-320x180-f5.png)
