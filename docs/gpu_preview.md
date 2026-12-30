# Optional OpenGL preview

Use the same compiled Goose film to check a textured model, camera move or surface edit in a headless OpenGL renderer. Every frame reports `opengl-hardware`, `opengl-software` or `cpu`. The usual `./goose-shot orbit` command and [CPU benchmarks](../bench/README.md) run independently of this prototype.

## Try it on Linux

The launcher uses Python 3.9 or later. OpenGL rendering also needs an EGL driver with OpenGL 4.3 core and the two optional modules below. Install these into a local environment after running `./goose-shot setup`.

```sh
python3 -m venv build/preview-env
source build/preview-env/bin/activate
python3 -m pip install -r engine/opengl/requirements.txt
./goose-shot gpu --devices
./goose-shot gpu orbit --size 960x540 --at f4 --still build/orbit.png
./goose-shot gpu orbit --size 960x540 --at f4 --pass depth --still build/orbit-z.pfm
./goose-shot gpu tests/gpu_preview.goose --range 0:5 --stills build/tile --preview-json
```

With the default `--device auto`, the host tries hardware EGL devices in index order. It skips recognized software rasterizers. Use `--device 0` for a specific EGL index, `--device software` to request a software context such as Mesa llvmpipe, or `--device cpu` to bypass OpenGL completely. The device report includes the renderer string and driver version. A software context runs on the CPU.

Missing optional modules, a missing device or a failed shader compilation select the regular CPU renderer for the session. Unsupported scene features select CPU for just that pose. A failed OpenGL draw disables the context for the rest of the session. Each fallback includes a reason. Run `./goose-shot orbit --help` for film controls. The launcher reserves standard input and output for frame transport, so use standard error for custom film diagnostics.

## What the preview renders

The launcher defaults to `--spp 1 --bounces 1 --exact`. It accepts `--still` and `--stills` with the usual film time selectors, material overrides and image formats. Use `--preview-json` for a setup record followed by one JSON record per published frame. The existing [CPU lighting review preset](films.md#preview-indirect-lighting) remains available as `./goose-shot orbit --preview`.

| Feature | OpenGL support |
| --- | --- |
| Visibility | Indexed triangles, perspective or orthographic camera, near and optional far clipping, hardware depth attachment |
| Output | Linear RGB beauty or positive axial depth, zero depth on a miss, flat environment background |
| Lighting | One point light with no range limit, inverse-square attenuation and triangle shadow intersections |
| Surface | Isotropic GGX, roughness, metallic, dielectric IOR, clearcoat, emission and linear vertex color |
| Mapping | Base color, emission and metallic-roughness images on UV0 or UV1, repeated bilinear filtering, offset, scale and rotation |

Masks, hidden surfaces, transparency, transmission, normal and layer maps, filtered gloss, triplanar textures, shader graphs, screen passes, subsurface scattering, anisotropy and sheen use the CPU. So do spotlights, range-limited lights, additional lights, textured skies, extra samples, indirect bounces, shutter sampling, cropped raster windows and other diagnostic passes. Use the ordinary film command for movie pipes, multilayer EXR, atlases, resume, inspection and model exports.

The prototype limits a single frame to 8,388,608 pixels and 8,192 per axis, two million transformed vertices and two million triangles, 65,536 materials and 8,388,608 texels. Each upload buffer can hold 128 MiB at most and the whole request can hold 384 MiB. Lower device limits also trigger CPU fallback. To inspect a validated scene before requesting a frame, call `gpu_preview::compatible(scene, settings)`. An empty result means the declared features fit. The shadow index and device resources are checked during rendering.

## Film and host boundary

The normal [build script](../scripts/build) compiles Goose to Wasm64 and wtime to a standalone native executable. The [Python host](../engine/opengl/host.py) starts that executable once. The film evaluates poses, validates assets, applies transforms and builds conservative angular shadow bins around the lamp. The [vertex](../engine/opengl/preview.vert) and [fragment](../engine/opengl/preview.frag) shaders rasterize, depth-test and shade fragments. The fragment program samples the film's 28×28 directional-albedo table and tests the actual light-to-receiver segment against the bin candidates.

The host owns one context, one linked program, a vertex array, nine buffers and one framebuffer with two attachments. It retains buffer capacity between frames, replaces undersized buffers and refreshes all active geometry, texture, material and camera data on every draw. On resize it replaces both targets. Shutdown releases these resources before the EGL context. No addresses, sockets or external scene files are shared. Run trusted films, just as with the regular launcher.

The internal `GSP1` protocol uses little-endian arrays and one outstanding request. Every message from the film starts with four magic bytes, a uint32 kind, a uint64 frame number and a uint64 payload size. A draw request contains camera and light values, grid metadata, nine section lengths and the sections in this order.

1. Transformed positions, normals, two UV sets and vertex colors
2. Triangle vertex indices
3. Per-face fallback normals and material indices
4. Surface factors and texture references
5. Linear RGB texels
6. Shadow bin ranges and conservative distance bounds
7. Candidate and overflow indices
8. Shadow triangle intersection coefficients
9. Directional-albedo knots

A successful reply starts with byte one followed by a top-row-first RGBA32F buffer. The fourth float is linear axial distance. The separate depth attachment resolves visibility. A zero reply tells the film to render the pose on CPU. The film checks samples, applies its existing display transform for PNG and PPM, keeps full precision for PFM and EXR, and writes the result atomically. Two further message kinds signal an unsupported pose or a completed frame with timing data. See [the Goose implementation](../src/gpu_preview.goose) for field layouts.

## Verify the result

```sh
python3 bench/preview.py --device software --quick
python3 bench/preview.py --device software
python3 bench/preview.py --device cpu
```

The two-backend check requires a usable selected device and rejects unexpected fallback. Use `--device auto` or a numeric index to measure installed hardware. CPU-only runs need Python's standard library. The default report directory is `build/preview-results`. The [measurement report and difference images](../bench/results/gpu-preview/README.md) describe the checks, timings, tolerances and limitations of the software device available for this run.
