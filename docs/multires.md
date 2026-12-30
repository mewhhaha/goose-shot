# Keep sculpt detail attached to a moving cage

![Straight sleeve, bent level-three sleeve and the normal-mapped game mesh](multires.png)

The [sleeve](../bench/elbow_form.goose) carries a raised ridge over the elbow, across both a UV seam and a crease. The left arm shows the original detail. The middle arm has a wider joint and a curved centerline. The right arm uses the same bend with a **960-triangle** game mesh and a normal map baked from **15,360 triangles**. The cuffs are display props.

Run `scripts/build bench/multires.goose && build/multires --allow-files . --allow-fork --` for the [comparison](../bench/multires.goose), the editable `build/elbow.mres` project and `build/elbow-game.glb`.

## Record a fine stroke, then edit the base

```goose
import shot from "../src";

fn main() {
    var base = cage::Model {};
    let rings = [cage::Section { v(0,-1,0),0.35 },
                 cage::Section { float3_0,0.42 },
                 cage::Section { v(0,1,0),0.36 }];
    assert(cage::tube(base,rings,12) == "");
    var detail = multires::Stack {};
    let cfg = subdivision::Settings { level: 3,boundary: subdivision::Boundary.Pinned };
    assert(multires::begin(detail,base,cfg) == "");

    var view = cage::Model {};
    assert(multires::evaluate(view,base,detail,3) == "");
    let brush = multires::Brush { radius: 0.18,height: 0.035 };
    assert(multires::stroke(detail,base,3,brush,[view.points[12]]) == "");
    assert(multires::evaluate(view,base,detail,1) == "");
    for i in 12..24 { base.points[i].x *= 1.16; }
    assert(cage::seal(base) == "" && multires::matches(detail,base));
    assert(multires::evaluate(view,base,detail,3) == "");
    assert(multires::save(detail,base,"build/joint.mres") == "");
}
```

Level zero is the editable [control cage](cage.md). Set the highest working level, boundary rule and geometry budgets with [subdivision settings](subdivision.md). Pass any crease list after the settings when calling `begin`. A successful `begin` starts a fresh stack. Keep the cage and stack together. Treat the stack's arrays as read-only.

`evaluate` rebuilds from the current control points up to the requested level. Each step refines the previous displaced surface. Higher levels are skipped. Switching previews leaves all recorded coefficients intact. The implementation uses temporary cages and local displacement arrays in addition to the subdivision payload budget.

## Layers and coordinates

- `stroke` sweeps a signed normal height over a point or polyline in mesh space. Falloff is `(1 - distance² / radius²)²` inside the radius. A negative height cuts a groove. An optional mask has one value per logical point at the working level, from zero for editable to one for protected. Use a short path or a mask near closely spaced surfaces.
- For freeform vectors, evaluate the working level into a separate cage, edit its points, reseal it and call `multires::capture(stack,base,edited,level)`. Only positions enter the layer. The base supplies the material, corner UVs, colors and authored normals. Use automatic normals on areas that need to respond to sculpting.
- One sparse layer belongs to each edited level. Recording replaces that level relative to the surface reconstructed from all lower levels. It resets that layer's gain to one. Higher coefficients are retained, and the full result is checked before the change is committed. A zero displacement set removes that level.
- `multires::gain(stack,level,amount)` changes an existing layer's multiplier. Try zero to compare against the underlying form. Restore one before making a further stroke to keep the original amplitude. Extreme multipliers can invert faces, in which case evaluation returns a diagnostic.
- Every displaced logical point records a neighbor ID and three distances. The neighbor defines a tangent in the area-weighted tangent plane. The second tangent and normal complete a moving frame. Distances retain their magnitude in mesh units through a coarse reshape. Both sides of a crease share one position, then sharp shading normals split after displacement. Singular frames are rejected.

## Topology and files

`multires::matches` compares the sealed control cage's point count, ordered face degrees and every corner's logical vertex ID. Move points and edit surface attributes freely. Preserve point identity and face order. Cutting a ring, deleting a face or changing the corner order requires reprojection. Keep the prior detailed mesh as a reference and start a separate stack on the revised topology. The tool detects incompatible topology and leaves existing samples intact.

`save(stack,base,path)` checks the highest level before replacing the file. If a gain or cage edit folds a hidden detail layer, the previous project remains intact. The versioned little-endian file holds the cage, both UV sets, colors, corner normals, materials, crease and boundary rules, gains and sparse detail. A checksum covers the records.

`load(stack,base,path)` validates sizes, seals the cage and reconstructs the full stack before replacing either output. An optional fourth `subdivision::Settings` supplies the point, face, triangle and byte limits for loading. The stored project supplies the level and boundary policy.

## Verify the game version

`multires::bake(low,result,base,stack,3,1,settings)` emits the level-one mesh and a [linear tangent-space normal map](normal_bake.md) from level three. Select a nonoverlapping UV set with `settings.uv_set`. Bind the same set to the normal slot. The sleeve uses its mirrored second layout at 256 × 512 and projects all 131,072 texels.

The [tests](../tests/multires.goose) track 317 ridge samples and 84 lower-level support samples. The crest stays at logical point 60 with height 0.036 within 0.000001 mesh units after widening and bending. All four render copies at the seam and crease keep the same position. Welding only for inspection finds exactly two open cuff boundaries. The tests also compare arbitrary tangential edits after rotation, repeated level switches, a byte-identical save and reload, and topology failures with unchanged detail.
