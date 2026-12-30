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
