# Timing skinned animation export

Exporting four seconds of the [Footfall](../../docs/footfall.md)
domestic shorthair tabby at 480 Hz took 42.71 CPU seconds, down
from 103.41 on the same host. The 1,921-key GLBs are byte-identical.
The timings include building the coat, evaluating and checking
every pose, and writing the GLB.

| Film | Skinned vertices | Keys | Before (CPU s) | After (CPU s) | Speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| Footfall tabby, left-lead gallop | 39,031 | 1,921 | 103.41 | 42.71 | 2.42× |
| [Four-joint sphere](../skin_export.goose) | 40,401 | 73 | 4.007 | 1.520 | 2.64× |

The cat uses `animal=1`, `gait=3`, `stage=0`, `lead_left=1` and eight
subdivisions per 60 Hz frame. The other controls keep their defaults
of `strength=1`, `brace=0.4`, `impact=0`, `hit_time=1.5` and `view=0.44`.
The sphere uses four weights at every vertex and shares the scene
with a rigid box.
Its simple construction makes the repeated work easier to isolate.

## What changed

In a separate 73-key cat export with `--range 0:36 --animation-substeps 2`,
the two deformation passes took roughly 70% of the sampling loop.
We timed both calls to `asset::pose_geometry` with `clock_ns()` before
optimizing them.
`rig::attach` poses the surface for the film. The exporter independently
poses it again to catch edits to the joints or surface after attachment.

Both passes still run. The inner loop accumulates the four columns
directly and computes the inverse-transpose normal from cofactors.
The code preserves the order of the floating-point operations.
Binding and validation allocate known array lengths up front. The scene
receives the finished streams once, including any corrected face winding.

## Repeat the measurement

The host ran Linux x86-64 on an AMD EPYC 7763. Each fresh process ran
on one logical CPU. Add user and system time from Bash's `time`.
Compilation, hashing and file comparisons are outside the timer.
These are measurements on a shared machine and will vary with load.

The table uses one full tabby export for each build. A separate pair
measured 102.59 and 43.33 CPU seconds. All four outputs matched.
For the sphere the table uses the median of three launches per build.
The individual times were 3.944, 4.007, 4.101 seconds before
and 1.618, 1.438, 1.520 seconds after. All six outputs matched.

Use a checkout with history and the pinned compilers installed by
`./goose-shot setup` (goose-to-wasm v2026.6-35 and wtime v0.18.59).
The script copies the same film and art to two temporary directories
under `build/`. It substitutes just the four original implementation
files from [ad01135](https://github.com/mewhhaha/goose-shot/commit/ad01135043612dcec27e43ff86e9937e6d69ab73)
for the first build. Run in Bash from the repository root.

```bash
(
set -euo pipefail
export GOOSEW_DAEMON=0 SHOT_CPU=native SHOT_DEBUG=0
cpu=$(python3 -c 'import os; print(min(os.sched_getaffinity(0)))')
taskset -cp "$cpu" "$BASHPID" >/dev/null
mkdir -p build
work=$(mktemp -d build/skin-export.XXXXXX)
for variant in before after; do
    dest="$work/$variant"
    mkdir -p "$dest"
    git archive HEAD src studies examples/rig/footfall.goose bench/skin_export.goose |
        tar -xf - -C "$dest"
    if [[ $variant == before ]]; then
        git archive ad01135 src/{asset_pose,asset_scene_skin,scene_skin,types}.goose |
            tar -xf - -C "$dest"
    fi
    scripts/build "$dest/bench/skin_export.goose" "$dest/sphere"
    scripts/build "$dest/examples/rig/footfall.goose" "$dest/cat"
done
sha256sum "$work/after/studies/footfall_cat.goose"
TIMEFORMAT='user %U sys %S'
for variant in before after; do
    dest="$work/$variant"
    for run in 1 2 3; do
        time "$dest/sphere" --allow-files . --allow-fork -- \
            --export-animation "$dest/sphere-$run.glb"
        cmp "$work/before/sphere-1.glb" "$dest/sphere-$run.glb"
    done
    time "$dest/cat" --allow-files . --allow-fork -- \
        --set animal=1 --set gait=3 --set stage=0 --set lead_left=1 \
        --range 0:240 --animation-substeps 8 --export-animation "$dest/cat.glb"
done
cmp "$work/before/cat.glb" "$work/after/cat.glb"
sha256sum "$work"/{before,after}/{cat,sphere-1}.glb
)
```

The recorded SHA-256 values identify the model source and both output
files. For later changes to the films, compare the two builds of the
same source with `cmp`.

```text
180744b22e208f846f6c71e9076ce91f2f33b1af01e05fd62474979da807ef03  studies/footfall_cat.goose
d9eada25cd92c79d46ba3cb70c0b520bbb3112254ff3e23ccfb5e836cd72fa14  cat.glb
37ad3c77f902276fdf5912daa8022243be0ec512efabc8265c8b2cbcda7c341b  sphere-1.glb
```
