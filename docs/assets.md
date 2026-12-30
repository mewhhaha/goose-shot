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
`scripts/build`, goose-to-wasm and wtime. All drawing, posing, texture
work, budget checks and exports run inside the compiled Goose film.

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
  The builder then compiles each film or reads its cached dependency list.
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
are left on disk. Follow the current JSON when packaging the game.
Budget reports apply to plain models and animations. The builder rejects
budget profiles on shader and decal bundles. Limit VAT size separately
with `vat-mib` and `vat-limit`.

Use an output's `options` for `layers`, `matte-pairs`, `filter-gloss`,
`variant` or the [camera and light settings](cutscene.md). A material
animation accepts `"animate-material": ["0.emission", "0.base-color"]`.
The film validates these settings using the same rules as its CLI.

To test recovery, remove `build/game/guard.tex-0.png` and run the effects
build again. Only `guard` should rebuild. Lowering Bonbon's `vat-mib` to
1 causes an intentional failure. The previous animation **and** EXR
remain available. Restore the original limit to reuse those good files.
Run `python3 tests/asset_bundles.py` to check these cases in a temporary
project.

## Incremental builds and recovery

The builder stores local receipts and compiled films under
`build/.shot-assets/`. Keep this directory between builds on the same
machine. The compiler key includes the source path, files observed by
`goosew --wasm-deps`, package directory listings, compiler and wtime binary
hashes, build script, CPU/debug settings and the resulting Wasm and native
binary hashes. The output key includes the program, options, parameters,
paths, target settings, builder and contents of file inputs. Reordering
JSON object keys does not invalidate an asset. Every published file must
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
