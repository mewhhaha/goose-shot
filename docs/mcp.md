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
rejects symlinks and runs without a shell command interface. It does
not sandbox the compiler, film imports, asset readers or applications
launched by the project. Compilers may read imports outside the project,
including the Shot packages that a new film imports from the checkout.
Keep client approval enabled for operations that write files or run code.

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

`shot_new` copies declared runtime inputs with the template. The project
directory is the base for all paths. Output destinations must be new.
`shot_preview` saves a draft PNG and returns the same image to the client.
Use `frame` and `end` for an inclusive transform animation in `shot_export`.
An export reports path, byte count and SHA-256. A successful export alone
does not establish that the consumer supports every extension.

- Search `shot_library` for procedural assets and `shot_recipes` for task
  instructions when those commands are present in the checkout.
- Pass `settings` to try changes without editing source. Invalid controls
  return diagnostics in `details` when the film supplies them. Try
  `{"glow":5}` on Wayfinder and recover using the reported range of 0 to 2.
- Inspect `shot_contacts` for [world-space contact windows](qa.md#check-a-planted-pose-in-world-space).
  `shot_compare`, `shot_direction` and `shot_match` check two images, measure
  composition and try a bounded parameter grid against a reference. Supply
  PNG or P6 PPM files inside the project. `shot_match` uses draft rendering.
- Use `shot_plan` to inspect an [asset manifest](assets.md) without a build.
  After packaging with the launcher, run `shot_verify` on the relocated
  directory. This tool verifies inventory and hashes. Engine checks are
  explicit on the CLI with `assets --verify DIR --godot`.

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
   `"settings":{"glow":0}`. When packaging the edited film as a model, use
   `"params":{"glow":0}` in its manifest entry. Check the exported result
   in its target engine.

## Protocol and limits

The transport accepts one UTF-8 JSON-RPC 2.0 message per line. Initialize,
send `notifications/initialized`, then use `tools/list` and `tools/call`.
MCP versions 2024-11-05, 2025-03-26, 2025-06-18 and 2025-11-25 are
supported. Results include JSON text and, with the two newest versions,
`structuredContent`. Input and execution errors set `isError`. Completed
checks can have `status: "fail"` with findings even when `isError` is false.

Sessions process requests serially in separate [build directories](films.md#isolate-concurrent-builds).
Close stdin to end a session. The default timeout is 120 seconds per
child process. Increase `--timeout` to at most 1800 seconds for longer
films. Each request is limited to 256 KiB and result JSON to 128 KiB.
The child output read limit is 8 MiB. Draft previews are limited to
5 MiB. Narrow queries or select fewer frames when a limit is reached.

```sh
python3 tests/mcp_session.py
# Optional interoperability check in a Python environment with the official mcp client installed
python3 tests/mcp_sdk.py
```
