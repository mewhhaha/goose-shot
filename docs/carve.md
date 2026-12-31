# From drawings of every side to a model

`carve` turns pictures of one subject, seen from several sides, into a
closed, textured GLB. The outlines cut the shape. The pictures supply
the colours.

![A sheet with eight views of a tabby cat, the carved model from above and the same model in clay](gallery/carve-cat.png)

```sh
./goose-shot carve docs/gallery/carve-sheet.png --height 0.38 --out build/carved.glb --proof build/carved.png
```

This takes about ten seconds of CPU time. Open the proof first. Its top
row repeats the drawings and the row below shows the model from the same
sides.

## Get the drawings

Goose Shot doesn't draw. Start from one picture or idea, and ask any
image maker or artist for the other sides. This prints a request that
matches what the carver expects:

```sh
./goose-shot carve --prompt "the fox in the attached picture"
```

You can give one sheet with a grid of views or one file per view. PNG and
JPEG work. The default is eight views, four per row, each turned 45° from
the last: front, facing left, back, facing right.

- Keep one frozen pose, the same size and a level camera without
  perspective. Bent or crossed legs hide each other.
- Leave space between the drawings, and between limbs and body.
- Use a transparent background, or one flat colour that the subject
  doesn't have. Floor shadows count as part of the subject.

Drawings that are off centre or a few percent too large are corrected.
Pass `--no-align` when their positions are exact.

For other angles, list them in reading order. An angle is how far the
subject turned towards the left edge: 0 faces you, 90 faces left and 180
is the back.

```sh
./goose-shot carve front.png left.png back.png right.png --views 0,90,180,270 --out build/box.glb
```

## Read the result

The report gives a `mismatch` for every view: the area where the model
and the drawing disagree, as a share of the drawing. Drawings rendered
from a real shape stay below 0.09. Above 0.2 the command exits with 3 and
names the worst view. It still writes the model, so you can see the
problem in the proof. The usual cause is a drawing that
faces the wrong way or changes the pose.

`unseen` is the share of the texture that no drawing shows, such as a
belly. The carver spreads the nearest colours into it.

| Option | Use |
| --- | --- |
| `--height` | Metres from the ground to the highest point, ears and tail included. |
| `--roundness` | 1 rounds bodies and limbs between the views. Use 0 for boxes and buildings. |
| `--triangles`, `--texture` | Budget, 16,000 triangles and 1,024 pixels by default. |
| `--detail` | Cells along the longest side, 160 by default. Raise it for thin legs. |
| `--tolerance` | Backdrop colour range. Raise it for a noisy backdrop, lower it for similar colours. |
| `--max-mismatch` | Highest accepted mismatch, 0.2 by default. |

Exit codes are 0 for a pass, 3 for a mismatch and 2 for bad input.
Agents can use `shot_carve` over MCP.

## How close it gets

We drew four of our own models from eight sides, carved them and measured
the distance between the surfaces, in percent of the subject's height.

| Subject | Average | 95% of the surface |
| --- | --- | --- |
| Mannequin | 0.4 | 1.7 |
| Cat | 1.1 | 4.7 |
| Horse | 2.0 | 4.2 |
| Greyhound | 1.9 | 7.4 |

With the cat's drawings shifted by up to 3% and resized by up to 4%, the
average stays at 1.1. Without alignment it grows to 4.8 and the tail
shrinks away. The horse's thin ears are lost. These drawings come from a renderer and agree with each
other. Drawings from an image maker don't, and we haven't measured those.

Repeat it with your own model:

```sh
scripts/build bench/carve.goose build/carve_truth
build/carve_truth --allow-files . -- draw build/model.glb build/sheet.png 0.03 0.04
./goose-shot carve build/sheet.png --out build/copy.glb
build/carve_truth --allow-files . -- score build/model.glb build/copy.glb
```

## What outlines can't show

- Hollows are filled in. Eye sockets, a cupped hand or the inside of an
  ear are only painted on.
- Lighting in the drawings stays in the texture. Ask for flat, soft light.
- Whiskers and loose hair disappear. A stroke thinner than 1.4% of the
  height is dropped.
- Two parts that overlap in every view become one. A shallow crease can
  remain along a back or an arm.
- The model has no skeleton. [Bind it to one](skin.md) or start from a
  [rigged animal](footfall.md) when it has to move.

## Use it from Goose

```goose
import shot from "../src";

fn main() {
    var pixels: u8[>..] = [];
    var rgba: u8[>..] = [];
    let w,h,error = load_rgb("docs/gallery/carve-sheet.png",pixels);
    if error != "" { fail(error); }
    for i in w*h { rgba.append([pixels[3*i],pixels[3*i+1],pixels[3*i+2],255]); }

    var drawings = carve::Drawings {};
    let yaws: f32[8] = [0,45,90,135,180,225,270,315];
    let problem = carve::add(drawings,rgba[..],w,h,yaws[..],4);
    if problem != "" { fail(problem); }

    var scene = Scene {};
    var report = carve::Report {};
    let mesh,material,issue = carve::build(scene,drawings,report,carve::Settings { height: 0.38,detail: 96 });
    if issue != "" { fail(issue); }
    instance(scene,mesh,Transform {},material);
    assert(save_scene(scene,"build/carved-cat.glb") == "");
    assert(report.disagreement[0] < 0.1);
}
```

The [solver](../src/carve.goose) merges opposite views, lines the
directions up with each other and intersects them with rounded corners.
It then removes thin leftovers that no outline asks for. The
[painter](../src/carve_paint.goose) splits the surface into flat patches
and colours each spot from the view that faces it best. The
[test](../tests/carve.goose) carves three balls of known size.

The idea of carving a model from drawings comes from
[Bloodlathe](https://github.com/Sstobo/bloodlathe), which can also order
the drawings and add bones. This is a separate implementation.
