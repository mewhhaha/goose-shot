# Check a machine before building

Run these commands from the project directory. The launcher can live in another checkout. The probe and JSON listing use Python 3.9+ and the standard library. They do not download tools, install packages or compile films.

```sh
./goose-shot --version
./goose-shot probe --json
./goose-shot probe --strict --json
./goose-shot probe --devices --json
./goose-shot list --json
```

The version identifies the source series. A `-dev` suffix means a development checkout. Record `git rev-parse HEAD` alongside it when working with Git.

The probe emits a single object with schema `version` 1. Read `ready` and `problems` first. By default an incomplete installation still exits 0 so callers can inspect it. With `--strict` an incomplete host or missing compiler returns 2 **after** the report. An optional tool or missing example input does not prevent other films from building.

- `host` reports Linux architecture, the baseline instruction flags, libc and Python. A null flag list means the baseline could not be checked. The baseline applies to the compiler pair pinned in [setup](../scripts/setup). The selected target can intentionally be newer than the build host.
- `build.compilers` includes the resolved path, expected pin, reported version and source of that version. A tool selected by `GOOSEW` or `WTIME_AOT_BIN` takes precedence. The pinned wtime compiler prints usage on a version query, so the version of that installation is inferred from its directory. A custom build can have a null version. Readiness checks presence and startup. To verify actual compilation, build Orbit and inspect the resulting frame.
- `capabilities.sandbox` reports whether this host can [run untrusted films](sandbox.md) and what is missing.
- `optional` probes FFmpeg, ffprobe, Godot and Blender. `preview.wgpu` and `preview.moderngl` report which modules the launcher can find. `preview.hardware` stays null until `--devices` queries WebGPU and OpenGL. Check the [actual renderer](gpu_preview.md) on the output frame. A software adapter runs on the CPU.
- `capabilities` lists output formats, structured reports, targets and selected limits. Use `./goose-shot orbit --help` for option syntax.
- `missing_example_inputs` lists data dependencies absent **from the current working directory**. The JSON listing wraps `examples` in a versioned object. Each entry has a name, checkout-relative source, required runtime inputs and missing inputs. Use the same plain name as in `./goose-shot list`. Maintain [runtime.json](../examples/runtime.json) when adding an example with file reads.

On a clean checkout, run `./goose-shot setup` to install the pinned toolchain. If the probe reports an override, fix the path or unset the named variable first. For an example that reads a camera, cue sheet or motion file, run from the checkout root or copy the named files to matching paths in your project.
