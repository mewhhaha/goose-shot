# Program a full-screen effect

[Fuse](../examples/game/fuse.goose) is a repair drone with a depth
outline and a timed flash. The flash uses the surface normal, the
distance from screen center and the shutter sample time.

| Ink only | Ink then flash | Flash then ink |
| --- | --- | --- |
| ![Blue repair drone](fuse-outline.png) | ![Warm flash also lights the ink](fuse-flash.png) | ![A dark outline around the flash](fuse-reverse.png) |

```sh
./goose-shot examples/game/fuse.goose --at f12 --still build/fuse.png
./goose-shot examples/game/fuse.goose --at f12 --set reverse=1 --still build/ink.png
./goose-shot examples/game/fuse.goose --at f12 --set flash=0 --still build/outline.png
```

## Register a pass

Declare the input names, defaults, required buffers and read radius once.
In the draw function, append the stages for this frame to
`s.screen_passes`. A stage can override a subset of the inputs by name.
Use `screen::scalar`, `screen::toggle` and `screen::tint` for numbers,
booleans and linear RGB values. The callback receives the resolved inputs
in **declaration order**. Scalar and toggle values use X. Read all three
components for a tint. Return one scene-linear RGB pixel and true.
Return false for an unimplemented pass.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material { emission:v(0.6,0.07,0.025) });
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:1.6 };
    s.screen_passes.push(screen::Stage { "echo",[screen::scalar("mix",0.35)] });
}

fn shade(p: const screen::Pixel&, e: const screen::Effect&) -> float3,bool {
    if e.name != "echo" { return float3_0,false; }
    let here = screen::color(p);
    let left = screen::color(p,-4,0);
    return lerp(here,left,e.inputs[0].value.x),true;
}

fn main() {
    let effects = [screen::Effect { name:"echo",radius:4,inputs:[screen::scalar("mix",0.5)] }];
    film_with_passes(Film { title:"Echo",frames:1 },effects,draw,shade);
}
```

A film using [custom input readers](readers.md) can call
`film(spec,readers,effects,draw,read,shade)`. Ordinary films keep the
two-argument `film` entry point.

## What the callback sees

| Input | Meaning |
| --- | --- |
| `p.x`, `p.y` | Full-frame integer pixel indices, origin at the top left |
| `p.width`, `p.height` | Full resolution, including during a crop |
| `p.view` | Center-sample `View` for the final camera, with the same projection and clip planes as depth |
| `p.seconds` | Time of this exact shutter sample, in seconds |
| `screen::color(p,dx,dy)` | Previous stage or the scene-linear beauty render on the first stage |
| `screen::depth(p,dx,dy)` | Axial scene distance in meters, zero on a miss. Request `depth:true` |
| `screen::normal(p,dx,dy)` | World-space shading normal after normal mapping, zero on a miss. Request `normals:true`, which also provides depth |

Offsets default to zero. Each coordinate clamps to the declared radius
and then to the image edge. An unrequested buffer reads as zero.
Depth and normal use one center sample at the same time as the beauty
pass. On a partially covered pixel they can differ from a multisampled
color. Transparent beauty is premultiplied. Effects leave the original
geometric coverage unchanged.

Every stage reads an immutable source image and writes to a separate
destination. The next stage reads only completed pixels. Crops expand by
the sum of all enabled radii plus the [grade](grade.md) margin. The
valid rectangle shrinks after each pass. Shutter accumulation, exposure,
grading and encoding follow the chain. PFM and EXR receive the linear
result before display grading. Debug passes and model exports bypass
the chain. `--measure` times the renderer alone. Frame output timings
include all active effects.

## Validation and resume

The registry allows up to eight named inputs per pass and 64 stages per
sample. A disabled stage is checked and then skipped. Missing names,
duplicate inputs, incorrect types and invalid radii fail during binding.
A callback returning false or a nonfinite color stops the render before
the image or a companion model export is replaced. `--lint` checks the
bindings without shading pixels.

The resume receipt includes the compiled film, effect order, read
requirements, radii and resolved values. `tests/screen_export.py` changes
a value read from a file, then recompiles a different callback, and
checks that both invalidate an old frame. It also checks the two orders
pixel by pixel, compares four crops including a single pixel, and checks
one and four workers with transparent shutter samples.
