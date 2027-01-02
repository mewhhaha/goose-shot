# From drawings of every side to a model

`carve` turns pictures of one subject, seen from several sides, into a
closed, textured GLB. The outlines cut the shape. The pictures supply
the colours. A matching [normal or depth sheet](#add-surface-detail)
can add eye sockets, the curve of a muzzle and other shallow features.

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

## Add surface detail

![Unpainted cat faces in Blender from outlines, from outlines plus normals and from the original mesh](gallery/carve-relief.png)

The cat's eye sockets barely affect its outline. A normal sheet records
which way each part of the face points. With the same eight views, adding
the sheet reduced the mean distance to the original face from 4.34 mm to
2.81 mm on a 489 mm tall model. The distance measures the mesh alone.
Blender also shows the finer shading from the normal map. Thin whiskers
still need separate geometry.

Put a second PNG next to the colour drawings. Use the same dimensions,
view order, poses and framing. For individual colour files, tile the
matching views into one sheet using the same `--columns`. Leave empty
pixels black or transparent. Choose one of these two encodings.

- `--normals` reads a direction at each pixel. Red points right, green
  points up and blue points towards the camera. Encode each component
  from −1 to +1 as a linear byte from 0 to 255. A patch facing the
  camera is (128, 128, 255). Each camera has its own axes.
- `--depth` reads greyscale. Values 1 to 255 run from far to near over
  the width of one view. Zero is background. The slope between nearby
  pixels gives the surface direction.

The [carver](../src/carve_relief.goose) first records the directions
in the texture atlas. It moves the underlying surface inward only
where neighbouring views agree, by at most 3% of the model height.
The exported normal map describes the remaining detail relative
to that surface. Rotate a light over the GLB to see it. The proof
compares outlines and colour in flat light.

Check `relief.status` in the JSON report. When it is `applied`,
`mapped` counts shaded texels and `moved` counts vertices before UV
seams are split. Either count may be zero. When it is `ignored`,
`message` explains why the carver kept the original model and proof.
Missing or unreadable files, incompatible layouts, incorrect encodings
and poorly matched outlines cause this fallback. At least 94% of
each drawing must have data and 94% of the sheet's marked pixels must
overlap the drawings. Small differences inside those limits can still
misplace a feature. Omit both flags to skip this step entirely.

Try a cat with a known surface. This renders eight views of the standing
Footfall cat, then measures each reconstruction against the original.

```sh
./goose-shot rig/footfall --set animal=1 --set gait=-1 --set stage=0 --at f0 --export build/source-cat.glb
scripts/build bench/carve.goose build/carve_truth
build/carve_truth --allow-files . -- draw build/source-cat.glb build/views.png 0 0 build/normals.png build/depth.png
./goose-shot carve build/views.png --out build/plain.glb
./goose-shot carve build/views.png --normals build/normals.png --out build/relief.glb
./goose-shot carve build/views.png --depth build/depth.png --out build/depth.glb
build/carve_truth --allow-files . -- score build/source-cat.glb build/relief.glb cat-face
python3 tests/engine/suite.py --only carve
```

The [measurement](../bench/carve.goose) aligns the models horizontally,
then samples each surface in proportion to triangle area. For points
on the face it measures the nearest distance to the other mesh.
Average the two means and multiply by the original height to get a
distance. The [engine check](../tests/engine/carve.py) compares both
methods to the outline model. It also checks the normal map and its
orientation in Godot and Blender.

## What outlines can't show

- Outlines alone fill in hollows. A detail sheet can recover shallow
  curves. Deep cavities still need modelling.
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

For a relief sheet, call `carve::relief` after the last `carve::add`
with the drawing set, raw RGBA bytes, width, height and either
`carve::Relief.Normals` or `carve::Relief.Depth`. A nonempty return
string gives the reason the sheet was ignored. Use `carve::place` in
place of the `carve::build` and `instance` calls to install matching
glTF tangents on the instance. It takes the same arguments as
`carve::build`, optionally followed by a transform, and returns an
error string.

The [solver](../src/carve.goose) merges opposite views, lines the
directions up with each other and intersects them with rounded corners.
It then removes thin leftovers that no outline asks for. The
[painter](../src/carve_paint.goose) splits the surface into flat patches
and colours each spot from the view that faces it best. The
[test](../tests/carve.goose) carves three balls of known size.

The idea of carving a model from drawings comes from
[Bloodlathe](https://github.com/Sstobo/bloodlathe), which can also order
the drawings and add bones. This is a separate implementation.
