# Tree species and growth stages

The editable presets `species::oak`, `species::pine` and `species::willow`
grow separate wood and leaf meshes around a shared branch skeleton.
The original [foliage generator](foliage.md) retains its settings.

![Oak, pine and willow in front view, side view, reduced detail, winter and sapling form](species-views.png)

Rows show oak, pine and willow. The columns show a mature tree, its side
view, reduced detail, bare branches and a sapling. Each orthographic frame
spans eight world units with the same root anchor.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    let bark = add_material(s,Material { albedo: v(0.24,0.12,0.06), roughness: 0.88 });
    let greens = [v(0.21,0.46,0.064),v(0.04,0.21,0.095),v(0.33,0.51,0.085)];
    for p,i in [species::oak(),species::pine(),species::willow()] {
        var wood = Mesh {};
        var foliage = Mesh {};
        var tree = species::Tree {};
        let err = species::grow(wood,foliage,tree,p,species::Stage.Mature,
                                species::Detail.Reduced,500,40000);
        assert(err == "");
        let t = at(v(6*(i-1),0,0));
        instance(s,add_mesh(s,wood),t,bark);
        instance(s,add_mesh(s,foliage),t,Material { albedo: greens[i], roughness: 0.72 });
        // Only the leaf mesh and leaf metadata change with the season.
        assert(species::season(foliage,tree,true));
        assert(tree.counts.leaves == 0 && foliage.faces.len == 0);
        assert(species::season(foliage,tree,false));
    }
    s.suns.push(Sun { v(0.7,-1,-0.6),3,v(3.9,3.8,3.5) });
    s.environment = v(0.4,0.46,0.52);
    assert(save_scene(s,"build/species.glb") == "");
}
```

## Shape and attachment

- `height` measures the trunk. New shoots and leaves can extend beyond
  it. `radius`, `flare` and `taper` set trunk width, extra root width and
  fractional radius loss along a limb. Primary branch radii are capped
  at a quarter of their horizontal reach to keep short arches from folding.
- `crown_start` is a fraction of trunk height. `crown_peak` positions the
  widest whorl within the crown. `spread` controls primary branch reach
  in world units. `angle` is the nominal angle from vertical in degrees.
  The species envelope and branch arches shape individual shoots.
- `bud_spacing` controls the vertical separation of branch whorls.
  `spokes` sets their branch count. `twigs`, `clusters` and `blades`
  control progressively finer branching. Willow `droop` sets hanging
  length relative to trunk height. Leaf dimensions are world distances.
- `tree.branches` lists parents before children. Each range of
  `tree.sections` contains centre points and radii. Branch `parent`
  and leaf `branch` are array indices. Evaluate an attachment with
  `species::socket(tree, index, t)` to get its position and direction.
  A zero direction signals an invalid request.
- Stable IDs identify retained branches and leaves across stages and
  detail levels. A sapling uses alternating branches and twigs on a
  half-height trunk. Reduced trees preserve section centres and radii.
  Editing the branching pattern can change which IDs have a counterpart.
- `tree.pivot` is local zero at the root. `lo` and `hi` include current
  foliage. The static `collider` is a box around the lower trunk up to
  the crown. Transform it along with the mesh for placement.

## Budgets and captures

`species::estimate` returns the planned counts or zeros for an invalid
profile. A branch budget includes the trunk. A triangle budget covers
both meshes. An exceeded budget leaves the current tree untouched.
`tree.counts` reports the result, including after a seasonal change.

| Seed 1 | Branches | Close triangles | Reduced triangles | Change in frontal coverage |
|---|---:|---:|---:|---:|
| Oak | 169 | 59,692 | 10,918 | −2.2% |
| Pine | 463 | 62,788 | 37,070 | −0.9% |
| Willow | 226 | 79,120 | 14,310 | −4.5% |

[The capture program](../bench/tree_silhouettes.goose) counts covered
subpixels at twice the output resolution on each axis. Run
`scripts/build bench/tree_silhouettes.goose build/tree_silhouettes` and
`build/tree_silhouettes --allow-files . --` to recreate the sheet as
`build/species-views.png`. It also exports three front-facing 224 × 224
RGBA cutouts and `build/tree-cards.glb` with alpha-tested cards.

The captures use fixed shading and a straight alpha coverage channel.
The root is at UV (0.5, 0.93), measured from the top left. The cards
face +Z. Turn them around their vertical axis in a distant view. For
close inspection and changing light, retain the wood and foliage meshes.
