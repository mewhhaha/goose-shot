# Bake sculpt detail into a normal map

![Raised brass compass on the left and a normal-mapped two-triangle panel on the right](normal_bake.png)

The [compass](../bench/normal_bake.goose) on the left uses 73,728 triangles for the brass relief. Its two-triangle counterpart on the right gets the highlights from a 256 × 256 tangent-space map. The backing is the same on both sides. A normal map changes shading. True silhouette, parallax and the relief's cast shadow still require geometry.

Recreate the comparison and export the flat game asset with `scripts/build bench/normal_bake.goose && build/normal_bake --allow-files . --allow-fork --`. The output is `build/compass.glb`.

See [Wayfinder](wayfinder.md#compare-a-moving-light-in-goose-shot-and-blender) for a curved game prop and a Blender tangent-sign check under a moving light.

## Keep the high mesh out of the game asset

```goose
import shot from "../src";

fn main() {
    var high = Mesh {};
    rounded_box(high,v(1.05,1.05,0.2),0.08,8);
    var low = Mesh {};
    panel(low);
    let cfg = normal_bake::Settings { width: 128,height: 128,outward: 0.125,inward: 0.02,padding: 2 };
    var result = normal_bake::Result {};
    let err = normal_bake::project(result,high,low,cfg);
    if err != "" { print(err); return; }
    print(result.stats.hits," hits and ",result.stats.missed," misses");
    var scene = Scene {};
    let id,issue = texture_linear(scene,cfg.width,cfg.height,result.pixels);
    assert(issue == "");
    instance(scene,add_mesh(scene,low),Transform {},Material {
        roughness: 0.33,normal_texture: id,uv_sets: UVSets { normal: cfg.uv_set }
    });
    assert(save_scene(scene,"build/bevel-panel.glb") == "");
}
```

For separate local coordinate systems, pass the source and target transforms as the last two arguments to `normal_bake::project`. The target must have disjoint UV islands in the unit square. Choose `uv_set: 1` for `TEXCOORD_1`. Split vertices on mirrored seams so every corner of a triangle uses the same handedness.

For existing scene instances use `let id,err = normal_bake::bake(scene,result,high_id,low_id,cfg);`. These IDs index `scene.instances`. Both placements are included. Success binds the map at unit strength to the target, copying a shared material when necessary. Use a lit default material outside variant previews, with identity UV scale, offset and rotation. An error leaves the scene unchanged. This convenience call keeps the source in the scene.

## Tune projection

Each target texel center interpolates a world-space position and shading normal. The signed segment runs from `-inward` to `+outward` along that normal in world units. Both limits are nonnegative and at least one must be positive. Projection uses an acceleration tree of source triangles. The nearest compatible intersection by absolute distance wins, including coincident points. The source face and interpolated source normal must both have dot product above `min_cos` with the target normal. Zero rejects back faces. Increase the cutoff to reject oblique surfaces.

Use the source's geometric detail and vertex normals. Existing source bump textures and material effects do not enter the projection. Thin layers with similar normals may need separate bakes or tighter distance limits.

- `stats.covered` equals `hits + missed`. `peak_distance` is the largest absolute hit distance. `degenerate_uv`, `degenerate_source` and `degenerate_target` count skipped triangles. An overlap at a texel center reports `failed_face`.
- `coverage` is a row-major byte per pixel. Zero is untouched background, one a valid hit, two padding and three a covered texel with no projection. Background and misses start at neutral RGB (0.5, 0.5, 1). Padding extends only valid samples into empty texels and wraps at repeat boundaries. Reserve at least twice the padding width between islands.
- Inspect counts before binding. `project` returns the neutral map for a covered chart with zero hits. `bake` declines to attach such a map. Neither operation accepts a chart covering no texel centers.

## Tangent convention

The map is **linear**. Decode each channel with `2 * value - 1`. Red is the tangent component, green points along the positive bitangent (glTF +Y), and blue points along the shading normal. Do not apply an sRGB transfer curve. Flip green only for a consumer using the opposite convention.

The scene baker uses the target’s authored tangent stream when present. Otherwise it uses the glTF writer's area-weighted tangent accumulation for the selected UV set. It transforms normals by inverse transpose and tangents by the linear transform, then orthogonalizes the interpolated tangent against the shading normal. The bitangent uses `cross(N,T) * TANGENT.w` with an extra sign reversal for a reflected instance. The glTF importer uses the same fallback for a single tangent UV set. A procedural mesh without a stream uses per-triangle gradients, so smoothly curved charts can differ slightly from the exported per-vertex frame.

When a parent scale and child rotation introduce shear, scene baking uses the original local tangents and transforms them by the full node matrix. This matches the exported hierarchy. Recomputing tangents on a flattened mesh can change their direction at shared vertices.

The [independent reader](../tests/normal_bake_export.py) decodes the GLB and PNG from [the bevel test](../tests/normal_bake.goose), reconstructs both mirrored islands under a reflected nonuniform scale and compares every covered sample with normals derived from the source positions.
