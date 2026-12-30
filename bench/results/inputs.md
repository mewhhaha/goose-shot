# Reusing models and textures across a sequence

## Reusing a scene as the camera moves

In Celadon the camera rises past a stationary cup. Reusing the previous
geometry, acceleration data and shadow grids reduced a 48-frame render
from **1,183 ms to 708 ms**. When the camera moves, Goose Shot updates
the projection. Every frame still runs visibility, shading and output.

These are two versions of Goose Shot. [7b26ab3](https://github.com/mewhhaha/goose-shot/tree/7b26ab3a4ba1232452008abda77a4d74a799cb20)
rebuilt the scene on every pose. [6719c5f](https://github.com/mewhhaha/goose-shot/tree/6719c5fdc4966471a24297aad9123b6d1cd10486)
reuses unchanged data across adjacent poses, with a 32 MiB limit on
geometry snapshots. The imported version replaces the film geometry
with a static GLB exported from Endgame. Orbit has a fixed camera, so
this replacement produces the same image 48 times.

| Film | Geometry | Distinct images | Rebuild | Reuse | Speedup |
| --- | --- | ---: | ---: | ---: | ---: |
| Orbit | Moving | 48 | 623.25 ms | 623.68 ms | 1.00× |
| Orbit | Imported board | 1 | 919.07 ms | 245.95 ms | 3.74× |
| Celadon | Cup | 35 | 1,182.80 ms | 708.31 ms | 1.67× |
| Celadon | Imported board | 35 | 1,539.89 ms | 544.70 ms | 2.83× |

The [first version](sequence-817728a.json) spent time comparing vertex
buffers even after detecting moving instances. Orbit took 611 ms versus
575 ms in its paired control. The revision skips those comparisons
while instances move and refreshes the snapshot when they stop.

Each cell reports the median wall time over six launches on CPU 0.
The [harness](../time_sequence.py) alternates launch order and checks
complete PPM streams at 160 × 90 with one worker, one sample and one
bounce. All four streams matched byte for byte across all three versions.
[Raw timings and hashes](sequence-6719c5f.json) include process startup,
asset loading and output to a pipe. These small previews emphasize the
cost of setting up frames. At higher sample counts shading takes a larger
share of the time.

To reproduce the comparisons from the project root on Linux after
`./goose-shot setup`, use the same exported board for every launch.

```sh
export PATH="$PWD/.tools/goose-to-wasm-v2026.6-35/bin:$PWD/.tools/wtime-v0.18.59:$PATH"
for rev in 7b26ab3 817728a 6719c5f; do
    dst="build/sequence-$rev"
    mkdir -p "$dst"
    git archive "$rev" src scripts examples | tar -x -C "$dst"
    (cd "$dst" && scripts/build examples/orbit.goose && scripts/build examples/celadon.goose)
done
./goose-shot endgame --at f29 --export build/board.glb
for rev in 817728a 6719c5f; do
    taskset -c 0 python3 bench/time_sequence.py build/sequence-7b26ab3/build \
        "build/sequence-$rev/build" build/board.glb >"build/sequence-$rev.json"
done
```

## Sharing decoded pixels

In a 48-frame Orbit preview with a texture and panorama, sharing the
decoded pixels reduced the time from **831 ms to 717 ms**. The two
versions produced identical bytes on every render. Validating the same
poses took **61 ms**, down from **147 ms**.

[3968505](https://github.com/mewhhaha/goose-shot/tree/396850592d1773544e5a64dd9291002f23b417ca)
decoded the images once and copied and checked their pixels on each pose.
[cb28c96](https://github.com/mewhhaha/goose-shot/tree/cb28c966e74b8eeafd593fd6745004acea1460c2)
checks the pixels once per invocation and shares the original arrays
read-only. Pixel values created by the film and texture references are
still checked on every pose.

| Task | Inputs | Copy per pose | Share pixels | Speedup |
| --- | --- | ---: | ---: | ---: |
| Validate | AnimatedCube.gltf | 100.13 ms | 51.27 ms | 1.95× |
| Validate | BoxAnimated.glb | 27.23 ms | 26.66 ms | 1.02× |
| Validate | BrainStem.glb | 708.75 ms | 713.13 ms | 0.99× |
| Validate | Fox.glb | 326.07 ms | 155.18 ms | 2.10× |
| Validate | MorphStressTest.glb | 68.05 ms | 70.34 ms | 0.97× |
| Validate | Two PNGs | 146.58 ms | 60.69 ms | 2.42× |
| Render | Two PNGs | 830.92 ms | 716.71 ms | 1.16× |
| Validate | No external inputs | 29.57 ms | 28.89 ms | 1.02× |
| Render | No external inputs | 526.86 ms | 558.55 ms | 0.94× |

The control render without file inputs was 6% slower in this run.
Validation times for BrainStem and MorphStressTest also rose slightly.
The largest gains were for models with image maps. Each entry is the
median of six launches per build using the [same test protocol](#method).
Both render streams also matched the hashes from the earlier study.

[Raw times, execution order and hashes](inputs-cb28c96.json)

## Decoding once per run

The same 48-frame Orbit preview with a texture and panorama took **954 ms**
after the change, down from **2,323 ms**. Both versions wrote identical
frames. The improvement depends on how much time the film spends decoding
files. The control film without external inputs took 679 ms, down from 710 ms.

This comparison uses two versions of Goose Shot. [87c6e94](https://github.com/mewhhaha/goose-shot/tree/87c6e942abfc79121aa623bafb5d4f385266a013)
reloaded external assets for every pose. [42d9cab](https://github.com/mewhhaha/goose-shot/tree/42d9cab2ec65d2cc8413c4bd2477c2b48eabc0d1)
decodes them once per run and evaluates animated transforms, morph weights
and joint matrices at each sample time. See the [separate comparison with
Bloodshot](2b1e303.md) for renderer and compiler timings.

| Task | Inputs | Reload per pose | Load once | Speedup |
| --- | --- | ---: | ---: | ---: |
| Validate | AnimatedCube.gltf | 940.42 ms | 90.32 ms | 10.41× |
| Validate | BoxAnimated.glb | 29.73 ms | 27.72 ms | 1.07× |
| Validate | BrainStem.glb | 943.24 ms | 686.22 ms | 1.37× |
| Validate | Fox.glb | 3,863.76 ms | 337.97 ms | 11.43× |
| Validate | MorphStressTest.glb | 91.79 ms | 59.37 ms | 1.55× |
| Validate | Two PNGs | 1,442.53 ms | 130.78 ms | 11.03× |
| Render | Two PNGs | 2,322.91 ms | 954.34 ms | 2.43× |
| Validate | No external inputs | 31.97 ms | 31.86 ms | 1.00× |
| Render | No external inputs | 709.97 ms | 678.69 ms | 1.05× |

[Raw times, execution order and hashes](inputs-42d9cab.json)

## Method

Each number is the median wall time for a complete sequence. We ran six
fresh processes per build for each case, alternating which build went
first in each pair. The host was an AMD EPYC 9V74 on Linux with both
versions pinned to logical CPU 0. Both used goose-to-wasm v2026.6-35
and wtime-aot v0.18.59. Builds and downloads are excluded. The operating
system's file cache was left intact.

- **Validate** runs `--lint` on all 48 poses, without tracing pixels. For
  the Khronos samples this includes posing the first animation. Different
  models spend different amounts of time building posed meshes.
- **Render** streams 48 frames through `--pipe` at 160 × 90 with one
  sample per pixel. The timer includes startup through receipt of the
  last byte. The benchmark checks the PPM framing and compares the SHA-256
  of every full stream. It runs without a video encoder.
- **Two PNGs** uses the Orbit gallery still on material 0 and the Kinetic
  still as the environment. The pair exercises image loading at a fixed
  cost across both revisions.

[Reproduce with the included PNGs or the optional Khronos samples](../README.md#measure-model-and-texture-reuse)
