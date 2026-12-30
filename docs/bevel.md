# Bevels on hard-surface props

![The same steel and blue enamel L-bracket with sharp edges, a two-segment bevel and a six-segment bevel](bevel.png)

From left to right, the same bracket has sharp edges, two segments and six
segments. The middle bracket takes 164 triangles. A 0.1 unit setback exposes
a narrow highlight without bending the broad enamel panels.

```goose
import shot from "../src";

fn main() {
    var m = Mesh {};
    box(m,v(2,1,1));
    var r = bevel::Report {};
    let cfg = bevel::Settings { width: 0.06,segments: 3,material: 1 };
    let err = bevel::apply(m,r,cfg,[cage::Pair { 0,1 },cage::Pair { 0,2 }]);
    if err != "" { print(err," at edge ",r.failed_edge.a," ",r.failed_edge.b); return; }

    var scene = Scene {};
    for tint,slot in [v(0.06,0.31,0.5),v(0.5,0.45,0.35)] {
        var draw = Mesh {};
        assert(bevel::part(draw,m,r,slot) == "");
        instance(scene,add_mesh(scene,draw),Transform {},Material { albedo: tint });
    }
    assert(save_scene(scene,"build/beveled.glb") == "");
}
```

Use `bevel::apply(m,r,cfg)` to select every interior edge whose face normals
turn by at least `cfg.angle` degrees (default 30). A one-microradian
tolerance keeps rotated right angles together at a 90° threshold. Coplanar
triangulation diagonals are excluded even at zero. An explicit list replaces that selection.
Pairs are undirected indices into the input positions. Topology welds exact
coincident positions, so either side of an attribute seam can supply an
endpoint. `r.selected` records the first vertex index for each welded endpoint.

- **Width** measures the perpendicular distance in each panel from the old
  edge line to the new rail. Acute corners can require a much longer cut
  along the neighboring edge.
- **Segments** ranges from 1 to 128. One gives a flat chamfer. Additional
  segments sample a rational quadratic arc with normals blending between
  the two panel directions. A single cut can end on a third panel or a
  sheet boundary. A pair of cuts can share a miter. Three or more meeting
  strips close with a triangle fan.
- **Material slots** default to zero. Pass one nonnegative ID per input
  triangle as the last argument, for example `bevel::apply(m,r,cfg,[],slots)`.
  By default a strip inherits its two adjacent materials. The first face
  supplies the extra segment for an odd count, including a one-step chamfer.
  Set `cfg.material` to a nonnegative slot to override strips and corners.
- **Attributes** on trimmed panels come from their original triangles.
  Each side folds its removed UV band onto the strip, keeping independent
  charts at the middle. Vertex colors and a second UV set follow the same
  interpolation when present. New corner fans use local planar UVs in both
  sets. [Repack the lightmap](unwrap.md) when unique texels are required.

After success, `r.faces[i]` records the output triangle's kind, original
source triangle, material and contributing edge for strips and corners.
Call `bevel::part` before changing the triangle order to extract a compact
mesh per draw. An empty selection keeps the original mesh intact.

## Diagnosing a rejected cut

Use consistently wound manifold panels or sheets. Remove overlapping copies
before welding. A duplicate, coplanar or open edge cannot be selected
explicitly. Partial selections at a junction with more than three structural
edges, unequal cuts along a shared unselected edge and extensions past a
reflex corner can require different topology. Continue the selection or
split the prop into parts.

A nonempty diagnostic leaves `m` unchanged. The report identifies the
affected original edge, conflicting edge and source triangle when available
through `failed_edge`, `conflict` and `failed_face`. Missing indices are −1.
Narrow panels, folded strips, intersections of new faces with nonadjacent
geometry and broken edge or vertex fans reject the operation. Reduce the
width or change the selection. If rounding a rail position would change
the requested setback by more than 1%, move the mesh closer to the origin
and apply its world transform after beveling. The checks assume valid source geometry and
allow neighboring triangles to touch at shared vertices.

## Reproduce the comparison

```sh
scripts/build bench/bevel.goose build/bevel
build/bevel --allow-files . --allow-fork --
```

[The fixture](../bench/bracket.goose) builds eight independently charted
panels, including a concave notch. [The test](../tests/bevel.goose) measures
108 rail samples at a 0.065 setback, compares both sets of UVs and the panel
normals, verifies winding and reloads a two-material GLB. The comparison
above uses a larger width to make the profile easier to see.
