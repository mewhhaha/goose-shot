# Running the Bloodshot reference

This is benchmark support only. Goose Shot itself has no dependency on Bloodshot.

Use a separate checkout of [anomalyco/bloodshot at c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1).
The Linux CPU path tracer lives in that project's `src/linux/trace` directory and is written in C. The Makefile builds those unmodified sources directly, including the SIMD BVH, worker pool, GPU dispatcher and complete integrator. The harness selects the CPU backend with `BLOODSHOT_TRACE=cpu`. An optional film below exercises the regular Blood compiler and CLI.

## Build the reference

Run these commands from the Goose Shot root on little-endian Linux x86-64.
Use a fresh destination for the reference checkout.

```sh
export BLOODSHOT="$PWD/build/bloodshot-src"
git init -q "$BLOODSHOT"
git -C "$BLOODSHOT" fetch --depth=1 https://github.com/anomalyco/bloodshot.git c5612c0df46951f28f5bdbe543177db1345400e1
git -C "$BLOODSHOT" checkout -q --detach FETCH_HEAD
```

Install Clang 20 or newer with C23 `#embed`, Make, FFmpeg 8 development files (libavcodec, libavutil, libswscale), libpng and zlib.
Follow [Bloodshot's Linux setup](https://github.com/anomalyco/bloodshot/blob/c5612c0df46951f28f5bdbe543177db1345400e1/docs/setup.md#linux-headless) for the wgpu-native v29.0.1.1 release.
`WGPU_HOME` defaults to `$HOME/.local/opt/wgpu-29` and should contain `include/webgpu` and `lib`. Set `CLANG=clang-20` if needed. The renderer links wgpu-native for its dispatch code. The reference executable never opens a display or requests a GPU.

For dependencies under a custom prefix, put the headers on `CPPFLAGS` with `-I`, libraries on `LDFLAGS` with `-L`, and the shared library directories on `LD_LIBRARY_PATH`. The Makefile handles `WGPU_HOME` directly.

```sh
make -C bench/bloodshot -j4
cd build/bloodshot
./reference depth   pottery.mesh depth.f32   1920 1080 1 7
./reference rgb     pottery.mesh rgb.f32     1920 1080 4 5
./reference lambert pottery.mesh lambert.f32 1920 1080 4 5
cd ../..
```

`make -C bench/bloodshot fixture` generates only the shared input, using a C11 compiler and libm.
For a one-worker run, prefix both executables with `taskset -c 0` or another available CPU. Bloodshot's `bs_rows` uses CPU affinity to choose its worker count, up to 32. Repeat measurements without simultaneous builds or renders.

## Check geometry counts

The optional second argument to `fixture` selects 3–4096 radial segments per vessel. With `s` segments, expect `73*s+10` vertices and `146*s+2` triangles. This smoke check uses `jq` to verify the counts reported by the renderer. Pass the exact same mesh to Goose at each density.

```sh
(
    set -e
    cd build/bloodshot
    for s in 24 144 1024; do
        ./fixture "pottery-$s.mesh" "$s"
        ./reference depth "pottery-$s.mesh" test.f32 320 180 1 1 > test.json
        jq -e --argjson s "$s" '.vertices == 73*$s+10 and .triangles == 146*$s+2' test.json
        test "$(wc -c < test.f32)" -eq "$((320*180*4))"
    done
)
```

## What gets measured

`fixture.c` revolves three pottery profiles with 144 segments and adds a tabletop. Both renderers read the same 10,522 vertices and 21,026 triangles. The fixture begins with two little-endian unsigned 32-bit counts for vertices and indices. Each vertex is eight IEEE binary32 values, ordered as position, normal, UV. Local uint32 triangle indices follow. No asset decoding or geometry generation is timed.

The camera looks from `(2, 3, 7)` toward `(0, 0.9, 0)` with Y up, 30° vertical field of view and zero aperture. Output uses little-endian binary32 words in row-major order from the top left.

| Mode | Work | Output per pixel |
| --- | --- | --- |
| `depth` | `pt_primary` and `pt_hit` through pixel centers on a prebuilt packed BVH, dispatched via `bs_rows`. One nearest surface per ray. | Forward camera depth, 0 for misses |
| `rgb` | `pt_render`, jittered sampling, one bounce, one point light, hard shadows and dielectric GGX shading | Linear RGB |
| `lambert` | Same `pt_render` path with base IOR 1 to isolate the diffuse lobe | Linear RGB |

Both color passes use base color `(0.219, 0.415, 0.36)`, metallic 0, roughness 0.55 and a black environment. The base IOR is 1.5 for `rgb`. Light position is `(-3, 5, 4)`, with intensity `(100, 90, 80)` divided by squared distance plus `1e-8`. Exposure is 1. No denoising, clipping of fireflies, post-processing, temporal reuse or adaptive termination is requested.

Arguments after the mode are input file, output file, width, height, samples per pixel and timed repetitions. Each run prints one JSON record.

- `setup_ms` covers scene staging, including mesh BVH construction.
- `warmup_ms` records the first full frame. This frame initializes renderer caches and is excluded from the steady-state comparison.
- `times_ms` holds each subsequent elapsed frame time from the monotonic clock. For RGB this includes all per-frame work inside `pt_render`.

Writing the last frame to disk, removing the variance channel and processing CLI options are outside the measured region. Use the same dimensions, samples, CPU affinity and workload on both sides. A speedup for depth describes only primary visibility.

## Check the full film

For a separate end-to-end test, install the remaining [Bloodshot Linux prerequisites](https://github.com/anomalyco/bloodshot/blob/c5612c0df46951f28f5bdbe543177db1345400e1/docs/setup.md#linux-headless). These include the FFmpeg tools and libavformat, GLU, Cairo, FreeType, HarfBuzz, Fontconfig, FriBidi, ICU, libexif, Wayland/XCB and xkbcommon development packages. The Linux film host needs a Vulkan driver for its headless window even with CPU tracing. A software Vulkan adapter suffices. The benchmark host used SwiftShader with `VK_DRIVER_FILES` pointing to its ICD JSON and `WGPU_ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER=1`. Copy the study into the dedicated reference checkout created above.

```sh
mkdir -p "$BLOODSHOT/src/examples/studies" "$BLOODSHOT/target"
cp bench/bloodshot/pottery.blood "$BLOODSHOT/src/examples/studies/"
cp build/bloodshot/pottery.mesh "$BLOODSHOT/target/"
(
    cd "$BLOODSHOT"
    ./scripts/bloodshot setup
    time ./scripts/bloodshot build pottery
    ./target/pottery --lint --json
    export BLOODSHOT_TRACE=cpu BLOODSHOT_SPP=4
    time ./target/pottery --still target/pottery.png --at f0 --size 1920x1080 --scale 1
    ./target/pottery --stills target/plates --negative --at f0 --size 320x180 --scale 1 --json
)
```

`pottery.blood` uses the public `Scene3D` API to feed the same geometry, camera and material to the renderer. The still includes startup, grading, presentation and PNG encoding. Its elapsed time cannot be compared directly with `times_ms`.

To time iteration, run the following from the Goose Shot root after the setup steps above. Use a disposable checkout. The script creates an empty Blood compiler cache next to the checkout, times the initial build and three unchanged builds, then edits the copied study's roughness to 0.54, 0.56 and back to 0.55. It times each rebuild, runs three lint checks, and renders frame zero in six separate processes. It verifies repeatability by comparing the three PNG files at each sample count.

```sh
bench/bloodshot/time-cli.sh "$BLOODSHOT" > build/bloodshot/cli-time.log 2>&1
cat build/bloodshot/cli-time.log
```

Each timing line reports wall, user CPU and system CPU time in seconds. Use the median wall time within each three-run group. The script deletes its temporary cache and leaves the PNGs in the reference checkout's reported output directory.

The linear plate `target/plates/f0.exr` provides an independent check on the native harness. With the default mesh, compare the harness's RGB values rounded to binary16 with the film's EXR color channels. This check uses FFmpeg 8 and the Python 3 standard library.

```sh
(
    set -e
    cd build/bloodshot
    ./reference rgb pottery.mesh check.f32 320 180 4 1
    ffmpeg -v error -y -i "$BLOODSHOT/target/plates/f0.exr" -f rawvideo -pix_fmt gbrapf16le check.gbra
    python3 - <<'PY'
from pathlib import Path
import struct
pixels = 320 * 180
raw = Path("check.f32").read_bytes()
plate = Path("check.gbra").read_bytes()
assert len(raw) == pixels * 12 and len(plate) == pixels * 8
matches = 0
for i, rgb in enumerate(struct.iter_unpack("<fff", raw)):
    for channel, plane in enumerate((2, 0, 1)):  # EXR decoded to G, B, R, A planes
        offset = 2 * (plane * pixels + i)
        matches += struct.pack("<e", rgb[channel]) == plate[offset:offset+2]
print(f"{matches}/{pixels*3} channels match")
PY
)
```

On Linux x86-64 with Blood 0.0.23 and Clang 20.1.8 all 172,800 channels matched. Expect small floating-point differences with other compiler versions or hardware.

The Bloodshot renderer and film API are from Anomaly, licensed under [MIT](BLOODSHOT-LICENSE). No upstream executables or dependencies are vendored here.
