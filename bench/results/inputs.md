# Reusing models and textures across a sequence

The same 48-frame Orbit preview with a texture and panorama took **954 ms**
after the change, down from **2,323 ms**. Both versions wrote identical
frames. The improvement depends on how much time the film spends decoding
files. The control film without external inputs took 679 ms, down from 710 ms.

This comparison uses two versions of Goose Shot. [87c6e94](https://github.com/mewhhaha/goose-shot/tree/87c6e942abfc79121aa623bafb5d4f385266a013)
reloaded external assets for every pose. [42d9cab](https://github.com/mewhhaha/goose-shot/tree/42d9cab2ec65d2cc8413c4bd2477c2b48eabc0d1)
decodes them once per run and evaluates animated transforms, morph weights
and joint matrices at each sample time. See the [separate comparison with
Bloodshot](4c8902f.md) for renderer and compiler timings.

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

[Raw times, execution order and hashes](inputs-42d9cab.json) ·
[Reproduce with the included PNGs or the optional Khronos samples](../README.md#measure-model-and-texture-reuse)
