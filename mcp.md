# Use Goose Shot from an MCP client

Run a local stdio server from a trusted project. It calls the same
Goose-to-Wasm and wtime builds as the launcher. Python 3.9+ is sufficient
for the server. No network listener, daemon setup or MCP package is required.

```sh
./goose-shot probe --json
./goose-shot mcp --project /absolute/path/to/project
```

An MCP host normally launches this process itself. For clients that use
the `mcpServers` format, replace both absolute paths in this example.
Use an existing project directory with write access to `build/`.

```json
{
  "mcpServers": {
    "goose-shot": {
      "command": "/absolute/path/to/goose-shot/goose-shot",
      "args": ["mcp", "--project", "/absolute/path/to/project"]
    }
  }
}
```

Film sources are programs. Use only a trusted checkout, project,
manifests, client and toolchain. The server checks its file arguments,
rejects symlinks and runs without a shell command interface. The other
tools do not sandbox the compiler, film imports, asset readers or applications
launched by the project. Compilers may read imports outside the project,
including the Shot packages that a new film imports from the checkout.
Keep client approval enabled for operations that write files or run code.

Use `shot_sandbox` for any other source. It compiles the submitted text and
runs the film as WebAssembly in an [isolated empty directory](sandbox.md).
It is always listed and does not need `--allow-source-edits`.

| Mode | Arguments |
| --- | --- |
| Draft image | `{"source":"import shot from \"../src\"; ...","frame":12,"output":"untrusted/a"}` |
| GLB pose | `{"film":"films/download.goose","mode":"model","output":"untrusted/b"}` |
| Animated GLB | `{"film":"films/download.goose","mode":"animation","end":48,"output":"untrusted/c"}` |
| Pose checks | `{"film":"films/download.goose","mode":"lint","output":"untrusted/d"}` |

## Make and verify a prop

Request `tools/list` to see the JSON Schema for each tool. The following
table gives tool names and example `arguments` objects for a single
session. Start in a project without the output files shown.

| Tool | Arguments |
| --- | --- |
| `shot_probe` | `{}` |
| `shot_examples` | `{"query":"wayfinder"}` |
| `shot_catalog` | `{"query":"name_material"}` |
| `shot_new` | `{"path":"props/shield.goose","example":"game/wayfinder"}` |
| `shot_describe` | `{"film":"props/shield.goose"}` |
| `shot_lint` | `{"film":"props/shield.goose","frames":[0,12,24]}` |
| `shot_inspect` | `{"film":"props/shield.goose","frame":0,"subject":"Enamel","pixel":[216,216]}` |
| `shot_qa` | `{"film":"props/shield.goose","frames":[0,12],"subject":"/Wayfinder/Enamel"}` |
| `shot_preview` | `{"film":"props/shield.goose","settings":{"glow":1},"output":"review/lit.png"}` |
| `shot_visibility` | `{"film":"props/shield.goose","frames":[0],"object":"Enamel","min_visible":0.9,"output":"review/mattes"}` |
| `shot_export` | `{"film":"props/shield.goose","settings":{"glow":0},"output":"out/shield.glb"}` |
| `shot_motion` | `{"clip":"out/walk.glb","planted":["FootL:0-12"],"loop":true}` |
| `shot_carve` | `{"prompt":"a red fox"}` |
| `shot_carve` | `{"drawings":["fox.png"],"height":0.5,"output":"out/fox.glb","proof":"review/fox.png"}` |
| `shot_footage` | `{"source":"dog.mp4","from":2.1,"to":2.62,"facing":"left","name":"Trot","output":"review/dog"}` |
| `shot_beside` | `{"clip":"out/fox-walk.glb","animation":"Walk","reference":"review/dog","output":"review/beside.png"}` |
| `shot_bind` | `{"model":"out/fox.glb","like":"dog","output":"out/fox-walk.glb","proof":"review/steps.png"}` |

`shot_new` copies declared runtime inputs with the template. The project
directory is the base for all paths. Output destinations must be new.
`shot_preview` saves a draft PNG and returns the same image to the client.
The response includes the actual `backend` and any fallback `reason`.
For `shot_preview`, `shot_plan` and `shot_package`, set `"renderer":"gpu"`
to require hardware for images or `"renderer":"cpu"` to skip it.
The default `"auto"` tries hardware first. Use the same setting when
planning and packaging. See [GPU rendering](gpu_preview.md).
Use `frame` and `end` for an inclusive transform animation in `shot_export`.
An export reports path, byte count and SHA-256. A successful export alone
does not establish that the consumer supports every extension.

- Search `shot_library` for procedural assets and `shot_recipes` for task
  instructions when those commands are present in the checkout.
- Pass `settings` to try changes without editing source. Invalid controls
  return diagnostics in `details` when the film supplies them. Try
  `{"glow":5}` on Wayfinder and recover using the reported range of 0 to 2.
- Use `shot_carve` to [turn drawings of every side into a model](carve.md).
  Ask for a prompt first, get the sheet from an image maker, then carve it.
- Use `shot_bind` to [give that model a skeleton and a walk](bind.md).
  `shelf` sets how many metres a cat leaps up. Review
  each clip with `shot_motion` and its number in `animation`.
- Use `shot_footage` to [copy the steps of a filmed animal](footage.md). Look
  at the frames it saves, then call it again with `folder` and the joints
  you see as `poses`. Pass its `stride.json` to `shot_bind` as `stride`.
  `shot_beside` tells how far each leg bone is from that film.
- Use `shot_motion` to [review an animation](motion.md) in a film or an
  exported GLB. It finds jumps, sliding feet, impossible
  bends in animal legs and loop seams. With a film
  it can also save a sheet of the key poses.
- Inspect `shot_contacts` for [world-space contact windows](qa.md#check-a-planted-pose-in-world-space).
  `shot_compare`, `shot_direction` and `shot_match` check two images, measure
  composition and try a bounded parameter grid against a reference. Supply
  PNG or P6 PPM files inside the project. `shot_match` uses draft rendering.
- Use `shot_plan` to inspect an [asset manifest](assets.md) without a build.
  `shot_package` builds the selected assets and collects their required
  files. `shot_verify` can also test the relocated bundle in headless Godot.

## Deliver live shaders from the client

A standard GLB cannot carry a live Shot shader on its own. Start with
Aegis in a fresh project. Each row is a call with a JSON arguments object.
These operations are available with source editing disabled.

Use `kind: "godot"` for [supported shader graphs](shader_godot.md).
Wayfinder's preview glow uses features outside that subset. For
Wayfinder export a `model` with `"settings":{"glow":0}` and apply its
[Godot overlay](wayfinder.md) separately.

| Tool | Arguments |
| --- | --- |
| `shot_new` | `{"path":"props/guard.goose","example":"game/aegis"}` |
| `shot_manifest` | `{"manifest":"delivery.json","assets":[{"id":"guard","film":"props/guard.goose","kind":"godot","frame":12,"output":"out/guard.glb"}]}` |
| `shot_plan` | `{"manifest":"delivery.json","only":["guard"]}` |
| `shot_package` | `{"manifest":"delivery.json","only":["guard"],"output":"kit"}` |
| `shot_verify` | `{"bundle":"kit"}` |
| `shot_verify` | `{"bundle":"kit","godot":true}` |

The default check verifies inventory and file hashes. Use `godot: true`
only with a trusted package and a working Godot installation. Inspect
`verified.godot.checked` for engine evidence and `verified.godot.file_only` for files
verified without loading them in the engine. Copy the entire kit to
the consumer and repeat the last check there using the new bundle path.
With Godot 4.7.2 the Aegis check should report two materials on
`files/out/guard.glb`. This checks the bindings and advances the shader
clock. Review the appearance in the target application too.

`shot_manifest` creates a new file from one or more assets. Supply a
project `.goose` path, a unique `id`, a `kind` and an `output` for each.
For a `model`, `godot`, `decals` or `still` use `frame` (default 0).
For `animation` supply both `frame` and a later `end` (inclusive), or omit
both for the whole film. Optional `settings`, `variant` and `inputs` set numeric
controls, select a material variant and declare other runtime files.
Keep paths beneath the manifest directory. All tool arguments are
relative to the project root even for nested manifests. The stored JSON
and the paths in `shot_plan` use the manifest directory as their base.
For example, with `nested/game.json` pass `nested/guard.goose` for the
film and `nested/out/guard.glb` for the asset. The plan lists
`out/guard.glb`. For package output `nested/kit`, the result's
`bundle.manifest` is `nested/kit/bundle.json`. Use `nested/kit` for
`shot_verify`. Keep runtime inputs in the working directory expected
by the film. Use a project-root manifest for templates with runtime
paths copied by `shot_new`.

For an existing manifest, skip creation. Use `only` to select jobs
and their prerequisites. Pass `manifest_sha256` from `shot_plan` to
`shot_package` to reject stale plans if the manifest bytes change. On
a mismatch, read a fresh plan, check the selected IDs and pass its hash.
The hash covers the manifest itself. Source and data files are read by
the builder at build time.

By default the package tool reuses cache hits and protects existing
intermediate outputs. If the plan calls for a rebuild, inspect the
paths and reasons first. Set `update: true` only when those files,
including sidecars, may be replaced. The package directory must always
be new. A failed build may leave older outputs or successful independent
jobs in the work area. Only hand off a successfully verified package.

## Revise source deliberately

`shot_source` reads a project `.goose` file. Use `first` and `count` to
page through it. The SHA-256 always covers the complete file. To allow
the client to submit executable Goose code, append `--allow-source-edits`
to the server arguments and restart the session. This enables `shot_edit`.

1. Call `shot_source` with `{"path":"props/shield.goose"}`.
2. Submit the same `path` and current `sha256` with `before` set to the
   unique text `"glow",0,0,2` and `after` set to `"glow",1,0,2`. Include
   the literal quotes around `glow` in each string.
3. Read the new hash and lint report. The server compiles a sibling
   temporary source and checks all frames before replacing the film.
   A stale hash, ambiguous match, failed compile or failed lint leaves
   the original film intact. Re-read before revising a stale edit.
4. Call `shot_describe` again to confirm the new default. Review a new
   preview. To export a standard GLB, disable the live rim shader with
   `"settings":{"glow":0}`. Use the same `settings` in the `shot_manifest`
   asset. The stored JSON calls this field `params`. Check the exported result
   in its target engine.

## Protocol and limits

The transport accepts one UTF-8 JSON-RPC 2.0 message per line. Initialize,
send `notifications/initialized`, then use `tools/list` and `tools/call`.
MCP versions 2024-11-05, 2025-03-26, 2025-06-18 and 2025-11-25 are
supported. Results include JSON text and, with the two newest versions,
`structuredContent`. Input and execution errors set `isError`. Completed
checks can have `status: "fail"` with findings even when `isError` is false.

Sessions process requests serially and use separate [film build directories](films.md#isolate-concurrent-builds).
Manifest builds share the [asset cache and project lock](assets.md).
Close stdin to end a session. The default timeout is 120 seconds per
child process. Increase `--timeout` to at most 1800 seconds for longer
films. Each request is limited to 256 KiB and result JSON to 128 KiB.
The child output read limit is 8 MiB. Draft previews are limited to
5 MiB. Narrow queries or select fewer frames when a limit is reached.

```sh
python3 tests/mcp_session.py
# Optional interoperability check in a Python environment with the official mcp client installed
python3 tests/mcp_sdk.py
python3 tests/mcp_sdk.py --godot
```
