# Package a release

`scripts/release.py` builds every download from one commit. It works from
a clean export of that commit, so local edits never reach a release.

```sh
python3 scripts/release.py build/release
python3 scripts/release.py build/release --verify
```

The directory contains the Linux authoring kit with both pinned
compilers, the precompiled films, the playable Godot projects,
Wayfinder's GLB and `SHA256SUMS`. Choose another commit with `--ref`.
Films compile with `SHOT_CPU=generic` from the unpacked kit.
The precompiled collection includes the same [GPU renderer](gpu_preview.md).
Run `engine/webgpu/setup` in the collection to install its optional bindings
or use `./run orbit --cpu` without any GPU dependencies.

`--verify` checks each hash and unpacks the archives in a temporary
directory. There it probes the kit, compiles a new film, reviews its
motion and lints the first frame of every precompiled film. It runs without
network access when the host allows `unshare -rn`.

Before publishing:

1. Set `VERSION` and run `./goose-shot test --full`.
2. Run the [engine checks](engine_checks.md). They cover the Godot
   projects before and after import.
3. Build and verify the downloads from the pushed commit.
4. Tag that commit, attach the files and download them again. Run
   `--verify` on the downloaded copies.
5. Publish the [project site](site/README.md) and open its pages.
