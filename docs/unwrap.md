# Pack UV islands for baking

A [projected rock](triplanar.md) can enter `unwrap::pack` with no UVs. Use `target:0` to create its first chart.

![Six cube islands, reimported wood models and a curved wall with two circular end caps](unwrap.png)

Each swatch shows a 128 × 128 atlas. The middle shows the models after GLB export and reimport. The swatches hide two rings of padding so the four-pixel gaps are visible. Rebuild the [comparison](../bench/unwrap.goose) with `scripts/build bench/unwrap.goose && build/unwrap --allow-files . --allow-fork --`.

## Keep the original layout

```goose
import shot from "../src";

fn main() {
    var m = Mesh {};
    box(m,float3_1);
    var layout = unwrap::Layout {};
    let cfg = unwrap::Settings { width: 128,height: 128,density: 36,gutter: 4 };
    let err = unwrap::pack(m,layout,cfg);
    if err != "" { print(err," at chart ",layout.failed_chart); return; }
    assert(layout.charts.len == 6);

    var scene = Scene {};
    let wood = pattern_texture(scene,Pattern {
        kind: PatternKind.Wood,seed: 31,a: v(0.06,0.013,0.005),b: v(0.82,0.425,0.15)
    });
    let finish = Material { albedo: float3_1,texture: wood,uv_sets: UVSets { base_color: 1 } };
    instance(scene,add_mesh(scene,m),Transform {},finish);
    let id,issue = bake_texture(scene,0,128,128,2);
    assert(issue == "" && id >= 0);
    assert(save_scene(scene,"build/wood-cube.glb") == "");
}
```

By default, `unwrap::pack` writes `mesh.uvs1` and keeps `mesh.uvs` unchanged. The [color baker](bake_texture.md) uses the base-color slot's selected set. Set `target: 0,replace: true` to replace the first layout or `target: 1,replace: true` to regenerate the second. Changing a used set moves every map that samples it.

For [multi-channel baking](channel_bake.md#bake-into-a-packed-atlas), pass
`uv_set:cfg.target` to `baker::Settings` so the baker writes to the packed
UV1 layout. Its default destination is UV0. Reuse `cfg.width` and
`cfg.height` and set `padding:2` for the four-pixel gutter above.
If you need four rings on each side, reserve at least eight pixels between
islands and check that the charts still fit.

## Make the cuts

The default angle is 60 degrees. Neighboring triangles split when the angle between their geometric normals exceeds this value. Set 180 to rely on explicit seams and open boundaries. Coincident positions across existing normal and texture splits are joined for adjacency. The mesh must have consistent winding and manifold connections.

Use source vertex pairs for extra cuts. For the cylinder at right, `cylinder(m,0.44,1,24,true)` builds a wall with two rows of 25 vertices each. Pass `[unwrap::Seam { 0,25 }]` as the fourth argument to `unwrap::pack`. The seam opens the wall lengthwise. The default angle separates the caps. The result has three islands. An equivalent pair on the matching positional split selects the same edge.

Each open chart starts with an unfolding by intrinsic triangle edge lengths. This preserves a cylinder's faceted circumference. For a doubly curved chart the routine solves a least-squares conformal parameterization with two boundary pins. It rescales by area for a common texel density. Closed surfaces need cuts. If a chart folds, overlaps, fails to converge or exceeds the stretch limit, add seams or lower the split angle. The [test](../tests/unwrap.goose) includes a curved cap, an overlapping pleated fan, a shared panel diagonal and a narrow atlas that requires a quarter turn.

## Read the layout

- `density` is pixels per mesh unit, before instance transforms. A unit-square cube face at density 36 spans 36 × 36 pixels. Apply object scale before packing when you need world-unit density.
- `gutter` is the minimum clear width between chart bounding boxes. Half goes to each edge, including the repeat boundary. Use at most half the gutter for dilation. A tiny chart can miss every pixel center. Increase density for thin features.
- The stable skyline packer orders charts by longest side, then area, then discovery order. It may turn a chart 90 degrees when `rotate` is enabled. A failed placement reports `failed_chart` without shrinking the requested density. Enlarge the atlas, reduce density or change cuts. This heuristic can miss some feasible arrangements.
- `layout.island[face]` gives a chart index. Each chart records its first source face, face count, geometric area, bottom-left pixel origin, extent before rotation, rotation flag and maximum distortion. Mesh UVs use the image convention with the origin at top left.
- `layout.peak` is the worst directional stretch or reciprocal compression after area normalization, including rounding to the final mesh UVs. One is isometric. The default limit is 1.35. Increase the density if rounding distorts a very thin triangle. `failed_face` and `failed_chart` are zero-based, with −1 when unavailable.
- The mesh retains face order, winding and original vertex slots. Split corners append copies of the source position, normal, other UV set and any linear RGBA color. Use `layout.source[vertex]` to copy external data such as skin weights onto every output vertex. On failure the original mesh stays intact.
