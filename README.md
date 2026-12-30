# Goose Shot downloads

See the [GitHub releases](https://github.com/mewhhaha/goose-shot/releases) for setup instructions, examples and supported platforms. Each directory here holds built files for one release. The [main branch](https://github.com/mewhhaha/goose-shot/tree/main) contains the project source.

## [v0.2.0](https://github.com/mewhhaha/goose-shot/releases/tag/v0.2.0)

Built from [5d8fbcf](https://github.com/mewhhaha/goose-shot/commit/5d8fbcf8382b21bfd99ca2bc68e62aae45c1247b) with [goose-to-wasm v2026.6-35](https://github.com/mewhhaha/goose-to-wasm/releases/tag/v2026.6-35) and [wtime v0.18.59](https://github.com/mewhhaha/wtime/releases/tag/v0.18.59).

| Download | Contents |
| --- | --- |
| [Linux films](v0.2.0/goose-shot-v0.2.0-films-linux-x86_64.tar.xz) | 56 statically linked examples for x86-64-v2 or newer |
| [Linux authoring kit](v0.2.0/goose-shot-v0.2.0-linux-x86_64.tar.xz) | Source, documentation and both compilers for offline use with glibc 2.38+ |
| [Cascade](v0.2.0/cascade-godot.zip) · [Postmark](v0.2.0/postmark-godot.zip) · [Alder Ford](v0.2.0/alder-ford-godot.zip) · [Breakwater](v0.2.0/breakwater-godot.zip) | Four standalone Godot 4.7.2 projects |
| [Wayfinder](v0.2.0/wayfinder.glb) | Shield with two material variants |
| [Pottery](v0.2.0/pottery-5d8fbcf.json) · [Skyline](v0.2.0/skyline-5d8fbcf.json) | Raw benchmark reports with timings and image comparisons |
| [SHA256SUMS](v0.2.0/SHA256SUMS) | SHA-256 digests of all nine files above |

At 1920×1080 on an AMD EPYC 7763, Goose Shot reached the 10× target against Bloodshot in **8/8 warm direct-shading cases**. Median speedups ranged from **10.43× to 18.63×**. Including setup, **7/8 first-frame medians** reached 10×. The minimum was **7.29×** for Skyline with four CPUs and one sample per pixel.

## [v0.1.0](https://github.com/mewhhaha/goose-shot/releases/tag/v0.1.0)

Built from [a62818d](https://github.com/mewhhaha/goose-shot/commit/a62818d1cdb8ced9a751390db07e9573294ea348) with [goose-to-wasm v2026.6-35](https://github.com/mewhhaha/goose-to-wasm/releases/tag/v2026.6-35) and [wtime v0.18.59](https://github.com/mewhhaha/wtime/releases/tag/v0.18.59).

| Download | Contents |
| --- | --- |
| [Linux films](v0.1.0/goose-shot-v0.1.0-films-linux-x86_64.tar.xz) | 52 statically linked examples for x86-64-v2 or newer |
| [Linux authoring kit](v0.1.0/goose-shot-v0.1.0-linux-x86_64.tar.xz) | Source, documentation and both compilers for offline use with glibc 2.38+ |
| [Cascade](v0.1.0/cascade-godot.zip) · [Postmark](v0.1.0/postmark-godot.zip) · [Alder Ford](v0.1.0/alder-ford-godot.zip) · [Breakwater](v0.1.0/breakwater-godot.zip) | Four standalone Godot 4.7.2 projects |
| [Wayfinder](v0.1.0/wayfinder.glb) | Shield with two material variants |
| [SHA256SUMS](v0.1.0/SHA256SUMS) | SHA-256 digests of the seven files above |

Download the checksum file to the same folder as your selected files and run `sha256sum --check --ignore-missing SHA256SUMS`. See the [Goose Shot license](LICENSE) and [notices](NOTICE). Both Linux archives include their applicable third-party licenses.
