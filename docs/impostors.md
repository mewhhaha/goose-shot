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
