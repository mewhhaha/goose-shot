# Pinna, a sparring sleeve from polygons or clay

[Watch both sleeves flex in Godot](gallery/pinna-guard.mp4). The left
one starts with a half-circle and the right one with clay. Both finish
with the same editable layout of **11 rings of 12 points**. They share
a bend, a crease, the wing pattern and a game export. Compare the
forearm silhouettes to see which parts of the sculpt survive.

## Build the sleeves

Run the [comparison](../bench/pinna.goose) from the repository root.
It renders the four stages shown below. To skip the studio renders, use
`build/pinna --allow-files . -- assets` for the second command.

```sh
./scripts/build bench/pinna.goose
build/pinna --allow-files . --allow-fork --
build/pinna --allow-files . -- widen
```

| Output under `build/` | What you can change |
| --- | --- |
| `pinna-clay.clay` | Load the brush history with `clay::load` to undo or replay strokes. |
| `pinna-polygon.mres` and `pinna-clay.mres` | Edit control points, the level-two form or the level-three detail. |
| `pinna-polygon.glb` and `pinna-clay.glb` | Play `Guard` or set the `Flex` shape weight directly. |
| `pinna-polygon.png` and `pinna-clay.png` | Inspect each route from source to game mesh. |

`widen` reopens both detail projects, widens the elbow 14% along X and
11% along Z, and repeats the flex check and bakes. The cuffs stay fixed.
Find the results beside the originals with `-wide.mres` and `-wide.glb`
suffixes. Both routes use the proportion edit from the
[original elbow study](../bench/elbow_form.goose).

## Start with an extrusion

![Half shell, mirrored cage with three orange loops, bent ivory sculpt and finished teal sleeve](gallery/pinna-polygon.png)

1. In [polygon](../bench/pinna_form.goose), extrude the seven-point
   semicircular cap eight times along Y. Scale the new perimeter at
   each step. Leave out the two rings either side of the joint.
2. Remove the cap and flat wall. Give the upper arm some volume with
   a connected proportional brush, then [mirror and weld](cage_shape.md)
   along X = 0. Check that the brush stays clear of the weld seam.
3. [Cut and slide](cage.md) a full support loop on each side of the
   center ring. The highlighted trio sits at Y = −0.22, 0 and 0.22.
   The new edges reach across the welded plane.

## Start with a sculpt

![Clay arm with cream guide rings, retopologized cage, flexed sculpt and game mesh with a fuller forearm](gallery/pinna-clay.png)

1. In [sculpt](../bench/pinna_form.goose), start with a tapered field.
   Use [clay brushes](clay.md) to add two mirrored muscle forms and an
   elbow point, carve the inside of the joint and smooth the front.
2. Remesh the field into 26,364 triangles. Trace the eleven white rings
   on that surface and resample each to twelve landmarks. Join adjacent
   [guided strips](retopo.md) by passing the previous rail's point IDs.
3. Relax twice with both cuffs and all three joint rings locked. The
   reference extends beyond the open cuffs. Measured from the cage to
   the sculpt, maximum sampled deviation is 0.0403 scene units and RMS
   deviation is 0.0108. Those samples cover vertices, edge midpoints and
   triangle centers.

The routes now share point IDs, winding and face order. `reorder`
checks that each expected quad already exists and discards temporary
strip UVs. The 132 points form 120 quads with two open boundaries. A
point selection such as row five, column zero addresses the front of
the elbow in either project.

## Test the joint before painting

[The finishing pass](../bench/pinna_finish.goose) applies Catmull–Clark
[subdivision](subdivision.md) with pinned cuffs and a crease on ring
five. On the polygon arm it adds a level-two support stroke. On the
clay arm it projects level two back to the sculpt, fading the projection
out near the cuffs. It records those offsets in a
[multiresolution layer](multires.md). Both builds then add a raised
ridge and two incised grooves at level three.

Bend the control cage through 1.17 radians, about 67°. The ivory arm
in each image shows the displaced surface at full flex. Before packing
UVs the script checks the original triangles of the level-one game mesh
throughout the blend. It projects each moving triangle's area vector
onto its rest normal. The result is quadratic in the shape weight, so
the endpoints and any interior minimum cover the whole interval. A
nonpositive result stops the bake. This local test does not detect
collisions between distant triangles.

| Route | Minimum projected area relative to rest | Peak UV stretch | Normal samples | Misses |
| --- | ---: | ---: | ---: | ---: |
| Polygon | 30.92% | 1.118 | 85,841 | 0 |
| Clay | 30.64% | 1.625 | 83,872 | 0 |
| Polygon, wider | 31.28% | 1.202 | 89,316 | 0 |
| Clay, wider | 30.83% | 1.589 | 86,929 | 0 |

## Bake and play

The wing motif follows the rings in UV0. A back seam opens the arm
into one [packed chart](unwrap.md) in UV1 at 384 × 512. The
[normal baker](normal_bake.md) transfers 15,360 triangles of detail to
960 triangles at rest. The [material baker](channel_bake.md) fills
base color and packed metallic and roughness maps on the same chart.
The final teal sleeve in each image is the reimported GLB at one second.
The studio stands, source geometry and editing guides stay out of the
game asset.

`Flex` moves the position and normal of every split copy using its
original point ID. The [morph writer](interchange.md#export-editable-shapes)
also calculates tangent deltas on UV1 so the normal map follows the
elbow. At full flex the original static tangent could miss the chart's
direction by 71°. Reconstructing the tangent from the exported delta
reduced the worst error to less than 0.001° across all four builds.
At half weight the interpolated tangent differed from the recomputed
chart direction by up to 3.8°. These comparisons project the tangent
onto the plane perpendicular to the posed normal before measuring.

`Guard` runs for 1.92 s, holds the flex from 0.76
through 1.15 s and returns to rest. This single morph suits this
particular bend. Skinning and arbitrary joint rotations would need a rig.

The [Goose check](../tests/pinna.goose) also reopens both projects,
changes proportions, and compares all 572 rendered vertices against
the source cage at rest, halfway and at full flex. To run it and the
[Godot 4 playback check](../tests/engine/pinna.gd) after building the
sleeves, use the following commands.

```sh
./scripts/build tests/pinna.goose build/tests/pinna
build/tests/pinna --allow-files . --
mkdir -p build/pinna-godot
printf 'config_version=5\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n' > build/pinna-godot/project.godot
godot --headless --path build/pinna-godot --script "$PWD/tests/engine/pinna.gd" -- \
  "$PWD/build/pinna-polygon.glb" "$PWD/build/pinna-clay.glb"
```

With a display, the optional render check verifies the silhouettes and
cloth colors and saves 49 frames per build. The last repeats the first.
FFmpeg joins the first 48 frames for the side-by-side clip.

```sh
godot --audio-driver Dummy --path build/pinna-godot --script "$PWD/tests/engine/pinna.gd" -- \
  "$PWD/build/pinna-polygon.glb" "$PWD/build/pinna-clay.glb" --render
ffmpeg -framerate 25 -i build/pinna-godot/pinna-polygon-%02d.png \
  -framerate 25 -i build/pinna-godot/pinna-clay-%02d.png -filter_complex hstack=inputs=2 \
  -frames:v 48 -an -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -movflags +faststart build/pinna-guard.mp4
```
