# Goose Shot

Write a 3D film as a Goose function of time. Build it into one Linux executable, render a still, export a posed mesh or send a frame sequence to FFmpeg.

Goose Shot takes its code-first workflow from [Bloodshot](https://github.com/anomalyco/bloodshot). The scene, modeling tools, CPU renderer, image codecs and film CLI are written in Goose. [goose-to-wasm](https://github.com/mewhhaha/goose-to-wasm) emits Wasm64 and [wtime](https://github.com/mewhhaha/wtime) compiles it ahead of time to x86-64. The resulting film runs without either compiler, a C toolchain or a GPU.

## First frame

On Linux x86-64, run these commands from the repository root. Setup downloads two pinned release archives, verifies SHA-256 checksums and installs them under `.tools/`.

```sh
./goose-shot setup
./goose-shot orbit --at f12 --still build/orbit.png
./goose-shot celadon --at f57 --spp 16 --bounces 3 --denoise 0.9 --still build/cup.png
```

Ask a film for its parameters and adjust them without recompiling. Frames are zero-based. The first 24 frames of Orbit make one second.

```sh
./goose-shot celadon --params
./goose-shot celadon --at f57 --set glaze=0.16 --export build/cup.glb
./goose-shot orbit --range 0:23 --size 640x360 --stills build/frames
./goose-shot movie orbit build/orbit.mp4 --size 640x360 --spp 4
```

Only movie encoding requires FFmpeg. Use `.mp4` for H.264 and `.mov` for ProRes. The launcher grants a film access to the current directory and permission to start rendering workers. Run trusted films from your project directory.

## Write a film

Save this as `examples/pearl.goose`, then run `./goose-shot examples/pearl.goose --at f24 --still build/pearl.png`.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var pearl = Mesh {};
    sphere(pearl, 0.75, 3);
    instance(s, add_mesh(s, pearl), Transform {}, Material {
        albedo: v(0.06, 0.42, 0.57), roughness: 0.24
    });
    let x = -2.0 + 4.0 * progress(f);
    point_light(s, v(x, 2, 3), v(45, 40, 35));
    s.camera = orbit(float3_0, 3.5, 0, 0.3, 35);
}

fn main() {
    film(Film { title: "Pearl", frames: 48, fps: 24 }, draw);
}
```

`./goose-shot build orbit` writes `build/orbit.wasm` and `build/orbit`. To use the executable directly, pass the runtime permissions before the separator and film options after it.

```sh
build/orbit --allow-files . --allow-fork -- --at f12 --size 1920x1080 --still build/orbit.exr
```

## Explore the examples

| Film | Frame | What to look at |
| --- | --- | --- |
| [Orbit](examples/orbit.goose) | 12 | A rotating torus, a sphere and a point light |
| [Celadon](examples/celadon.goose) | 57 | The Bloodshot cup study, a lathed profile, glaze and a moving lens |
| [Kinetic](examples/kinetic.goose) | 27 | Inverse kinematics, a skinned cable and a luminous lens |
| [Silk](examples/silk.goose) | 31 | Cloth draping over a sphere, with a controllable breeze |
| [Estuary](examples/estuary.goose) | 38 | A carved sculpture made with signed distance fields |
| [Endgame](examples/endgame.goose) | 29 | Marble and wood on a chessboard |
| [Tide](examples/tide.goose) | 0 | Paper lanterns reflected in a simulated water surface |

## Guides

- [Film controls, cameras and rendering](docs/films.md)
- [Modeling and sculpting](docs/modeling.md), [rigging](docs/rigging.md), [cloth and particles](docs/simulation.md), [water](docs/water.md)
- [Textures and environments](docs/textures.md), [grading](docs/grade.md), [image formats](docs/images.md)
- [GLB, glTF and OBJ interchange](docs/interchange.md)
- [Reproducing the CPU and build benchmarks](bench/README.md)

## Checking a change

Run `./goose-shot test` with Python 3 installed. The test runner builds and executes the Goose suites under wtime, checks every example and exercises the film CLI. With FFmpeg and ffprobe present it also checks a short video. Run `SHOT_DEBUG=1 ./goose-shot test` to enable Goose's extra runtime checks. The benchmark reference is optional and has [additional build dependencies](bench/bloodshot/README.md).

## Scope

This is a CPU implementation of the 3D film workflow. It supports point and area lights, GGX reflection, clearcoat, ideal refraction, indirect light, motion blur and depth of field. The initial release targets Linux x86-64. Model exchange covers static poses and PNG base color maps. The hardware GPU backends, full OpenPBR material set, animated glTF import, 2D editor and audio tools in Bloodshot are outside this release.

[MIT license](LICENSE) · [Attribution](NOTICE)
