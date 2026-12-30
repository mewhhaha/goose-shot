# Guide loops on a sculpt

![Quad flow and gold boundary loops on the left, the reimported game mesh at rest and blinking with its mouth open](retopo.png)

The [puppet](../bench/retopo_head.goose) starts as a 37,488-triangle [clay sculpt](clay.md). Its new face has two independent eyelid loops and one lip loop. The left view traces the cage edges and marks the openings in gold. The center and right views sample the exported game mesh at 0 and 0.6 seconds. A darker shell, antenna and earpieces are display props.

Run `scripts/build bench/retopo.goose && build/retopo --allow-files . --allow-fork --` for the [comparison](../bench/retopo.goose) and `build/puppet.glb`. The file includes the head, a 512 × 512 tangent-space map, separate **Blink** and **Open** morph targets and a short **Greeting** clip.

## Draw two rails

```goose
import shot from "../src";

fn main() {
    var reference = Mesh {};
    panel(reference);
    var world = World {};
    var tree = Tree {};
    assert(retopo::reference(world,tree,reference) == "");
    let n = v(0,0,1);
    var top = retopo::Guide {};
    var bottom = retopo::Guide {};
    let upper = [retopo::Anchor { v(-0.4,0.3,0.1),n },retopo::Anchor { v(0.4,0.3,0.1),n }];
    let lower = [retopo::Anchor { v(-0.4,-0.3,0.1),n },retopo::Anchor { v(0.4,-0.3,0.1),n }];
    assert(retopo::draw(top,world,tree,upper,8) == "");
    assert(retopo::draw(bottom,world,tree,lower,8) == "");
    var model = cage::Model {};
    var strip = retopo::Band {};
    assert(retopo::strip(model,strip,world,tree,top,bottom,3) == "");
    var report = retopo::Report {};
    let lock = cage::Pair { strip.points[9],strip.points[10] };
    assert(retopo::relax(model,report,world,tree,retopo::Relax {},[lock]) == "");
    assert(model.faces.len == 21 && report.openings == 1 && report.max_deviation < 1e-6);
}
```

`reference` builds an indexed reference and acceleration tree in mesh coordinates. Use the same pair throughout the operation. Rebuild them and refresh the guides when the original sculpt changes. A failed rebuild clears the index. The high-resolution mesh stays intact.

An anchor stores a position near the desired landmark and an expected outward normal. `retopo::snap(world,tree,anchor,limits)` casts along that axis in both directions. The nearest hit must satisfy both geometric and shading normal limits. This rejects a back wall even when another compatible surface is behind it. The returned pin has a position, interpolated normal, source triangle ID and barycentric coordinates.

Set `Limits.inward` and `outward` in mesh units. Keep both short near the lips, lids and thin ear rims. Set `min_cos` from zero to less than one. Higher values allow less normal variation. A landmark near two similar-facing surfaces can still pick the wrong one. Give the guide more control points or reduce reach.

## Route the quads

1. `draw` snaps the controls and resamples their polyline by arc length. Every interpolated point projects back onto the surface. For closed guides pass `true` after the sample count and omit the repeated endpoint.
2. Use the same count, closure and traversal direction on both rails. Align their starting landmarks. With eight samples and three rows, an open strip has 21 quads and a closed strip has 24. Intermediate rows project independently.
3. `strip` fills a `Band` with row-major logical point IDs and quad face IDs. The two outer rows are the rails. To stitch a strip into another cage, supply the existing ordered point IDs in `first`, `last` or both after the limits. They must match the corresponding rail exactly. Without explicit IDs all points stay separate, even when two surfaces nearly touch.
4. `relax` moves unlocked points toward the tangent-plane average of their one-ring neighbors, projects back and checks orientation after each pass. Boundaries stay fixed by default. Edge locks are pairs of point IDs. Supply a final list of individual IDs for extra pins. Failed projection, invalid connectivity or inversion leaves the input cage unchanged.

## Measure and pose

`retopo::measure(report,model,world,tree)` counts open, nonmanifold and inconsistently wound edges. It reports one-sided distances from logical vertices, edge midpoints and each rendered triangle's center to the closest source triangle. The maximum is sampled, so a narrow ridge between samples can escape detection. Relaxation runs the same check before committing.

| Puppet measurement | Result |
| --- | ---: |
| Quads | 2,516 |
| Triangles in the game asset | 5,032 |
| Boundary loops and edges | 3 loops, 68 edges |
| Nonmanifold edges | 0 |
| Maximum sampled distance | 0.012492 mesh units |
| RMS sampled distance | 0.001045 mesh units |
| Projected normal texels | 80,774 hits, 0 misses |

`retopo::pose` applies sparse point offsets to a separate cage. It checks polygon orientation and keeps each original game triangle facing forward, even when a posed quad would otherwise choose a different diagonal. It does not check all possible self-intersections. The [test](../tests/retopo.goose) measures each opposing pair along the eyelid and lip boundaries. The blink retains 11% of the original vertical clearance. The mouth grows to 184%. No pair shares an ID or closes its gap.

The puppet cuts six [UV charts](unwrap.md) along the original cube-to-ellipsoid seams and [bakes normals](normal_bake.md) into the second set. To propagate a pose to a split vertex `i`, look up `layout.source[i]` in the [cage render map](cage.md). The resulting logical point drives every copy of that corner. The export keeps game triangles fixed across both morph targets.
