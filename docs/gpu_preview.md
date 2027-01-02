# GPU rendering

Use the usual film command. Goose Shot looks for a hardware adapter first.
It uses the CPU when it cannot open one or a frame needs a feature the
adapter cannot draw. The same choice applies to `render`, `movie`, image
sequences and atlases.

```sh
./goose-shot probe --devices --json
./goose-shot orbit --at f4 --preview-json --still build/orbit.png
./goose-shot orbit --at f4 --cpu --still build/reference.png
./goose-shot movie orbit build/loop.mp4 --gpu
```

| Request | Behaviour |
| --- | --- |
| Default | Try wgpu hardware, then an installed OpenGL hardware backend if wgpu cannot open a device. Use CPU for unsupported draws. |
| `--cpu` | Skip adapter discovery and draw on the CPU. |
| `--gpu` | Require hardware for every draw. Stop on missing hardware, unsupported settings or device failure. |
| `gpu FILM` | Make a fast hardware preview with one sample and one bounce. Override settings with the usual film flags. |

A failed strict movie leaves the destination untouched. An interrupted
sequence can contain successful earlier frames. Use `--resume` to reuse
matching files. For draws that use a device, the receipt includes
the adapter, shader revision and hardware requirement. A frame drawn
entirely by the CPU can resume on a CPU-only host. A previous automatic run cannot satisfy a
strict GPU request. The bare film executable uses the CPU.

## Install and select a device

Run [setup](../scripts/setup) for the pinned Goose and wtime compilers.
Setup also tries to install [wgpu-py](https://github.com/pygfx/wgpu-py)
in `build/wgpu-env`. This step requires Python 3.11 or later with
`venv`, pip and a compatible wheel. A failed GPU setup leaves the
CPU renderer available. To retry just the GPU step, run

```sh
./goose-shot gpu --setup
./goose-shot gpu --devices
./goose-shot rig/footfall --set gait=3 --at f13 --backend wgpu --gpu --preview-json --still build/paw.png
```

Use `SHOT_GPU_PYTHON` to choose another interpreter with the rendering
dependencies. For example, an existing environment with ModernGL and
glcontext can run the optional [OpenGL backend](../engine/opengl/).
The two backends number their adapters independently. Pair
`--backend wgpu` or `--backend opengl` with `--device 0` to select an
index from the list. Software adapters such as llvmpipe require the
explicit test option `--device software` and cannot satisfy `--gpu`.

With `--preview-json`, read the **frame** record to learn which renderer
drew the image. A hardware setup record alone tells you only that the
driver opened. If a device fails during a multi-sample shutter, a
`mixed` frame reports its `gpu_draws` and the fallback reason. Check `reason`
on a CPU frame, `render_ms` and `save_ms` for film timings and `elapsed_ms`
for the whole session so far. Pipe
mode writes diagnostics to standard error to leave the video stream
intact. Emit custom film logs to standard error too.

The [Footfall](footfall.md) and [Postmark](postmark.md) clip scripts
use the same default and accept either renderer flag. For example,
`./scripts/footfall-clips dog --gallop --poster --gpu` requires hardware.
Use `./scripts/character-clips impact --cpu` to render both views on CPU.

## What runs on hardware

The [wgpu host](../engine/webgpu/device.py) runs a
[WebGPU compute shader](../engine/webgpu/preview.wgsl). The film still
evaluates the pose, transforms meshes, maintains the index of nearby
triangles, combines shutter samples, runs screen effects and writes
the final image. The GPU follows camera, shadow and reflected rays.
The host stays open across all frames of a single invocation. Use a
range instead of opening a new process for each frame.

WebGPU compiles the shader on the first draw. Both hosts leave out
unused paths for decals and triplanar textures, material graphs, glass,
surface finishes and packed images. A new combination in a later frame can trigger
another compile. The device keeps each version for reuse. Check
`pipeline_ms` in the frame record or `stats.pipelineMs` in the browser
to separate this cost from drawing the frame.

On Linux with NVIDIA, the host gives the driver a local directory
(`build/wgpu-cache`) to reuse compiled shaders across commands. It
preserves a configured `__GL_SHADER_DISK_CACHE_PATH` or a disabled
driver cache. A read-only installation can still render.

- All 12 image passes, orthographic and perspective cameras, crop
  windows, aperture, transparent backgrounds and masked cutouts.
- For [screen effects](screen.md) the GPU renders colour, depth and normals
  with the required margins. Goose runs the custom effect on those images.
- Direct and indirect lighting, point, spot and area lights, suns,
  panoramas, shadows, GGX reflection, normal and material maps, vertex
  colours, UV sets, patterns, clearcoat and specular strength and colour maps.
- Clear or rough glass, thin sheets, refraction, total internal reflection
  and transmission maps. Use the CPU for materials with positive thickness.
- Brushed highlights follow the grain of a surface. Cloth sheen and
  anisotropy accept textures, authored tangents and UV rotations.
- Subsurface scattering spreads diffuse light across a surface, keeping
  the original light at silhouettes, material boundaries and gaps.
- Triplanar textures can follow objects or stay fixed in world space.
  A frame supports up to 4,096 projected decals with at most 256
  per receiver. Extreme transforms use the CPU.
- Material graphs of up to 96 operations with at most 16 simultaneously
  live values. Wear layers can use constant, vertex, image or procedural masks.
- Up to 64 samples per pixel and 12 bounces. The [lighting preview](films.md#preview-indirect-lighting)
  shades each hit on the GPU. Use `--cpu` for shared shading.
- At most 8,192 pixels on either axis and 8,388,608 pixels per draw,
  including screen margins. Up to 256 lights, 2,097,152 transformed
  vertices and 2,097,152 faces. A binding can hold 128 MiB and the
  full request can hold 384 MiB. Lower adapter limits also apply.

[Check a validated pose](../src/gpu_wgpu.goose) with
`gpu_preview::wgpu_limits(scene, settings, window)`. An empty result
allows the upload checks to proceed. The CPU handles scenes with no
visible geometry, material volumes, alpha blending, graphs that exceed the
limits, combined graph and wear materials, filtered gloss and explicit shared
shading. Multilayer EXR, inspection, lint and
model export run directly in the film. The separate OpenGL renderer
supports a smaller set, mainly one point light, one sample and beauty
or depth. Check `gpu_preview::compatible(scene, settings)` for that path.

The native launcher currently targets [Linux x86-64](probe.md).
[wgpu](https://github.com/gfx-rs/wgpu) can also use Metal and Direct3D 12
on their respective platforms. That portability applies to the GPU
layer. Other native systems still need a working compiler, runtime and
host. Use the [sandbox](sandbox.md) for unfamiliar Goose sources.

## Large image maps

Three 2048 × 2048 RGB images occupy 144 MiB as decoded floats. When
the images together exceed 128 MiB, the uploader tries a separate
lookup table of up to 256 distinct float values per plane. This fits
ordinary 8-bit channels even after conversion to linear light. Both
colour and opacity must fit their tables. Otherwise the image stays
in its original form. The shader looks up the original values before
filtering. No image is resized or quantized.

Packing stops when the remaining images fit. The existing binding and
total upload limits still apply. If the result is too large, the film
reports a CPU fallback. Check the frame event in `--preview-json` for
the backend that drew the image. Existing packets work unchanged.
For a packet with packed images, use the browser module and shader
from the same checkout as the film.

Try the [three-map tile](../tests/wgpu_texels.goose) on a software
adapter after `./goose-shot gpu --setup`.

```sh
./goose-shot tests/wgpu_texels.goose --at f0 --size 384x288 --spp 8 --bounces 1 --exact \
  --backend wgpu --device software --preview-json --still build/tile.png
```

| CPU | Software WebGPU |
| --- | --- |
| ![Reference inlaid tile](gallery/maps-cpu.png) | ![Tile with a packed colour map and two raw maps](gallery/maps-software.png) |

## Replay a draw in a browser

Save the first WebGPU draw of a trusted film. Choose a new filename.

```sh
./goose-shot orbit --gpu --at f4 --size 640x360 --save-packet build/orbit.gsp --still build/orbit.png
```

Serve the packet together with [preview.mjs](../engine/webgpu/preview.mjs)
and its sibling `preview.wgsl` on localhost or HTTPS. In a module on
that page, open the adapter once and close it after the last draw.

```js
import { openPreview } from './engine/webgpu/preview.mjs'

const renderer = await openPreview({ device: 'gpu' })
try {
  const { width, height, pixels, stats } = await renderer.replay('./build/orbit.gsp')
  console.log(stats.backend, width, height, pixels.length)
} finally {
  renderer.close()
}
```

`pixels` contains four floats per pixel in row order, starting at the
top. The first three hold the linear result and the last holds the
spatial hit count. The packet represents one camera draw before the
film's post-processing. It contains scene data, including textures.
For browser fallback, supply `openPreview({ fallback })` with a
function that returns the CPU float buffer for the parsed packet.
The browser module does not include a Goose runtime.

## Verify the renderer

Run from the checkout after the test films have been built by
`./goose-shot test`. The normal suite includes hardware-independent
fallback and failure checks. The commands below require actual
hardware. The browser check also needs Playwright and Chromium.

```sh
build/wgpu-env/bin/python tests/wgpu_parity.py --require-gpu
build/wgpu-env/bin/python tests/wgpu_screen.py --require-gpu
build/wgpu-env/bin/python tests/wgpu_graph.py --require-gpu
build/wgpu-env/bin/python tests/wgpu_fibers.py --require-gpu
build/wgpu-env/bin/python tests/wgpu_projection.py --require-gpu
build/wgpu-env/bin/python tests/wgpu_optics.py --require-gpu
python3 tests/wgpu_browser.py --require-hardware
python3 tests/asset_render.py --require-gpu
```

When comparing frames, check both linear colour and coverage at edges.
The CPU rasterizer and GPU ray intersections can differ at shared
triangle boundaries. Use a fixed `--cpu` run for byte-exact CPU fixtures.
For timings including startup, image errors and commands, see
[CPU and WebGPU on the same films](../bench/results/webgpu/README.md).
The [OpenGL benchmark](../bench/results/gpu-preview/README.md)
covers the earlier raster path.
