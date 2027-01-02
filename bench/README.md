# CPU renderer comparison

Measure the time to render the same static pottery scene in Goose Shot and
[Bloodshot](https://github.com/anomalyco/bloodshot). The script checks the
linear output as well as recording elapsed time. It uses Python 3.8+ and the
standard library on Linux x86-64. Run the commands from the Goose Shot root.

[Recorded results](results/README.md) include all frame times, image errors,
the independent plate check and measurements at a smaller resolution.

To compare [CPU and WebGPU on the same films](results/webgpu/README.md),
use `python3 bench/renderers.py`.
For the separate [OpenGL preview comparison](results/gpu-preview/README.md), use `python3 bench/preview.py`.
The commands below work independently of the optional host.

## Build and run

1. Run `./scripts/setup` and `./scripts/build bench/render.goose`.
2. Follow [Build the reference](bloodshot/README.md#build-the-reference)
   to check out Bloodshot, install the native build dependencies and run
   `make -C bench/bloodshot -j4`. This creates `build/bloodshot/reference`
   and `build/bloodshot/pottery.mesh`. The Blood compiler is optional for
   this comparison.
3. Start with a low-resolution correctness check.

```sh
python3 bench/compare.py --size 320x180 --trials 2 --modes depth rgb lambert \
    --json build/check.json
```

For steady-state measurements, close unrelated CPU-intensive programs and
allow both processes the same CPU set. This example uses the standard
resolution, five timed frames and two CPU counts.

```sh
python3 bench/compare.py --size 1920x1080 --trials 5 --cores 1 4 \
    --modes depth rgb --spp 1 4 --json build/report.json
```

`--cores` counts logical CPUs. By default the script runs on one and four,
or only one if fewer than four are available. Each pair inherits exactly the
same affinity mask. Bloodshot sizes its worker pool from that mask. Goose
receives the same count and permission to fork. With `--cpus 0,2,4,6`, the
one-CPU test uses 0 and the four-CPU test uses all four listed IDs. Choose
IDs from the process's allowed set, preferably on separate physical cores.
A CPU quota can limit throughput even if more logical CPUs are visible.

Use `--renderer`, `--reference` and `--mesh` to substitute local paths.
`--json -` prints only JSON to standard output and sends the table to
standard error. `--save-images build/raw` keeps each program's last
little-endian float32 buffer, ordered left to right from the top row.
Otherwise the temporary files are removed. A saved 1080p color frame
uses 24,883,200 bytes. Use `python3 bench/compare.py --help` for all options.

## Architectural study

[Skyline](scenes/skyline.goose) builds 21 towers and rotundas, stairs, an
arcade and 30 trees in Goose. The extra occluders, shadows and fine
silhouettes test how well the renderer handles a second type of geometry.
The script bakes 46,577 vertices and 59,774 triangles in the same format as
the pottery. Both engines use the existing material, camera and light.
The optional preview uses the same loader as the timed Goose renderer.

```sh
./scripts/build bench/scenes/skyline.goose
build/skyline --allow-files . -- build/skyline.mesh build/skyline.png
python3 bench/compare.py --mesh build/skyline.mesh --size 1920x1080 --trials 7 \
    --cores 1 4 --modes depth rgb --spp 1 4 --json build/report-skyline.json
```

At small preview sizes, the engines' different sample locations can
cause the color test to fail on thin silhouettes. Leave the thresholds
unchanged to compare both scenes at the measured size. The optional
[sample position check](bloodshot/center.md) isolates this difference.

## What runs

The [input generator](bloodshot/fixture.c) revolves three vessel profiles
with 144 radial segments and adds a tabletop. Both programs load the same
binary mesh, including vertex normals. At the default density this gives
10,522 vertices and 21,026 triangles. The camera looks from `(2, 3, 7)`
toward `(0, 0.9, 0)` with Y up, 30° vertical field of view, focus distance 7
and zero aperture. The background and environment are black.

| Pass | Output | Work |
| --- | --- | --- |
| `depth` | One camera-axis distance per pixel, zero for misses | Closest primary surface at each pixel center, always one sample |
| `rgb` | Interleaved scene-linear RGB | One bounce of direct lighting with diffuse and dielectric GGX reflection, hard shadows and IOR 1.5 |
| `lambert` | Interleaved scene-linear RGB | The same one-bounce scene with IOR 1 to isolate the diffuse lobe |

Color uses albedo `(0.219, 0.415, 0.36)`, roughness 0.55 and metallic 0.
A point source at `(-3, 5, 4)` emits intensity `(100, 90, 80)` divided by
squared distance. Bloodshot adds its required softening term of
`1e-8` to the denominator. Goose clamps the denominator to a minimum of
`1e-8`. All visible geometry is far from this limit. Exposure is one.
There is no display grading, denoising, frame history or adaptive sampling.

Goose uses perspective rasterization for primary visibility. Bloodshot
casts primary rays through its packed BVH. Both resolve occlusion from the
point source. Their color samples differ. Bloodshot uses per-pixel scrambled
Sobol jitter. Goose uses the pixel center at one sample and a rotated grid at
four samples. Other sample counts use Goose's seeded low-discrepancy sequence.
Both evaluate coverage at every spatial sample. With a fixed camera, Goose
prepares projected edges once and rasterizes each sample independently.
On flat, rough, untextured triangles with one point light, the standard
Goose pipeline can interpolate smooth lighting over a 17-pixel row segment.
The endpoints and midpoint anchor the quadratic. Shadows stay per sample.
To force a separate BRDF evaluation at each lit sample, add `--exact` to
the Python command or the film CLI. This leaves both sampling patterns intact.

Small differences also follow from shading-normal adjustments, shadow-ray
offsets and floating-point arithmetic. The largest errors can occur along
silhouettes and shadow boundaries.

## Timing and checks

By default each case starts one process per renderer, sequentially. The launch
order alternates across cases and reverses for the next CPU count. The two
harnesses measure elapsed time internally, after loading the mesh. The JSON
records setup, the first frame and every subsequent timed frame separately.

For a more stable first-frame estimate, run several pairs of fresh processes.
Each pair reverses the order of the previous pair within that case.

```sh
python3 bench/compare.py --size 1920x1080 --cores 1 4 --launches 5 --trials 3 \
    --modes depth rgb --spp 1 4 --json build/repeated.json
python3 bench/check_speed.py --first-frame build/repeated.json
```

With more than one launch, the script writes a version 2 report. It checks
that each renderer's output is identical across launches. The `starts` list
records setup, warm-up and an image digest for each process in launch order.
`first_frame_ms` is the median of the individual setup plus warm-up times.
`times_ms` lists the subsequent frames in order, grouped by process. In the
example above, each renderer has five first frames and 15 warm observations
per case. Both versions use the same quality and speed checks.

- `median_ms` is the median of `times_ms`, after a separately measured
  warm-up in each process. `speedup` divides Bloodshot's median by Goose Shot's.
- `first_frame_speedup` divides Bloodshot's `first_frame_ms` by Goose Shot's.
  Scene preparation can matter more on small frames.
- The depth test uses Bloodshot's `pt_primary` and `pt_hit`. Color uses
  its full CPU `pt_render` path, including per-frame setup, variance
  calculation and copying its four-channel plate. Goose produces RGB.
  Both reuse static scene data and render the whole frame each time.
  Goose's setup includes its angular light index, surface coefficients,
  directional energy lookup and projection of the indexed geometry.
  Allocating and mapping the shared output happens during setup or warm-up.
  A warm frame rebuilds all pixel coverage, shading and visibility.
  No final colors, hit buffers or sample results survive into the next frame.
- Mesh generation, reads, disk writes, removal of Bloodshot's extra channel
  and Python comparisons are outside the measured frame times.

The script validates frame dimensions, sample and mesh counts, byte lengths,
finite output and the presence of visible pixels. The table shows mean
absolute error (MAE), maximum absolute error and the number of differing
mask pixels. The full report also lists root mean square error (RMSE),
buffer hashes and whether each output matched that renderer's first CPU count.

| Check | Default limit | Definition |
| --- | --- | --- |
| `--max-depth-mae` | 0.0001 | Mean distance error where both programs hit geometry, in scene units |
| `--max-miss-rate` | 0.00001 | Fraction of all pixels where exactly one program hit geometry |
| `--max-rgb-mae` | 0.003 | Mean absolute channel error across the entire linear RGB frame |
| `--min-psnr` | 38 dB | RGB peak signal-to-noise ratio, computed as −20 log₁₀(RMSE) with unit peak and no clipping |

The table's depth MAE includes misses. The gate checks common hits and
hit/miss agreement separately. Color masks count pixels whose largest
channel exceeds 0.0001. `foreground_mae` averages over the union of the two
color masks. These masks include effects of lighting and shadows, so only
the depth mask measures geometric coverage. Identical images have infinite
PSNR, represented by `null` in JSON.

The defaults are regression limits for this scene. Very small frames and
other scenes can have different edge coverage. A failed image check sets
`passed` to false, writes the report and exits with status 1. Invalid inputs
or a failed renderer exit with status 2. Goose Shot must also produce identical pixel hashes across worker counts. Passing checks gives status 0.
Timing variation never changes the exit status.

To isolate the effect of lighting interpolation, run the same comparison
twice. Save default buffers with `--save-images build/raw`, then use
`--exact --save-images build/raw-exact` for the second run. Keep both
directories separate from previous comparisons. The following command
checks the matching Goose RGB buffers and reports any difference in lit
masks. The chosen tolerance applies to the 1080p pottery test.

```sh
python3 bench/check_interpolation.py build/raw build/raw-exact --max-error 0.00001
```

## Check a speed target

The comparison itself only checks image quality and consistency. Use
[check_speed.py](check_speed.py) on the saved JSON to test a specific
speedup. It works with Python 3 and the reports alone. Run these commands
from the repository root after measuring both scenes.

```sh
python3 bench/check_speed.py build/report.json build/report-skyline.json
python3 bench/check_speed.py --first-frame --minimum 10 build/report.json
```

By default, every `rgb` case in each file must reach 10× after warm-up.
Use `--minimum N` to change the target, `--mode depth` or `--mode lambert`
to select a different pass and `--first-frame` to include setup. The tool
recalculates each ratio from the individual observations before comparing
it at full precision. It exits with status 0 when all selected cases meet
the target, 1 when any fall below it, or 2 for an invalid report, failed
image checks or an absent pass.

With `--per-launch`, each pair of processes must reach the target. For
each engine the tool takes the median of just that process’s warm frames.
Add `--first-frame` to compare each pair’s setup plus first render. This
can expose variation that a single median across launches hides.

```sh
python3 bench/check_speed.py --per-launch build/repeated.json
python3 bench/check_speed.py --per-launch --first-frame build/repeated.json
```

### Update the performance chart on GitHub Pages

[Explore the measurements](https://mewhhaha.github.io/goose-shot/#performance)
or run `python3 bench/page_timings.py` from the repository root to verify
the chart against the published reports. The direct-light controls select
a scene, CPU count and samples per pixel. The film controls use the total
elapsed time for one or eight Celadon frames, including PNG encoding.

To publish a new run, add the Markdown report and `pottery`, `skyline`,
`celadon` and `celadon-move` JSON files to [results](results) with the
same revision suffix. Run `python3 bench/page_timings.py --write REVISION`
to refresh the summary, the 24 comparisons and the Skyline example shown
when JavaScript is disabled. The generator checks the direct-light meshes,
frame counts, sampling, output format and trials against the published
experiment. Review any changes before updating the captions.

## Replay pixel checks without a Bloodshot build

Use a saved report to check whether a new compiler or renderer changed
any pixels. The [replay script](replay.py) needs the Goose Shot
executable and the same mesh. This example generates Skyline entirely
in Goose, then checks the 1080p buffers with and without interpolation.

```sh
./scripts/build bench/render.goose
./scripts/build bench/scenes/skyline.goose
build/skyline --allow-files . -- build/skyline.mesh
python3 bench/replay.py bench/results/skyline-78ef118.json bench/results/skyline-exact-78ef118.json
```

Pass `--renderer PATH` to check a different build. The script runs only
the renderer you select. It checks the input mesh hash, requests the
recorded pass, resolution, sample count and jobs, then compares the
SHA-256 of every linear float buffer with the recorded Goose Shot hash.
A mismatch exits with status 1. An invalid report, changed mesh or failed
render exits with status 2. This tests deterministic output on the same
platform. To measure speed, use the paired comparison above.

## Compare first frames across Goose builds

Save two standalone builds of `bench/render.goose` as `build/before` and
`build/after`. The following command compares setup and the first exposure
for one and four samples per pixel on the same CPUs. It alternates which
build runs first, launches a fresh process for each observation and checks
the final linear RGB buffers for byte equality. Adjust the CPU list to
your machine. Omit `--size` to measure 320 × 180 previews.

```sh
taskset -c 0-3 python3 bench/compare_setup.py build/before build/after \
    build/bloodshot/pottery.mesh build/skyline.mesh --size 1920x1080 \
    --launches 8 >build/first-frames.json
```

Each process renders a second frame for the output check. Its time is
excluded from the first-frame comparison.

## Check point-light shadows

The [acceleration test](../tests/accel.goose) also runs without Bloodshot.
Its optional stress mode compares 3,968,000 point-light queries to
double-precision ray and triangle intersections. Each of 2,000 deterministic
scenes contains 124 triangles. The test visits four positions on every
triangle from each of four light positions. The usual test suite includes
a smaller set of seeds covering near-edge cases.

```sh
./scripts/build tests/accel.goose build/tests/accel
build/tests/accel -- --stress
```

## Check the full film outputs

The following optional verification uses FFmpeg 8 and the two compiled
pottery films. Follow the [full film setup](bloodshot/README.md#check-the-full-film)
and `./scripts/build bench/pottery.goose` first. Use a fresh plate directory.
The raw benchmark command above needs `--save-images build/raw` and four
CPUs among its tested counts. The script compares the same renderer's
linear channels at its native EXR precision. No PNG colors enter this check.

```sh
mkdir -p build/plates
for s in 1 4; do
    build/pottery --allow-files . --allow-fork -- --at f0 --spp "$s" --jobs 4 \
        --size 1920x1080 --still "build/plates/goose-$s.exr"
    (
        cd "$BLOODSHOT"
        BLOODSHOT_TRACE=cpu BLOODSHOT_SPP="$s" ./target/pottery --at f0 \
            --size 1920x1080 --scale 1 --negative --stills "target/goose-check-$s"
    )
    cp "$BLOODSHOT/target/goose-check-$s/f0.exr" "build/plates/blood-$s.exr"
done
python3 bench/check_plates.py build/raw build/plates >build/plate-check.json
```

## Geometry scaling

Use the same generator and resolution at each density. With `s` segments
the counts are `73*s+10` vertices and `146*s+2` triangles. For example,
these commands compare primary visibility with increasing triangle counts.

```sh
for s in 24 144 1024; do
    mesh="build/bloodshot/pottery-$s.mesh"
    build/bloodshot/fixture "$mesh" "$s"
    python3 bench/compare.py --mesh "$mesh" --modes depth --cores 1 \
        --trials 5 --json "build/depth-$s.json" || break
done
```

## Film builds and iteration

The two optional CLI tests use the same pottery mesh, direct lighting,
one-second duration at 60 fps and first-frame camera as the rendering test.
[pottery.goose](pottery.goose) uses the normal film API and decodes the
mesh once per process. The CLI script needs the two Goose tools, a C11
compiler and Make for the shared mesh. It can run independently of Bloodshot.

To check the Goose film and run the short version of the timing script,
use these commands from the repository root.

```sh
./scripts/setup
make -C bench/bloodshot fixture
./scripts/build bench/pottery.goose
build/pottery --allow-fork --allow-files . -- --lint
build/pottery --allow-fork --allow-files . -- --still build/pottery.png \
    --size 320x180 --spp 4 --at f0 --jobs 4
bench/time-goose.sh 320x180 4 >build/cli-goose-check.log 2>&1
```

For paired measurements use the [full Bloodshot setup](bloodshot/README.md#check-the-full-film)
first, including the copied study in a disposable checkout. Set `BLOODSHOT`
to its absolute path. Choose four available logical CPUs and run the
scripts sequentially. `taskset` is part of util-linux. If changing the
worker count, use the same number of CPU IDs and Goose jobs.

```sh
cmp build/bloodshot/pottery.mesh "$BLOODSHOT/target/pottery.mesh"
taskset -c 0-3 bench/time-goose.sh 1920x1080 4 >build/cli-goose.log 2>&1
taskset -c 0-3 bench/bloodshot/time-cli.sh "$BLOODSHOT" >build/cli-bloodshot.log 2>&1
taskset -c 0-3 python3 bench/cli_results.py "$BLOODSHOT" >build/cli.json
```

Each script reports elapsed wall time, user CPU and system CPU time in
seconds. For the standard four-worker run, `cli_results.py` checks the
mesh and all PNG dimensions and digests before calculating the medians.
Use the same CPU list for the reporting command so that the CPU IDs it
records match the timed runs.
The first build is a single observation with an empty compiler
cache. Tool installation, mesh generation, source staging and shell script
setup are excluded. There is no system page-cache flush. Use the median
wall time within each group of three for the other measurements.

1. Rebuild the same source three times.
2. Change roughness from 0.55 to 0.54, then 0.56 and back to 0.55, rebuilding after each edit.
3. Launch the film three times to lint the 60 frames.
4. Launch three separate processes for each of 1 and 4 spp to produce PNGs
   of frame zero. The script compares the three outputs at each sample
   count byte for byte and prints their SHA-256 digest.

The Goose script copies the film, fixture reader and current library to a
fresh directory under `build/`. It calls `scripts/build` for every build,
with a private `SHOT_WASM_CACHE` and `GOOSEW_DAEMON=0`.
Goose checks dependencies on every invocation. The build
script reuses the native executable for identical Wasm input when the
wtime binary, flags and previous executable still match their fingerprints.
It checks that the edited roughness changes the Wasm and that the final
source matches the original. The Bloodshot script uses a new
`BLOOD_CACHE_DIR` and calls `./scripts/bloodshot build pottery` in its
checkout. Both scripts delete their private compiler caches at exit and
retain the PNGs in the directory printed at the start of the log.

These results describe the complete tools, including differences in their
validation, build systems and display pipelines. Goose copies the static
scene arrays into each frame and validates their contents. Bloodshot uses
its own film audit and Linux presentation path, which requires a Vulkan
adapter even with CPU tracing. A PNG timing includes process startup,
grading and encoding. Compare independent renderers with the raw test
above, which checks scene-linear images before either display transform.

### Time the launcher on unchanged game assets

Run `taskset -c 0 python3 bench/time_launcher.py` from the repository root
with an available CPU. The script builds Wayfinder, Postmark and Cordial in
separate temporary directories and times eight pairs of `--info` launches
for each. Each pair compares the default `build/.goosew` cache with
`SHOT_WASM_CACHE=`. The order alternates and both modes reuse the same
native executable. The timer includes import checks and program startup.
The initial build and the checks on the returned metadata, Wasm and native
bytes are outside the timer. No frames are rendered.

## Measure model and texture reuse

Compare two versions of the Orbit executable on all 48 frames. This
test needs Python 3 and the two Goose compilers. It runs without a
Bloodshot checkout. Use Bash, choose one available CPU and build each
revision against its own copy of the library. These commands reproduce
the [pixel sharing comparison](results/inputs.md#sharing-decoded-pixels).
For [the earlier decoding test](results/inputs.md#decoding-once-per-run),
use `87c6e94` and `42d9cab` in place of the two revisions below.

```bash
./scripts/setup
export PATH="$PWD/.tools/goose-to-wasm-v2026.6-35/bin:$PWD/.tools/wtime-v0.18.59:$PATH"
for rev in 3968505 cb28c96; do
    mkdir -p "build/inputs/$rev"
    git archive "$rev" src scripts examples | tar -x -C "build/inputs/$rev"
    (cd "build/inputs/$rev" && ./scripts/build examples/orbit.goose)
    cp "build/inputs/$rev/build/orbit" "build/inputs/orbit-$rev"
done
taskset -c 0 python3 bench/time_inputs.py build/inputs/orbit-{3968505,cb28c96} \
    --launches 6 >build/inputs/textures.json
```

Each launch validates all poses or streams all 48 RGB frames through a
pipe at 160 × 90 and one sample per pixel. The script alternates launch
order. It compares all PPM headers, lengths and SHA-256 digests before
reporting medians. One case uses two gallery PNGs as a material texture
and panorama. The control uses the same Orbit film without either file.
Both times include startup, file reads and decoding. The pipe test also
includes rendering, grading, PPM encoding and reading back the bytes.

To time animated glTF validation, add the following optional inputs from
[Khronos glTF Sample Assets](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/6927e3f720516e33929f0361d564a2c075f4b3d2/Models).
See the individual models for their licenses. The test samples clip
zero and checks the validation count for every launch.

```bash
base=https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/6927e3f720516e33929f0361d564a2c075f4b3d2/Models
mkdir -p build/inputs/models
for name in AnimatedCube.gltf AnimatedCube.bin AnimatedCube_BaseColor.png; do
    curl -fsSL "$base/AnimatedCube/glTF/$name" -o "build/inputs/models/$name"
done
for model in BoxAnimated BrainStem Fox MorphStressTest; do
    curl -fsSL "$base/$model/glTF-Binary/$model.glb" -o "build/inputs/models/$model.glb"
done
taskset -c 0 python3 bench/time_inputs.py build/inputs/orbit-{3968505,cb28c96} \
    --launches 6 --models build/inputs/models >build/inputs/all.json
```

## Time the Celadon port

This additional test runs the original Bloodshot flagship film and its
[Goose port](../docs/from-bloodshot.md). It records wall time from process
launch to a finished PNG for frame 57. Use the same Linux build and Vulkan
setup as the [complete film check](bloodshot/README.md#check-the-full-film).
Set `BLOODSHOT` to the checkout path. Adjust the CPU list for your machine.

```sh
(cd "$BLOODSHOT" && ./scripts/bloodshot build celadon)
./scripts/build examples/celadon.goose
taskset -c 0-3 python3 bench/time_celadon.py "$BLOODSHOT" --trials 3 \
    --save-images build/celadon-comparison >build/celadon.json
```

The [script](time_celadon.py) alternates which film runs first. It requests
four samples per pixel and five bounces at 640 × 360 and 1920 × 1080.
Each process receives the same CPU set. Both films use the lens, two panels
and environment from the original study. Bloodshot uses the authored
filtering and cinema grade, a 1× backing scale and CPU tracing.
Goose uses bloom, vignette and three denoising passes at strength 0.95
and range 0.3. Bloodshot writes an RGBA PNG and Goose Shot writes RGB.
Both commands explicitly set the shutter angle to zero. A bare Bloodshot
`--still` preserves camera motion during exposure. Sampling, materials,
filters and display transforms differ. The script records the PNG hashes
and checks dimensions. It measures the complete tools and makes no
cross-engine image equivalence claim.

### Include shared lighting

To add the [optional preview mode](../docs/films.md#preview-indirect-lighting)
to the same experiment, use the commands below. The third command needs
FFmpeg for decoding. It checks the hashes of both 1080p Goose images
against trial one, then compares their 8-bit RGB values with the
[48-sample reference](../docs/gallery/celadon.png) from the gallery.

```sh
./scripts/build examples/celadon.goose
taskset -c 0-3 python3 bench/time_celadon.py "$BLOODSHOT" --trials 3 \
    --include-preview --save-images build/celadon-rate >build/celadon-rate.json
python3 bench/check_celadon.py build/celadon-rate --report build/celadon-rate.json
```

The `--preview` preset uses the same executable, camera sample count and
bounce limit. It uses balanced lens and panel samples, `--shade-block 4`,
denoising range 0.65 and four filter passes. This reduces the number of
independent light paths. Reports before the preset used ordinary lens
and panel samples with the same block size and denoising. The test
rotates the launch order. Speedups compare median wall times at each
resolution. The image check compares the two Goose modes with the same
higher-sample Goose image. It does not evaluate Bloodshot's display grade.

### Time the camera move

Add `--sequence` to deliver eight consecutive PNGs from one process
instead of launching a film for each still. Frames 50 through 57 cover a
moving part of Celadon's camera lift. Each launch starts in a fresh
directory and includes scene setup, all samples, filtering and PNG
writes. This test exercises reuse across poses.

```sh
taskset -c 0-3 python3 bench/time_celadon.py "$BLOODSHOT" --sequence --trials 3 \
    --include-preview --save-images build/celadon-move >build/celadon-move.json
```

The report lists each batch time and the median time per frame.
It records the eight PNG hashes in frame order for every launch.
The script checks dimensions and distinct images, and reports whether
each engine produced identical results across launches. Files saved
with `--save-images` include the frame number, for example
`preview-1920x1080-f57.png`. Compare that file with the same frame
rendered individually to check repeatability.

[Check the batch](check_move.py) against a frame 57 report from the
same binaries and settings. The checker verifies the trial order,
medians, speedups and repeatability in both reports and compares
the final frame's hash in each mode at both sizes. The reports can
have different numbers of launches. Pass the original single-frame timing report as
the second argument.

```sh
python3 bench/check_move.py build/celadon-move.json build/celadon-rate.json
```

For a quality check, render eight 48-sample reference frames at 640 × 360.
FFmpeg decodes the images to display RGB. The script compares the full
and preview PNGs with the corresponding reference frames. It also
compares changes in each channel between adjacent frames. For images
`I` and references `R`, `change_mae` is the mean absolute value of
`(I[t] − I[t−1]) − (R[t] − R[t−1])`. The two means cover eight images
and seven frame pairs. Display values run from 0 to 255 per channel, so
absolute differences in changes can reach 510. Smaller
errors indicate closer agreement with the reference. The second measure
can respond to edge blur, sampling noise and changes in reflections.
It does not track objects or isolate visible flicker.

```sh
./goose-shot celadon --size 640x360 --at f50,f51,f52,f53,f54,f55,f56,f57 --seed 191 \
    --spp 48 --bounces 5 --jobs 4 --shutter 0 --denoise 0.95 --denoise-range 0.3 \
    --denoise-passes 3 --stills build/celadon-reference
python3 bench/check_move.py build/celadon-move.json build/celadon-rate.json \
    --images build/celadon-move --reference build/celadon-reference
```

### Audit the preview on five films

Run the [gallery comparison](check_preview.py) from the repository root
with Python 3, FFmpeg and the installed compilers. It builds each film,
reads the existing gallery PNG at its original resolution and compares
the displayed RGB channels on a 0–255 scale.

```sh
mkdir -p build
python3 bench/check_preview.py --full --jobs 1 >build/preview-quality.json
```

All modes use four camera samples, the gallery bounce limit and a closed
shutter. **Preset** is `--preview`. **Manual** uses `--spp 4 --shade-block 4`
and ordinary lens and panel samples. **Full** uses `--shade-block 1`.
All three use denoising strength 0.95, range 0.65 and four passes. Omit
`--full` to skip the costliest mode. For a quick check, add
`--films cascade --seeds 191`.

Each cell gives the mean absolute error / RMS error, averaged over
seeds 191, 7, 931 and 633. Lower is closer to the gallery image.
The [per-seed results](results/preview-quality-7b26ab3.json) from
[7b26ab3](https://github.com/mewhhaha/goose-shot/tree/7b26ab3a4ba1232452008abda77a4d74a799cb20)
also include peak error, PSNR and image hashes.

| Film | Frame | Pixels | Reference spp | Bounces | Preset | Manual | Full |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Celadon | 57 | 1920 × 1080 | 48 | 5 | 1.016 / 2.748 | 1.251 / 3.195 | 0.704 / 2.461 |
| Endgame | 29 | 640 × 360 | 64 | 2 | 3.785 / 7.813 | 4.036 / 8.168 | 2.760 / 6.123 |
| Cascade | 40 | 640 × 360 | 48 | 2 | 1.916 / 6.080 | 1.954 / 6.110 | 1.009 / 3.679 |
| Silk | 31 | 640 × 360 | 64 | 2 | 2.338 / 7.567 | 2.396 / 7.583 | 1.054 / 3.766 |
| Tide | 0 | 960 × 540 | 96 | 2 | 2.170 / 5.797 | 2.211 / 5.994 | 1.649 / 4.964 |

The preset reduced mean absolute error relative to manual block sampling
in all 20 scene and seed pairs. The reduction in the four-seed mean ranged
from 1.8% on Tide to 18.8% on Celadon. RMS error improved in 16 pairs.
Full shading gave the lowest errors by both measures in all 20 pairs.
The gallery stills have finite sampling noise and different filter
settings. This check covers one frame per film and cannot measure
flicker or retention of fine detail in motion.

## Check the filter on a noisy preview

Compile Celadon and run the [preview comparison](check_denoise.py).
This test takes longer than a single preview because it also renders
two references at 128 samples per pixel.

```sh
./scripts/build examples/celadon.goose
python3 bench/check_denoise.py --jobs 4 >build/denoise.json
```

All plates use frame 57 at 640 × 360, five bounces, seed 191 and a fixed
camera. The script compares the 8-bit RGB output of the film at 4 and 16
samples per pixel with two 128-sample targets. One reference is unfiltered
and one uses a single pass. Each preview uses the same sampling settings
across the three filter configurations. Results include each PPM digest,
mean absolute channel difference in byte levels, RMS error, maximum
difference and PSNR relative to 255. An exact match has null PSNR.
This measures one film's output. A finite reference still has noise and
cannot establish that a filter preserves every detail. Pass another
compiled film to `--film` with `--frame` and `--bounces` to try your own
scene.

## Versions and scope

- [scripts/setup](../scripts/setup) pins
  [goose-to-wasm v2026.6-35](https://github.com/mewhhaha/goose-to-wasm/releases/tag/v2026.6-35)
  and [wtime-aot v0.18.59](https://github.com/mewhhaha/wtime/releases/tag/v0.18.59)
  by release and SHA-256. [scripts/build](../scripts/build) selects optimized
  Wasm64 and the x64 backend. The reports use wtime's native CPU
  selection. Leave `SHOT_CPU` unset to reproduce it on your machine.
  The workload is in [render.goose](render.goose)
  and [fixture.goose](fixture.goose).
- The [reference harness](bloodshot/reference.c) uses the unmodified Linux
  C renderer at [anomalyco/bloodshot c5612c0](https://github.com/anomalyco/bloodshot/tree/c5612c0df46951f28f5bdbe543177db1345400e1).
  Its [Makefile](bloodshot/Makefile) selects C23, `-O3` and `-march=native`.
  CPU tracing is forced. The reference was checked with Clang 20.1.8.
- Save the two checkout revisions and compiler versions with published
  numbers. The JSON identifies both executables and the mesh by SHA-256
  and records the OS, CPU model, affinity, CPU quota where available and
  exact command line. It cannot infer source revisions from arbitrary binaries.

A depth speedup only describes primary visibility. Color results describe
this direct-light scene at the selected geometry, resolution and sample
count. Neither pass measures indirect lighting, GPU throughput, interactive
playback, video encoding or compilation. See the [full Blood film check](bloodshot/README.md#check-the-full-film)
for independent EXR validation and separate CLI build and iteration timings.
