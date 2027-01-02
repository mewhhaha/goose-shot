# Asset budgets

A prop has a storage cost and a cost for each placement in a level.
Use a GLB or embedded glTF export to measure both. This works for
`--export` and `--export-animation`. Collection happens inside the
Goose writer, so a report needs no model reload or extra texture encode.

```sh
./goose-shot cascade --at f0 --export build/cascade.glb \
  --asset-report build/cascade-cost.json
```

Cascade at frame zero uses 1,224 stored triangles. Its 23 placements
submit 12,464 triangles before culling. Eleven copies of mesh zero alone
contribute 6,468 triangles.

## Profiles and CI

Create a project file named `budgets.json`. These example thresholds
illustrate the format. Choose limits using measurements from your game.

```json
{
  "version": 1,
  "profiles": {
    "mobile": {"instance_triangles": 12463, "decoded_texture_bytes": 8388608},
    "desktop": {"instance_triangles": 12464, "decoded_texture_bytes": 67108864}
  }
}
```

```sh
./goose-shot cascade --at f0 --export build/cascade.glb \
  --asset-report build/cascade-cost.json --budgets budgets.json \
  --profile mobile --budget-strict --lod LOD0
```

An example of the first diagnostic is

```text
goose-shot: mobile LOD0 instance_triangles 12464 > 12463 (largest mesh 0 contributes 6468)
```

The desktop profile passes because every limit is inclusive. The mobile
profile writes the report and exits with status 2. A strict violation
leaves the previous exported model intact. Omit `--budget-strict` to
log the same warnings while allowing publication. A missing profile,
unknown metric, duplicate metric or invalid limit is an error in either
mode. Specify at least one nonnegative integer limit in the selected
profile. Unspecified metrics are unrestricted.

Use one output, report and level label for each [mesh LOD](lod.md). In Goose, call
`cost::save` on each scene with the same profile. This example measures
two levels of the same sphere. To apply a budget, set `profile`, `budgets`
and `strict` on the check. A nonempty return string indicates an error.

```goose
import shot from "../src";

fn main() {
    for detail,i in [2,1] {
        var scene = Scene {};
        var mesh = Mesh {};
        sphere(mesh,1,detail);
        instance(scene,add_mesh(scene,mesh),Transform {},Material {});
        let stem = str("ball-",i);
        let level = str("LOD",i);
        let check = cost::Check { level: level };
        let err = cost::save(scene,str(stem,".glb"),str(stem,".json"),check);
        if err != "" { print(err); return; }
    }
}
```

## Read a version 1 report

The top-level fields include `level` (default `LOD0`), `profile` (empty for
measurement alone), `strict`, `within_budget`, the selected `limits` and a
`violations` array. Each violation gives the metric, measured value,
limit and largest contributing item. Ties use the first exported index.
The `meshes` and `images` arrays give all contributions in source mesh
and exported image order. Use the zero-based indices to find an item.
For each metric, compare the corresponding integer in `totals`.

| Metric | Measurement |
| --- | --- |
| `unique_vertices`, `unique_triangles` | Each stored mesh once, including any unused geometry in the exported buffer. No welding across mesh IDs. |
| `instance_vertices`, `instance_triangles` | Sum over placements using the mesh referenced by each exported node. |
| `instances` | Source primitive placements. One exported node can carry several primitives. |
| `primitives` | Primitive records across the emitted glTF meshes. Identical groups share a mesh. A shared primitive in two otherwise different groups counts twice. Actual draw calls depend on engine batching, culling and passes. |
| `materials` | Material entries written to glTF. |
| `geometry_bytes` | Raw position, normal, UV, vertex color, tangent and index streams before padding. |
| `images` | Distinct exported image payloads. A source used for both sRGB and linear roles needs one PNG per transfer curve. Materials within a role share the payload. |
| `encoded_texture_bytes` | The exact sum of PNG byte lengths before alignment or base64. |
| `decoded_texture_bytes` | Estimated texture storage at four bytes per texel, including opaque images. Excludes mipmaps, GPU compression, row padding and engine copies. |
| `encoded_bytes` | Exact file size. The overhead category includes metadata, padding, animation and base64 expansion. |

Per-image entries also give width, height, transfer curve, encoded and
decoded bytes, and source texture index. Procedural materials need to be
baked to image maps before they contribute to the exported image counts.
