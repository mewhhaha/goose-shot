# Static mesh levels of detail

![Estuary's limestone with a wire overlay on the right half of each stone, from full resolution to 50% and 20%](lod.png)

From left to right, the Estuary stone keeps 54,592, 27,296 and 10,918
triangles. Each wire overlay shows the triangles on the right half of
the stone. The two tunnels stay open in every mesh.

## Build from a mesh

```goose
import shot from "../src";

fn main() {
    var m = Mesh {};
    sphere(m,1,2);
    var chain = lod::Chain {};
    let budgets = [lod::Target { ratio: 0.5 },lod::Target { triangles: 900 }];
    let err = lod::build(chain,m,budgets);
    if err != "" { print(err); return; }

    var palette = Scene {};
    add_material(palette,Material { albedo: v(0.65,0.44,0.17) });
    let source = lod::Source { "bead","jewelry",0 };
    assert(lod::save("build",source,chain,palette) == "");
    for item,i in chain.levels {
        print("LOD",i," triangles ",item.range.face_count,"  ",lod::reason(item.status));
    }
}
```

For an imported prop, use `extract_mesh(m,scene,mesh_id)` to select the
local geometry. Apply the original instance transform once in your engine.
Use `lod::extract(dst,chain,i)` to edit a generated mesh in Goose. A fourth
argument chooses one material ID and compacts just those triangles.

Give `lod::build` 1 to 64 decreasing budgets. Each target is a positive
triangle count or a fraction of the **original** face count, rounded down
with a minimum of one. Level zero retains the original geometry, attributes,
triangle order and unused vertices. The input stays intact. An invalid
request or mesh returns a diagnostic and leaves any prior chain untouched.

## What stays fixed

The reducer sums plane quadrics and minimizes the error along each eligible
edge. A small length penalty favors shorter edges on planar surfaces.
Priorities break ties by original vertex indices. A collapse removes two
triangles, so an odd budget can come in one triangle under. Each successive
level continues the same reduction.

- The mesh stays in its own coordinate system. There is no recentering or
  normalization. Add source vertex indices to `lod::Settings.pins` for
  sockets or exact attachment points.
- Boundary vertices, exact coincident render splits, endpoints of material
  transitions and sharp edges stay fixed. The default `hard_angle` is 50
  degrees between adjacent geometric face normals, with the same one
  microradian threshold tolerance as beveling. All render copies at
  a UV, normal or color seam retain their original attributes.
- Moving vertices interpolate normals, UVs, optional UV1 and linear RGBA.
  An edge must pass the local manifold link test. Surviving faces must keep
  positive area and winding relative to both the current and source faces.
  By default a nondegenerate UV triangle also keeps its winding in both
  charts. Disable `preserve_uv_winding` only for expendable UVs.

Check `level.status` before shipping. `Reached` means the mesh fits its
budget. `Locked` means every remaining edge touches a protected vertex.
`Constrained` means the remaining candidates failed topology or orientation
checks. See `chain.features` for protected edges and `level.rejected` for
attempt counts during that step. For each triangle of a level, index
`chain.source_faces` and `chain.materials` starting at `level.range.first_face`
to find its original triangle and slot. The textured sheet test asks for
one triangle, reaches 166 and records the constraint.

This path accepts static, consistently wound indexed triangles. A fully
split triangle soup can have no movable vertices. Very thin layered
surfaces still need visual inspection because local tests do not search
for intersections with distant surfaces. Skin weights, morph targets and
animations require a separate transfer or bake.

## Game handoff

For multiple materials, supply one nonnegative palette index per source
triangle with `lod::build(chain,m,targets,settings,slots)`. Supply the
same indexed materials and image textures in `palette`. Bake graph and wear
materials first. The writer copies the supplied palette into each level,
so omit unrelated materials and textures to keep the GLBs small.

The example writes `build/bead.lod.json`. Its version 1 contract is

| Field | Importer use |
| --- | --- |
| `source.asset`, `source.mesh` | Original file or asset ID and zero-based source mesh |
| `space` | `source-local`. Each GLB has identity node transforms |
| `materials` | Palette IDs in node order, stable across all levels |
| `levels[].level`, `file`, `report` | LOD0 first, followed by coarser levels. Resolve paths beside the manifest |
| `vertices`, `triangles`, `budget` | Actual exported totals including material splits and requested upper bound |
| `reached`, `reason`, `rejected` | Whether the level fits, the stopping reason and rejected candidate counts |

Import each file as a group of draws. Swap the whole group with distance
or projected size, using your engine's threshold policy. `lod::save` writes
each GLB and [asset report](budgets.md) through `cost::save` with its own
LOD label. Pass a `cost::Check` as the fifth argument to apply a common
profile. The manifest is written after all levels succeed. For atomic
deployment of a complete set, generate into a new directory and then
switch the active manifest.

For custom scenes or different profiles per level, use this loop with the
chain above. Populate the scene's palette before calling `draw`. The
`mobile` profile must already exist in your project file.

```text
for i in chain.levels.len {
    var scene = Scene {};
    add_material(scene,palette.materials[0]);
    assert(lod::draw(scene,chain,i) == "");
    let label = str("LOD",i);
    let check = cost::Check { profile: "mobile",budgets: "profiles.json",level: label,strict: true };
    assert(cost::save(scene,str("build/",label,".glb"),str("build/",label,".json"),check) == "");
}
```

## Verify against the Estuary export

```sh
mkdir -p build/tests
./goose-shot estuary --at f38 --export build/tests/lod-source.glb
scripts/build bench/lod.goose build/tests/lod-stone
build/tests/lod-stone --allow-files . --allow-fork -- render
build/tests/lod-stone --allow-files . --allow-fork -- time
```

The [benchmark](../bench/lod.goose) selects mesh zero and reloads every
level. The comparison above is `build/lod.png`. On one AMD EPYC 9V74
Linux worker, a single-threaded release build took a median 214 ms across
11 warm runs to generate all three levels in memory. That timing excludes
compilation, GLB I/O, rendering and validation.

[The independent check](../tests/lod_export.py) rasterizes the reloaded
triangles at 432 × 324, 96 pixels per unit. It compares orthographic masks
from +Z, (1, 0.3, 1) and +X. Intersection over union must reach 99.75% in
each view. Every covered pixel must also have a match within one pixel in
each axis. This fixture-specific tolerance includes the tunnel silhouettes.

| Level | Triangles | Front | Oblique | Side |
| --- | ---: | ---: | ---: | ---: |
| LOD1 | 27,296 | 99.9793% | 99.9824% | 99.9905% |
| LOD2 | 10,918 | 99.8574% | 99.8966% | 99.9196% |

The [two-material fixture](../tests/lod.goose) additionally checks a sharp
fold, two UV layouts, a pinned socket and the exported color texture.
All three masks match its source exactly.
