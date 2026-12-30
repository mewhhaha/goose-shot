# Billboard impostors

A billboard replaces a distant mesh with a camera-facing rectangle.
A single view always shows the same image. A horizontal ring chooses
a different image as the camera moves around the subject.

![Eight azimuths of a leaning oak with a stationary trunk base](tree-ring.png)

The [oak test](../tests/impostor.goose) selects the trunk and leaves by
instance index. A second placement of the trunk shares the same geometry
but is excluded from both the render and the framing calculation.

## Bake one card or a ring of views

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var wood = Mesh {};
    var leaves = Mesh {};
    var tree = species::Tree {};
    let grown = species::grow(wood,leaves,tree,species::oak(17));
    if grown != "" { print(grown); return; }
    let lean = Transform { rotation: spin(v(0,0,1),-0.18) };
    instance(scene,add_mesh(scene,wood),lean,Material { albedo: v(0.43,0.18,0.05) });
    instance(scene,add_mesh(scene,leaves),lean,Material { albedo: v(0.28,0.62,0.12) });
    var sheet = sprite::Sheet {};
    var ring = impostor::RingBake { sheet };
    let settings = impostor::Ring { views: 8,size: 128,pivot: tree.pivot,origin_deg: 15,
                                   columns: 4,fixed_light: false,jobs: 2 };
    let problem = impostor::bake_ring(ring,scene,[0,1],settings);
    if problem != "" { print(problem); return; }
    let err = impostor::save_ring(ring,"oak.png");
    if err != "" { print(err); return; }
    print("Index at +Z ",impostor::ring_index(ring,v(0,0,1)));
}
```

Set `views: 1` for one card. To bake an imported prop, fill the scene with
`load_scene` and pass a list of zero-based instance IDs, or `[]` for all
camera-visible placements. An instance includes its mesh, material and
transform. The scene coordinates of the selected group become the local
coordinates of the new prop. Use the same coordinates for `pivot`, `up`
and `front`. Disconnected meshes outside the selection neither cast shadows
nor affect the size of the card. The source scene is unchanged.

With `fixed_light: true`, the default, add lights to the scene and display
the baked color unlit. Exposure and display mapping are baked into the
image. With `fixed_light: false`, the atlas stores unlit base color for
tinting or a lighting model supplied by the game. Both store sRGB with
straight coverage in alpha.

## Framing and filtering

The baker takes the maximum horizontal radius about the pivot and the
vertical bounds of all referenced vertices. A single cylinder encloses
the rotating asset. Every view uses the same square orthographic span
and vertical center. A leaning tree can leave empty space on one side
of the image. This keeps the root stationary at turns.
If the group is so far from the origin that the camera cannot represent
the requested angle or pixel spacing, move the group and its pivot
closer to the origin before baking.

`size` is the inner square in pixels. `margin` keeps the silhouette away
from its edges. `extrude` repeats the outer texels and `padding` adds a
transparent separator. The [sprite grid](sprites.md) sets the 8192-pixel
maximum edge. Use `columns` and `limit` to fit a smaller device. Use
base-level filtering or generate each mip independently per tile.

## Choose a view

The default camera starts on +Z. Positive angles rotate toward +X around
+Y. `front` projected perpendicular to `up` sets the zero direction.
`origin_deg` moves the first capture and `reverse` changes the order.
There are exactly `views` distinct angles, without a repeated endpoint.

`impostor::ring_index` takes the object-to-camera direction in prop space.
For a transformed prop, transform the camera position by the inverse model
matrix and subtract the pivot. Project that vector onto the first view's
right axis and direction. Apply `atan2(right, direction)`, divide the
angle in degrees by `step_degrees`, round to the nearest integer and wrap
by the number of views. Half-step ties go to the following capture.
At a pole the first view wins. An invalid direction returns −1.

## Version 1 metadata

`oak.json` sits next to `oak.png`. The top level contains `kind: ring`,
`image`, pixel `size`, `lighting`, `color_space`, `alpha`, `origin`,
`padding`, `extrude`, signed `step_degrees`, group-space `pivot` and `up`,
world-space `span` and tile-local `pivot_px`. Pixel coordinates start at
the top-left edge. To align the card's root, place its top-left corner at
`pivot + (up * pivot_px.y - right * pivot_px.x) * span / tile_width`
using the current billboard axes.

Each view contains its inner `rect` as x, y, width, height, the camera
`eye`, `right`, `up`, `forward` and opposite `direction`, plus
`angle_degrees` and the unwrapped lower and upper `range_degrees`.
The camera looks along `forward` in prop space. In texture space, V
increases down the image.

## Full-sphere and hemisphere octahedral views

With `impostor::bake_oct`, all three textures come from the same
orthographic visibility samples. The renderer shades each hit once and
keeps only a strip of temporary samples. This avoids separate depth,
albedo and normal renders of the same view.

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var model = Mesh {};
    rounded_box(model,v(1,1.3,0.64),0.11,4);
    instance(scene,add_mesh(scene,model),at(v(0.18,0,0)),Material { albedo: v(0.65,0.4,0.09) });
    var color = sprite::Sheet {};
    var normal = sprite::Sheet {};
    var depth = sprite::Sheet {};
    var bake = impostor::OctBake { color,normal,depth };
    let config = impostor::Octahedral { grid: 5,size: 96,hemisphere: true,texture_bytes: 8000000 };
    let issue = impostor::bake_oct(bake,scene,[],config);
    if issue != "" { print(issue); return; }
    let err = impostor::save_oct(bake,"prop.png");
    if err != "" { print(err); }
}
```

The example writes `prop.png`, `prop-normal.png`, `prop-depth.png` and
`prop.json`. Use a full sphere for freely rotated objects and the upper
hemisphere for terrain props. An odd grid from 3 to 65 cells per side
includes the central pole. Each tile covers a sphere centered on the same
pivot. Its radius comes from the group's largest horizontal and vertical
distances. The sensor is square and all tiles have one span and depth range.
The `bounds` array gives the minimum Y, maximum Y and maximum XZ radius
relative to the pivot, including the pivot itself. A player can skip rays
outside that cylinder and start depth reconstruction near its center.
Keep the group and pivot near the origin. The baker checks that the
coordinates can represent one depth step and validates every camera
before allocating the texture sheets.

### Direction mapping

Coordinates are right-handed with +Y up. Start with the direction **from
the prop toward the camera**. For a hemisphere, project a direction below
the horizon onto the horizon. Directly below the pivot choose +Z. Normalize
the direction so that `abs(x) + abs(y) + abs(z) = 1`.

* For the full sphere, start with `(a,b) = (x,z)`. When Y is negative,
  fold to `((1-abs(z))*sign(x), (1-abs(x))*sign(z))`. The sign of zero is +1.
* For the upper hemisphere, use `(a,b) = (x+z,z-x)`.
* Map to `uv = (a,b)*0.5+0.5`. The view at column i and row j uses
  `(i,j)/(grid-1)`, including the endpoints. Row zero is at the top.
  Mirrored samples along a full-sphere edge represent the same direction.
  All four corners are −Y. This duplication keeps adjacent samples on
  both sides of the fold available to a local filter.

To decode, start with `(a,b) = 2*uv-1`. On the hemisphere recover
`(x,z) = ((a-b)/2,(a+b)/2)` and `y = 1-abs(x)-abs(z)`. For the full
sphere compute `y = 1-abs(a)-abs(b)` and use `(x,z) = (a,b)` above
the fold. Below it, apply the same fold rule to `(a,b)` while preserving
the negative Y. Normalize the resulting vector to unit length.
`oct_encode` returns (−1,−1) for an invalid direction and `oct_decode`
returns a zero vector outside the square. At either pole the camera's
right axis is +X. Its up axis is −Z at the top and +Z at the bottom.

### Decode and reconstruct

The version 1 `octahedral` sidecar lists the three filenames and per-view
camera bases. The rectangles omit the repeated border and separator.
Read all textures at the same inner UV. Each has 8-bit straight coverage in
alpha. Uncovered pixels are all zero and must be excluded before decoding.

| Layer | Interpretation |
| --- | --- |
| `image` | Straight sRGB base color, without lighting. |
| `normal` | Linear RGB. Normalize `2*rgb-1` for the object-space shading normal. |
| `depth` | Linear bytes. Compute `code = 256*R+G`, then `depth_min + (depth_max-depth_min)*code/65535` in scene units. B is reserved. |

At a covered pixel center let `u = (x+0.5)/tile_width` and
`v = (y+0.5)/tile_height`. Reconstruct the object-space point with
`eye + right*(u-0.5)*span + up*(0.5-v)*span + forward*depth`.
Each basis comes from the matching view. One sample per pixel gives
center-ray geometry. Higher sample counts average covered depth, color
and normals before encoding. A pixel straddling several surfaces then
represents an average. For accurate geometry at a discontinuity, use one
sample and reject uncovered neighbors during playback.

Call `oct_plan` before allocating to obtain the raw texture byte count.
All three RGBA8 textures, padding and repeated edges cost
`12*atlas_width*atlas_height` bytes before mipmaps. The default budget
is 256 MiB. This is separate from the renderer's working memory and the
compressed PNG file sizes. The baker checks both the edge limit and the
byte budget before projecting any geometry. Store data maps as linear
textures and use the base level. Generate any lower-resolution levels
per tile, filtering covered values and renormalizing normals.

The [independent decoder](../tests/oct_export.py) reconstructs the
[asymmetric axis fixture](../tests/octahedral.goose) in both projections.
It checks each reconstructed point against the corresponding box face
within 0.00005 scene units, including the underside of the full sphere.

## Play and light a prop in Godot 4

Copy [goose_impostor.gd](../engine/godot/goose_impostor.gd) and its
[shader](../engine/godot/goose_impostor.gdshader) into the same directory.
Keep the JSON and its raw PNG files together. For a packaged game, include
the raw resources in the export or put the bake in a user data directory.
The reference loader reads the original bytes with FileAccess, bypassing
Godot's texture importer. The PNG files must stay RGBA8.

Place the following script on a Node3D whose child `Model` is the original
mesh hierarchy. Make a separate card for each placement, sharing one loaded
atlas resource and its textures.

```gdscript
extends Node3D

var atlas := preload("res://goose_impostor.gd").new()
var card: MeshInstance3D

func _ready():
    var error := atlas.load_atlas("res://orchard/full.json")
    if error:
        push_error(error)
        set_process(false)
        return
    card = atlas.make_card()
    add_child(card)

func _process(_delta):
    var camera := get_viewport().get_camera_3d()
    if camera:
        var error := atlas.update(card, camera, $Model, 18.0)
        if error:
            push_error(error)
```

`load_atlas` checks the format, tile layout, camera bases, header dimensions
and the texture budget (256 MiB by default). It leaves the last loaded data
intact on error. Keep that resource alive with its cards. After a successful
reload, make new cards for the new data. The distance switch measures world
units from the authored pivot. In the example the original geometry is
visible below 18 units. The card takes over at 18. An upper-hemisphere
atlas keeps the supplied mesh visible when viewed from below. Both children use the
same parent transform. Omit the model and distance to show a card alone.

### View selection and depth

For perspective, multiply the pivot-to-camera vector by the inverse linear
part of the prop transform. Orthographic rays all use the camera's positive
Z direction through that same inverse. Normalize in object space. Build the
card's axes around this direction and offset its center from the pivot by
the recorded `pivot_px`. The two axes need not stay perpendicular in world
space after a nonuniform scale. Their projection then matches the stretched
prop.

* A single tile receives weight one. For a ring, wrap the fractional view
  index into the view count, then crossfade its floor and successor. The
  last view blends into the first. These flat views suit low elevations.
  Fixed light uses emission only. An albedo ring uses a flat card normal.
* For an octahedral atlas, apply the direction mapping above. Multiply UV by
  `grid-1` and bilinearly weight the four samples of the enclosing cell,
  including the final endpoint. At a mirrored edge the baked boundary views
  coincide. Each has its own camera basis, including at the poles.
* For each card point, start with a ray through the plane near the center
  of the prop bounds. Project into each source camera and use axial depth
  to move along the ray. Up to four corrections refine the intersection.
  The four-tap filter inside a tile weights by coverage and rejects
  incompatible depths. The blend favors the closest surface, discards
  holes and writes the corrected depth into the scene depth buffer.
  The inverse transpose of the prop basis maps object normals into the
  world, followed by Godot's view transform for lighting.

This is a distant, opaque cutout with a hard switch and no cast shadows.
Grazing edges and surfaces hidden from all adjacent captures can still
lose detail. The projection uses parallel rays within a card even in a
perspective game. Keep the mesh near the camera or when the object fills
much of the screen. Use a full sphere for a card without a fallback mesh
if the camera can move below the horizon.

### Reproduce the comparison

Use Godot 4.7.2 stable and the Khronos validator. The first run checks the
fixtures, metadata, renderer-independent selection and transforms headlessly.
The second needs a display and uses the Compatibility renderer.

```sh
npm install --prefix build/engine --no-save gltf-validator@2.0.0-dev.3.10
python3 tests/engine/impostors.py
python3 tests/engine/impostors.py --render
```

For software rendering on Linux run the last command under
`LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a`. Find the comparison frames in
`build/engine/impostors/`. The [test prop](../tests/engine/impostors.goose)
uses an offset pivot, three branches and asymmetric overlapping crowns.

| Imported GLB | Full-sphere card at the same held-out angle |
| --- | --- |
| ![Tree with a gap between the trunk and the gold crown](orchard-mesh.png) | ![Depth card with the same lighting and gap](orchard-card.png) |

For 320×320 orthographic frames the silhouette error is one minus the
intersection over union of covered pixels. The two distances straddle the
mesh switch. Pivot drift compares the projected anchor in pixels. These
are worst cases across the sampled directions on Godot 4.7.2 and Mesa
25.0.7 llvmpipe. Each tile has 128×128 inner texels and a two-pixel border.

| Atlas | Raw texture bytes | Directions | Silhouette error | Pivot drift |
| --- | ---: | ---: | ---: | ---: |
| Single | 69,696 | 1 | 0.35% | 0 px |
| 12-view ring | 836,352 | 4 | 3.17% | 0 px |
| Full 9×9 | 16,936,128 | 11 | 5.83% | 0.0028 px |
| Upper 9×9 | 16,936,128 | 6 | 3.61% | 0.00054 px |

The full orbit includes the underside, both poles and an equator crossing.
The scaled, rotated prop had 3.12% error. The moving sun changed mean
display luminance by 0.244 on the full bake and by zero on the fixed ring.
The test also checks the empty gap beside the gold crown. A marker
placed 0.07 units in front of the pivot plane stays behind the reconstructed
trunk. At 0.21 units it becomes visible.

On the same shared Linux host, a moving view of 25 trees at 640×640 took
199.0 ms per mesh frame and 140.3 ms per full-sphere card frame. These
medians cover 11 frames after four warmups, including view updates and
readback to the CPU. This is a small software-renderer comparison.
Measure the crossover again on the target device, particularly when large
cards overlap or a game can batch the original meshes.
