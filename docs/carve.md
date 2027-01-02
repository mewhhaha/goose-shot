# From drawings of every side to a model

`carve` turns pictures of one subject, seen from several sides, into a
closed, textured GLB. The outlines cut the shape. The pictures supply
the colours.

![A sheet with eight views of a tabby cat, the carved model from above and the same model in clay](gallery/carve-cat.png)

```sh
./goose-shot carve docs/gallery/carve-sheet.jpg --height 0.38 --out build/carved.glb --proof build/carved.png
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
  perspective.
- Stand the subject square, with left and right legs side by side. A side
  view then shows two legs of a cat and a halfway view all four. In a
  walking pose every view shows the legs in other places, and the
  outlines cut them to pieces.
- Leave space between the drawings, and between limbs and body.
- Use a transparent background, or one flat colour that the subject
  doesn't have. Floor shadows count as part of the subject.

An image maker may keep the subject steadier when you ask for the front,
left, back and right views first and give it those as the reference for
the four halfway views. The cat above was drawn that way.

Drawings that are off centre or a few percent too large are corrected.
So are halfway views turned by the wrong angle, up to 26°, as long as
there is a front or back view and a side view to compare them with.
`drawn` in the report is the angle the carver found. Pass `--no-align`
when positions and angles are exact.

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
belly. The carver continues the nearest colours into it.

| Option | Use |
| --- | --- |
| `--height` | Metres from the ground to the highest point, ears and tail included. |
| `--roundness` | How far to round bodies and limbs between the views, 0.6 by default. 1 suits smooth, separate parts but can pinch a leg where it meets the body. Use 0 for boxes and buildings. |
| `--triangles`, `--texture` | Budget, 16,000 triangles and 1,024 pixels by default. |
| `--detail` | Cells along the longest side, 160 by default. Raise it for thin legs. |
| `--tolerance` | Backdrop colour range. Raise it for a noisy backdrop, lower it for similar colours. |
| `--max-mismatch` | Highest accepted mismatch, 0.2 by default. |

Exit codes are 0 for a pass, 3 for a mismatch and 2 for bad input.
Agents can use `shot_carve` over MCP.

## Add surface relief

With one colour sheet, supply one matching transparent PNG. Keep the
same pixel dimensions, pose, view order and outlines. Use linear bytes
without a colour transfer curve.

- `--normals normals.png` reads camera-space RGB. Red points right,
  green up and blue towards the camera. Encode each component from
  −1 to +1 as 0 to 255. A surface facing the camera is (128,128,255).
- `--depth depth.png` reads grey values, brighter towards the camera.
  Black to white spans the width of one view in world units. The depth
  origin can differ per view. Local differences give normals, skipping
  steep jumps and edges with missing pixels.
- `--bake-only` leaves positions and mesh normals alone. Use this for
  very coarse meshes or uncertain geometry. Inspect the GLB under moving
  light. The proof shows base colour only.

The report gives `relief` as `normals`, `depth` or `ignored` and counts
`displaced` vertices before UV splits. A missing or invalid supplement
falls back to the original carve. At least 96% of the subject in each
view must have alpha ≥ 128, and at least 96% of the opaque sheet pixels
must land on the subject. Matching silhouettes cannot detect every pose
or camera error. With separate colour files, omit the second sheet.

The [solver](../src/carve_relief.goose) uses the colour crops, corrected
angles and visibility buffers. The best visible sample supplies the atlas.
Only two nearby cameras with consistent normals can move a vertex. The
solver fits edge slopes on the welded mesh, cutting inward by at most 2%
of height and tapering toward outlines. It rejects local triangle flips.
The [normal baker](normal_bake.md) encodes the sampled directions in the
final glTF tangent frames, with neutral normals where no view contributes.
Deep hollows, geometry behind the visible surface and new holes still
need modelling.

From Goose, call `carve::supplement(drawings,rgba[..],w,h,columns,depth)`
after `carve::add` and before `carve::build`. A false result clears any
previous supplement. Use `carve::Paint { displace: false }` for baking
alone. The MCP options are `normals`, `depth` and `bake_only`.

## How close it gets

We drew four of our own models from eight sides, carved them and measured
the distance between the surfaces, in percent of the subject's height.

| Subject | Average | 95% of the surface |
| --- | --- | --- |
| Mannequin | 0.6 | 2.3 |
| Cat | 1.3 | 5.4 |
| Horse | 1.6 | 4.3 |
| Greyhound | 2.2 | 8.2 |

With the cat's drawings shifted by up to 3% and resized by up to 4%, the
average stays at 1.3. Without alignment it grows to 5.0. The horse's thin
ears are lost.

These drawings come from a renderer and agree with each other. The tabby
at the top was drawn by an image maker, so there is no true shape to
compare it with. Its views disagree with the model on 3 to 5% of their
area. An earlier sheet of the same cat, walking and with halfway views
that were off by up to 22°, reached 30% and failed.

Repeat it with your own model:

```sh
scripts/build bench/carve.goose build/carve_truth
build/carve_truth --allow-files . -- draw build/model.glb build/sheet.png 0.03 0.04
./goose-shot carve build/sheet.png --out build/copy.glb
build/carve_truth --allow-files . -- score build/model.glb build/copy.glb
```

### Standing cat with a second sheet

Run from the checkout with fresh output paths.

```sh
./goose-shot rig/footfall --set animal=1 --set gait=-1 --set stage=0 --at f0 --export build/cat.glb
scripts/build bench/carve.goose build/carve_truth
build/carve_truth --allow-files . -- draw build/cat.glb build/rgb.png 0 0 build/normals.png build/depth.png
./goose-shot carve build/rgb.png --out build/plain.glb
./goose-shot carve build/rgb.png --normals build/normals.png --out build/relief.glb
build/carve_truth --allow-files . -- score build/cat.glb build/relief.glb face build/plain.glb
```

Measured mean distance from the reference surface to the nearest carved
triangle, in percent of height. The face test filters 40,000 deterministic
area samples to Y ≥ 0.50, Z ≥ 0.48 and |X| ≤ 0.16 in the standing cat's
height units. It uses the plain carve's horizontal alignment for all
variants at each budget. The whole-body test uses the original independent
alignment and 4,000 samples.

| Input | Face, 16k triangles | Body, 16k | Face, 4k | Body, 4k |
| --- | ---: | ---: | ---: | ---: |
| Colour alone | 1.318 | 1.285 | 1.387 | 1.289 |
| Normals, bake only | 1.318 | 1.285 | 1.387 | 1.289 |
| Normals and displacement | 1.276 | 1.251 | 1.341 | 1.226 |
| Depth slopes and displacement | 1.267 | 1.250 | 1.345 | 1.244 |

The 4k runs used `--triangles 4000 --texture 512`. Baking alone preserves
geometry exactly. The 4k GLB grew from 353 to 596 kB with normals and
displacement. The worst outline mismatch at 16k rose from 3.05% to 3.26%.
These are results for one rendered pose. Small differences between inputs
may change with registration, resolution or the model.

Direct multiview depth reconstruction would need a shared depth origin,
fusion, gap filling and simplification. The eight depth views here contain
335,820 foreground samples. Joining adjacent pixel centres on each grid
along the top-right to bottom-left diagonal, skipping transparent triangles
and depth ranges above four byte levels, gives 649,019 overlapping triangles
before fusion. We did not measure a fused mesh. The carver keeps the closed
outline mesh and uses depth slopes to stay within the triangle budget.

## What outlines can't show

- Hollows are filled in. Eye sockets, a cupped hand or the inside of an
  ear are only painted on without a second sheet.
- Lighting in the drawings stays in the texture. Ask for flat, soft light.
- Whiskers and loose hair disappear. A stroke thinner than 1.4% of the
  height is dropped.
- Two parts that overlap in every view become one. A shallow crease can
  remain along a back or an arm.
- The model has no skeleton. [`bind`](bind.md) gives it one, and a walk.

## Use it from Goose

```goose
import shot from "../src";

fn main() {
    var pixels: u8[>..] = [];
    var rgba: u8[>..] = [];
    let w,h,error = load_rgb("docs/gallery/carve-sheet.jpg",pixels);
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
