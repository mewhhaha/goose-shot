# Run a film you do not trust

A film is a program. Use `sandbox` for source from a chat, a download or
another agent that nobody has reviewed. It compiles with the same pinned
goosew and wtime tools, then runs the WebAssembly film with a grant for one
empty directory.

```sh
./goose-shot sandbox --check --json
./goose-shot sandbox download.goose --out build/first -- --at f12 --draft --still still.png
./goose-shot sandbox - --out build/model -- --at f0 --export model.glb < download.goose
./goose-shot sandbox film.wasm --out build/again -- --at f12 --still still.png
```

Put film options after `--`. Their output paths are relative to the film's
own directory. When it exits, the files appear under `--out`, which must not
exist beforehand. Add `--json` for a report with the exit code, file list,
captured text and limits.

Install [bubblewrap](https://github.com/containers/bubblewrap) from your
distribution. The command refuses to start without it. There is no
fallback to an ordinary run.

## What the film can reach

| | Ordinary film | Sandboxed film |
| --- | --- | --- |
| Project files | Read and write | None, except paths you pass with `--with` |
| Home directory and the rest of the disk | None | None |
| Files seen by the compiler | Anything you can read | The film, Shot packages, `--with` paths and `/usr` |
| Worker processes | Yes | No |
| Network and environment variables | None | None |
| Time, disk and memory | Unlimited | 120 seconds, 1 GiB and 4 GiB per stage |

The WebAssembly runtime checks memory access and file grants. A separate
bubblewrap namespace for each of goosew, wtime and the film limits the
damage if one of them has a bug. Change the limits with `--time`, `--disk`
and `--memory`. The memory limit needs a systemd user session. When there
is none, `limits.memory_mib` is `null` in the report.

A sandboxed film renders on one core. Prefer `--draft` or a small `--size`
for review.

## Imports and inputs

Source on standard input compiles as `films/film.goose` in a virtual
checkout. Import Shot with `import shot from "../src";`. A film passed by
path keeps its own location, so films made with `goose-shot new` work too.

The compiler and film cannot see neighbouring files. Name each package or
runtime input with a path relative to the current directory.

```sh
./goose-shot sandbox download.goose --with models/cup.glb --out build/cup -- --still cup.png
```

## Use the result

Treat exported files as untrusted data. The sandbox does not check a GLB,
image or shader for the program that opens it. Read the source before you
move it into a trusted project, an [asset manifest](assets.md) or
`goose-shot FILM`.

[MCP clients](mcp.md) have the same isolation in `shot_sandbox`, which is
available without `--allow-source-edits`. Run `python3 tests/sandbox.py`
to test the boundary on your host.
