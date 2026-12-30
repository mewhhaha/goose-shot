# Shape an organic cage

Build one half, push sections out, soften a few landmarks and mirror
the result. This [paw builder](../bench/paw_form.goose) replays the
same edits with a different digit length and knuckle radius. The two
front faces of the half-paw keep their IDs through four extrusions.
Welding the center turns the half into a closed four-toed cage.

![A compact paw on the left and the same cage with longer toes on the right](paw.png)

Recreate this comparison with `scripts/build bench/paw.goose` and
`build/paw --allow-files . --allow-fork --`. The two settings are
`paw::Settings { 0.32,0.47 }` and `paw::Settings { 0.76,1.18 }`.

## Extend a selected region

The following example edits two connected quads together. It adds one
wall per boundary edge. The internal shared edge remains on the cap.
A second pull addresses those same cap faces by ID.

```goose
import shot from "../src";

fn main() {
    var m = cage::Model {};
    for p in [v(0,0,0),v(1,0,0),v(2,0,0),v(0,1,0),v(1,1,0),v(2,1,0)] {
        cage::point(m,p);
    }
    cage::quad(m,0,1,4,3);
    cage::quad(m,1,2,5,4);
    assert(cage::seal(m) == "");
    var selected: i64[>..] = [];
    assert(cage::region(selected,m,0,15) == "");
    var first = cage::Extrusion {};
    var second = cage::Extrusion {};
    assert(cage::extrude(m,first,selected,cage::Pull { distance: 0.4,inset: 0.1 }) == "");
    assert(first.walls.len == 6);
    let pull = cage::Pull { distance: 0.2,direction: v(0,0,1),wall_material: 1 };
    assert(cage::extrude(m,second,first.caps,pull) == "");
    let brush = cage::Brush { radius: 0.72,move: v(0,0.06,0.04) };
    assert(cage::proportional(m,[second.points[first.points[4]]],brush) == "");
}
```

`region` follows face adjacency across edges within the angle limit in
degrees. It stops at material changes unless `same_material` is false.
You can also pass your own connected list of face IDs.

`Pull.distance` moves the cap along an explicit normalized direction.
A zero direction follows area-weighted selected normals per point.
Use a positive `inset` alone for a flat inset or combine the two. The
inset offsets the perimeter along each point's tangent plane and miters
adjacent edges. Interior points stay in place during a pure inset.

The result includes cap IDs, wall IDs and a mapping from every source
point to its cap counterpart, with −1 outside the selection. Caps keep
the original material and corner attributes. Each boundary cycle gets
a fresh wall UV strip normalized by perimeter. A second UV set receives
the same new strip when present. Repack generated strips before a
nonoverlapping bake. Walls inherit the adjacent cap material unless
`wall_material` is set.

## Control falloff

Use `cage::influence(weights,model,point_ids,brush)` to inspect the
weight of every logical point before applying `proportional`. Radius
zero affects only selected points. Positive radii measure the shortest
path along authored cage edges from any selected point. A disconnected
digit receives zero influence even if it is close in space. Set
`connected` to false for direct Euclidean distance across gaps.

`Falloff` offers Smooth, Linear, Sharp, Sphere and Constant. The brush
scales about `pivot`, rotates about `axis` by `angle` radians and finally
adds `move`. Falloff blends each operation by its local weight. Scale
components must be positive. Generated normals follow the edited faces.
Authored normals use the weighted rotation and inverse scale at each
corner.

## Mirror a half-model

Call `cage::mirror(model,remap,cage::Mirror {})` with a
`cage::Remap` to append the reflected copy. The default plane is X = 0.
Choose any point on the plane as `origin` and a nonzero `normal`. The
new polygons reverse winding and reflect authored normals, keeping
both UV sets and the source material. The remap gives the reflected
point and face IDs. Replaying the half-model operations before mirroring
keeps both sides synchronized.

With welding enabled, build one side and leave its center open. Points
within `tolerance` of the plane snap to it and share one logical ID across
the seam. Remove center-facing caps before mirroring. Set `weld` to
false for two independent mirrored hands.

Edits check the candidate [cage](cage.md) before publishing it. Repeated
or disconnected faces, pinched rims, reversed inset edges, singular
miters and collapsed polygons fail without replacing the input. These
checks do not detect arbitrary collisions with other parts of the model.
