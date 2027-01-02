# Build a set of game assets

Run the [sample manifest](../game-assets.json) twice. The first run builds
an animated domino set with a cost report and four-frame sprite sheet,
plus a model and thumbnail of Orbit. The second checks the files and
skips both assets. Outputs are under `build/game/`.

```sh
./goose-shot assets game-assets.json
./goose-shot assets game-assets.json
./goose-shot assets game-assets.json --clean
```

Python 3.9+ on Linux coordinates the build. Each film still uses
`scripts/build`, goose-to-wasm and wtime. All posing, texture work,
budget checks and non-image exports run inside the compiled Goose film.
Stills and atlases try [GPU rendering](gpu_preview.md) first, with CPU
fallback. Use `--cpu` to skip hardware or `--gpu` to require it for every
image. Custom readers and multilayer EXR files need the CPU. A strict GPU
build reports those outputs as failures and preserves their previous files.

## Plan and select assets

```sh
./goose-shot assets game-assets.json --plan
./goose-shot assets game-assets.json --only ring --plan
./goose-shot assets game-assets.json --only ring
```

`--plan` (also `--dry-run`) prints JSON without launching a compiler,
reader or exporter and without creating directories, receipts or output
claims. It works before setup. Use `--only ID [ID ...]` to select jobs
and their transitive prerequisites. Repeated selections combine.
`--clean` applies to the selected set.

Each plan also reports `manifest_sha256`. Pass this value as
`--expect-manifest HASH` to a subsequent build or package command
to require the same manifest bytes. The builder checks the hash
before acting on the file. Source, data and toolchain changes are
still handled by the normal dependency checks.

Add `--no-overwrite` to a build or package command to reuse cache
hits while protecting existing output files. This is the default for
[MCP packaging](mcp.md). If a rebuilt asset would replace an existing
file, including a sidecar, publication of that asset fails. Inspect the
plan before allowing a rebuild. Without this option the CLI can replace
intermediate outputs. The package destination must always be new.

Each entry in `plan` gives the asset `id`, `film`, known compiler
`sources`, runtime `inputs`, `outputs`, `depends_on`, `generated_inputs`,
an `action`, a machine-readable `reason` and a related `path` when
available. All paths are relative to the manifest directory. The lists
include dependencies from the last successful discovery. A cold plan
only knows the film, declared paths and external glTF references.
A cache hit also lists pose-dependent Godot files.

| Action | Meaning |
| --- | --- |
| `build` | Compilation or export is needed. Look for reasons such as `film_not_cached`, `toolchain_unavailable`, `source_changed`, `settings_changed`, `input_changed`, `reader_input_changed` or `output_missing`. |
| `skip` | Compiler inputs, declared settings, input files and output hashes match. |
| `check` | A prerequisite is pending. Recreating a damaged GLB may reproduce the exact bytes that the icon already uses. The real build checks its hash. |
| `failed` or `blocked` | Check `errors` and `blocked` for problems already visible before compilation. |

### Use a generated model

Save the following as `props.json` in the repository root. Run
`./goose-shot assets props.json --only icon`. Even with the icon
listed first, the builder exports the model before reading it.

```json
{
  "version": 1,
  "assets": [
    {
      "id": "icon",
      "depends_on": ["prop"],
      "film": "examples/orbit.goose",
      "input": "build/props/prop.glb",
      "outputs": [
        {"kind": "still", "path": "build/props/icon.png", "options": {"size": "96x96", "fit": true}}
      ]
    },
    {
      "id": "prop",
      "film": "examples/orbit.goose",
      "outputs": [{"kind": "model", "path": "build/props/prop.glb"}]
    }
  ]
}
```

Declare the producer's ID directly in `depends_on` and reference its
declared file as a runtime input, for example in `input`, `maps` or
`inputs`. The ID controls order. The file's contents control cache
invalidation. Compiler imports, embedded files, implicit custom reader
dependencies and pose-dependent shader filenames stay protected.
Declare other runtime reads explicitly in `inputs` so they are protected
even on a cold subset build. The builder checks declared paths and
known dependencies of omitted jobs without running those films.

A cycle or unknown ID fails the whole manifest. An individual failure
blocks its dependents even if a previous good file still exists. Those
IDs appear in `failed` and `blocked` maps each to the direct prerequisites
that failed. Independent jobs continue. For output errors,
`diagnostics` includes the asset, zero-based output index, path,
arguments and message.

### Share output directories

Manifests in the same directory coordinate through the project lock and
`build/.shot-assets/owners.json`. A regular build registers every declared
destination, including reports, implicit sidecars and shader namespaces,
even for a subset build. Conflicts identify the path and both owners.
Planning checks existing claims without updating them. `--clean` respects
ownership.

When upgrading, run each existing manifest once, starting with the
intended owner of any shared path. Give variants separate destinations.
To transfer a path, remove the old declaration and run its manifest
again before building the new owner. Removing a retired manifest also
releases its claims on the next build. Neither action removes old output
files. Separate project directories and checkouts have independent
registries. Deleting the project cache forgets local claims.

## Manifest version 1

An asset ID groups outputs that must succeed together. This minimal
manifest fits beside a project's films and art directory.

```json
{
  "version": 1,
  "assets": [
    {
      "id": "red-door",
      "film": "props/door.goose",
      "input": "art/door.gltf",
      "maps": {"0": "art/red paint.png"},
      "inputs": ["art/handle.csv"],
      "params": {"open": 0.3},
      "options": {"at": "f0"},
      "outputs": [
        {"kind": "model", "path": "game/door.glb"},
        {"kind": "still", "path": "game/icon.png", "options": {"size": "128x128", "fit": true}}
      ]
    }
  ]
}
```

* Give each asset a unique, stable `id` and an explicit `film` path
  ending in `.goose`. Films in different directories may have the same
  filename. The manifest directory is the working directory. Film source
  can live outside it. Use project-relative paths for runtime files.
* `input`, `maps` and `environment` correspond to the [film
  options](films.md) of the same names. A map key is a material index,
  optionally followed by a slot like `0.normal`. The loader tracks local
  buffer and image URIs in GLB and glTF, including percent-encoded paths.
  Inline data travels with its container. Use the optional `inputs` list
  for other files read by your own drawing code.
* `params` maps adjustable film parameters to numbers. `options` uses
  film flag names without the leading dashes, with boolean values for
  switches. An output can override common options by name. Use `"range":
  "0:12"` for a frame range or `"at": "f4"` for one pose. Keep separate
  ranges on individual outputs when a film produces both a pose and a
  sequence.
* Each output declares a `kind` and `path`. Use `model` for GLB, embedded
  glTF or OBJ, `animation` for GLB or embedded glTF, `still` for PNG, PPM,
  EXR or PFM, and `atlas` for a [sprite PNG](sprites.md) and its implicit
  same-stem JSON. For `godot`, `decals` and `vat`, see [effects
  bundles](#effects-bundles). Use unique paths for every output, including sidecars
  and reports. The builder checks declared paths before compilation.
  The builder compiles selected films or reads their cached dependency lists.
  It checks compiler inputs such as images loaded with `embed_file` and
  extra inputs reported by [custom readers](readers.md) against the full
  set of destinations. For example, an atlas cannot replace a PNG
  embedded in a later film, even on a cache hit. A conflict stops the
  manifest before any asset is published. If compilation fails, the
  builder protects paths from the last successful receipts and any new
  dependency report. Other assets can still build. A syntax error can
  prevent the compiler from reporting a new input. Declare that path
  in `inputs` to protect it before the first successful build.
* A `model` or `animation` GLB or glTF output can name a JSON `report` and an optional `level`
  label. To enforce [asset budgets](budgets.md), define a named entry
  under the top-level `targets` object with `budgets` (file), `profile`
  and `strict` (default true). Reference it as `target` on the asset and
  provide a report path for each model and animation. The [example
  profiles](../examples/budgets.json) put Cascade exactly at the desktop
  triangle limit.

## Effects bundles

The [effects manifest](../game-effects.json) builds four assets. Run it
twice. The second run should report all four IDs under `skipped`.

```sh
./goose-shot assets game-effects.json
./goose-shot assets game-effects.json
```

| Asset | Output kind | Files in `build/game/` |
| --- | --- | --- |
| guard | `godot` | [Aegis](shader_godot.md) GLB, bindings JSON, two spatial shaders and their shared PNG |
| crest | `decals`, `still` | [Northbound](decal_delivery.md) GLB with editable decals JSON and a preview PNG |
| bonbon | `vat`, `still` | [Vertex animation](vat.md) in one `.gsvat` file and a [multilayer EXR](layers.md) with depth and object mattes |
| signal | `animation` | GLB with an orthographic camera, animated emission and base color |

Use a lowercase `.glb` path for `godot` or `decals`. The builder reserves
the corresponding `.shaders.json` or `.decals.json` path automatically.
For a Godot bundle named `guard.glb`, reserve the sibling names
`guard.node-N.gdshader` and `guard.tex-N.png` for the exporter, where N
is a nonnegative index. The selected pose determines which files it
generates. The build hashes and publishes the files referenced by the
bindings, including shared textures. Files left over from older poses
are left on disk. [Package the current files](#package-and-verify-a-handoff)
or follow the current JSON when copying them into a game.
Budget reports apply to plain models and animations. The builder rejects
budget profiles on shader and decal bundles. Limit VAT size separately
with `vat-mib` and `vat-limit`.

Use an output's `options` for `layers`, `matte-pairs`, `filter-gloss`,
`variant` or the [camera and light settings](cutscene.md). A material
animation accepts `"animate-material": ["0.emission", "0.base-color"]`.
Use `"animation-substeps": 4` on an `animation` output to
[sample between keys](interchange.md#export-a-transform-animation).
The film validates these settings using the same rules as its CLI.

To test recovery, remove `build/game/guard.tex-0.png` and run the effects
build again. Only `guard` should rebuild. Lowering Bonbon's `vat-mib` to
1 causes an intentional failure. The previous animation **and** EXR
remain available. Restore the original limit to reuse those good files.
Run `python3 tests/asset_bundles.py` to check these cases in a temporary
project.

## Package and verify a handoff

The following example delivers just the shield and its runtime files.
Use a fresh destination. Move the entire directory to the receiving
project before checking it.

```sh
./goose-shot assets game-effects.json --only guard --package build/shield-kit
mv build/shield-kit build/received-shield
./goose-shot assets --verify build/received-shield
./goose-shot assets --verify build/received-shield --godot
```

`--package DIR` uses the manifest's working directory. It runs the
incremental build, includes prerequisites and publishes the directory
only when all selected jobs succeed. The builder checks copied files
against the current receipts under the project lock. An obsolete shader
from a previous pose stays in the work area. A failed build never
packages previous good files as a new release. Choose a destination
outside the output files and cache. Existing destinations are refused.

The result includes `bundle.manifest` and a file count. Inside the
directory, `bundle.json` uses format `goose-shot.bundle`, version 1.

* `build` records the CPU setting, debug mode and both compiler hashes.
* `assets` lists IDs in dependency order, film names, common arguments,
  budget settings and each output's kind, relative path, arguments,
  optional report and required Godot adapters. A film outside the project
  is identified by its filename. These settings describe the build.
  Rebuilding still requires the source project and its inputs.
* `files` gives the relative path, role, byte count and SHA-256 of every
  delivered file except the index. Asset files under `files/` retain
  their project paths, keeping bindings and textures beside their GLB.
  Shared scripts, runtime shaders and their license use `godot/`.

For the example above, the receiving project can use
`preload("res://godot/goose_shader.gd")` and
`load_bundle("res://files/build/game/guard")` after copying both
subdirectories into its project root. See the [shader guide](shader_godot.md)
for runtime access and Godot export settings.

### What the checks prove

`--verify DIR` reads a directory relative to the **current** working
directory. It requires Python and this launcher. It never consults a
film, compiler or build cache. It checks sizes and hashes, derives the
required files from output kinds and actual bindings, and rejects
missing files, unlisted files, path aliases and symbolic links. A file
can match its hash and still refer to the wrong mesh. Keep a trusted
copy of the index if you need to detect deliberate replacement.

Use `--godot` with trusted bundles and Godot 4.7.2 on PATH, or set
`GODOT` to its absolute path. The checker copies the verified files into
a temporary project and compares runtime adapter code to the installed
checkout before loading it. Use the matching Goose Shot version. No
examples are regenerated. The package stays unchanged.

| Output | Headless check |
| --- | --- |
| GLB or embedded glTF | Instantiate the scene. When present, load live bodies and switch a material variant. |
| Animation | Seek the imported clip at the start, midpoint and end. Apply animated color tracks when present. |
| Godot shaders or decals | Match material overrides to the actual mesh nodes. Advance the live shader clock. |
| VAT | Load vertex textures, seek to the middle and sample a vertex. |
| Sprite atlas or PNG | Construct sprite frames with timing and pivot data, or decode a still. |

`verified.godot.checked` lists the exercised outputs and measurements.
OBJ, EXR, PFM and PPM receive file checks and appear under
`verified.godot.file_only`. Requesting Godot for a bundle with no
supported outputs fails. Headless checks do not compare rendered
pixels or establish artistic quality. For graphical comparisons see
[engine checks](engine_checks.md). Failures exit 2 with JSON errors.

Run `python3 tests/asset_handoff.py --godot` for the relocation test.
It removes the source project, disables the compilers, checks every
output kind and rehashes a deliberately incorrect material binding to
confirm the receiving engine detects the mismatch.

## Incremental builds and recovery

The builder stores local receipts and compiled films under
`build/.shot-assets/`. Keep this directory between builds on the same
machine. The compiler key includes the source path, files observed by
`goosew --wasm-deps`, package directory listings, compiler and wtime binary
hashes, build script, CPU/debug settings and the resulting Wasm and native
binary hashes. The output key includes the program, options, parameters,
paths, target settings, builder, contents of file inputs and, for image
assets, the render policy (`auto`, `--cpu` or `--gpu`) and GPU
host/shader hashes. Switching render policy or editing GPU shaders
invalidates only affected image assets without probing GPU drivers
during `--plan`. Reordering JSON object keys does not invalidate an
asset. Every published file must
still match its recorded hash. Edits with unchanged timestamps, deleted
sidecars and damaged models therefore trigger a rebuild. If an editor
saves a source after the compiler has read it but before the builder
records the result, the builder rejects the stale result. Rerun the
command to compile the updated file.

For [custom readers](readers.md#track-related-files), the builder also
compares each reported buffer with its file, checks that the same file
has consistent contents across outputs and checks it again at publication.
If another editor saves the palette during a model or thumbnail export,
a mismatch rejects the group and keeps the previous receipt. Rerun after
the save finishes. Use `--clean` once if an older builder may have
published a mixed set.

List custom runtime reads in `inputs`. When changing module search paths
or build plugins outside the recorded compiler dependencies, use
`--clean`. This ignores the receipts and regenerates the outputs. The
normal compiler can still reuse a byte-identical Wasm input to wtime.
Removing a manifest entry leaves its previous files in place.

Each job stages its complete set of files beside the destinations. A
failed compile, export or strict check leaves the previous group in
place. The publisher keeps hard links to the old files during replacement
to undo a filesystem error. Publication is atomic per file. A concurrent
reader requiring the whole set should wait for the command to finish.
A process kill or power loss during replacement can interrupt a group.
Rerunning compares each member with the receipt. Concurrent builders in
the same project serialize using a file lock.

Stdout contains one JSON result suitable for CI. A failing input or film
does not prevent independent jobs from completing. Fix the problem and
rerun the same command. Successful assets stay cached. The exit code is
2 for any build or manifest error. Manifest errors have the key
`manifest` in the error map. Advisory budget warnings go to stderr.

```json
{"version":1,"built":["ring"],"skipped":[],"failed":["dominoes"],"errors":{"dominoes":"goose-shot: asset budget exceeded"}}
```
