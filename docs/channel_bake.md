# Bake color, emission and material data together

`baker::bake` samples maps at texel centers in one pass over a UV chart.
The new material belongs to one instance. Another instance can keep
using the procedural source. Use `baker::save` to bake and write a GLB
or an embedded glTF together.

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var plate = Mesh {};
    panel(plate);
    var layout = unwrap::Layout {};
    let atlas = unwrap::Settings { width:128,height:128,density:120,gutter:4,target:1 };
    assert(unwrap::pack(plate,layout,atlas) == "");
    let checker = pattern_texture(scene,Pattern {
        kind:PatternKind.Checker,a:v(0.08,0.25,0.7),b:v(0.84,0.54,0.16),
        scale:v(3,3,1),
    });
    let metal = pattern_texture(scene,Pattern {
        kind:PatternKind.Checker,a:v(1,0.8,0.1),b:v(1,0.2,0.95),
        scale:v(3,3,1),
    });
    let surface = Material { roughness:0.87,metallic:0.9,
                             texture:checker,metallic_roughness_texture:metal };
    instance(scene,add_mesh(scene,plate),Transform {},surface);
    let config = baker::Settings { width:atlas.width,height:atlas.height,padding:2,uv_set:atlas.target,
                                   channels:baker::Channels { emission:false } };
    let issue = baker::save(scene,0,"build/painted-plate.glb",config);
    assert(issue == "");
}
```

## Bake into a packed atlas

[Pack the mesh](unwrap.md) before calling `add_mesh`. The packer defaults to
UV1 and the baker defaults to UV0. Pass `uv_set:atlas.target` to write the
new maps into the packed layout. The plate still reads its checkers from
UV0. If you leave the destination at UV0, overlapping faces can fail the
bake and a valid UV0 layout can silently receive the bake instead.

Use the same width and height for both steps. The gutter spans the gap
between two islands, while padding grows from each edge. Reserve
`gutter >= 2 * padding`, including at the texture's repeat boundary.
With the default four-pixel gutter, set `padding:2` as above. To keep the
baker's default `padding:4`, pack with at least `gutter:8`.

The [round-trip test](../tests/unwrap_bake.goose) splits a shared edge,
rejects overlapping UV0 and bakes a mirrored instance into UV1.
The [export check](../tests/unwrap_bake_export.py) verifies both rings
of padding and the color and data channels in the embedded PNGs.

## Inputs and outputs

| Channel | PNG representation | Separate material control |
| --- | --- | --- |
| `color` | sRGB base color, linear alpha when needed | `albedo` and `alpha` |
| `emission` | sRGB emissive color | `emission` including HDR intensity |
| `occlusion` | Linear red | `occlusion_strength` |
| `roughness` | Linear green | `roughness` |
| `metallic` | Linear blue | `metallic` |
| `normal` | Linear tangent-space RGB | Scale folded into the baked directions |

The default selection includes color, emission, roughness and metallic.
Enable `normal` to reorient a map into a different chart. A custom
`bake_with` callback then receives and returns the normal in world space.
The baker projects it into the target triangle’s signed tangent frame,
sets `normal_scale` to 1 and pads the image like other channels.
For [triplanar mapping](triplanar.md), use `triplanar::bake` to choose
the matching channels automatically.

Selecting occlusion binds the same packed image for AO and metallic-roughness when
both are requested. Otherwise the red channel is white and any existing
AO binding stays in place. If only roughness or metallic is selected,
the baker samples the original map for the other component. Images
store multipliers. Factors and vertex paint still apply exactly once
at shading time. Keep map values within [0,1] and put luminous intensity
in the material.

* A baked material keeps its display name. Reset a variant preview with
  `select_variant(scene, "")` before baking an overridden instance.
* Imported `KHR_materials_unlit` materials use one RGBA image. Select
  `color` and edit `Maps.color` and `Maps.alpha` in a callback. Other
  channel selections have no effect on an unlit output. The renderer uses
  its RGB for emission and preserves alpha clipping on export.
* Choose `uv_set:0` or `uv_set:1` for the output. Each source reads its
  own UV set and transform. An unbaked map needs an identity transform
  because the source material shares one transform across slots.
* Provide a chart inside [0,1]. Zero-area triangles, empty coverage and
  two faces covering the same texel center are errors. Shared edges use a
  half-open fill rule. Subpixel overlaps can escape this test, so choose
  a suitable resolution and inspect the UV layout.
* Padding copies the nearest available ring of covered texels, with
  deterministic tie-breaking and wrapping at texture boundaries. Leave
  room between islands for both sides. The working buffer estimate is
  limited to 1 GiB before allocating images.
* `baker::bake_with` takes the scene, instance ID, settings, output
  material and a Goose callback. The callback receives the read-only
  scene, a `baker::Point` with local position and world-space surface
  data, and the original `baker::Maps` multipliers. Return the new
  multipliers. Set matching output factors when supplying absolute values.
* A failed bake leaves the original material, texture arrays and instance
  binding intact. A failed `baker::save` also preserves the last good file.
  Other users of a procedural source need their own bake to show those
  maps in a game. The exporter cannot embed procedural code in glTF.

For a single procedural base-color map with shared UVs, see
[`bake_texture`](bake_texture.md). The regular test suite reads the PNG
bytes and glTF factors independently in `tests/channel_export.py`.
