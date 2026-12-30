# Procedural trees and foliage

`foliage::grow(wood, leaves, tree, time)` appends one tree rooted at the origin
to two separate `Mesh` values. Y points up. The generator returns `false` on
invalid settings and leaves both meshes untouched. Omit `time` to sample
the pose at zero seconds.

For a grove, call `add_mesh` once for the wood and once for the leaves.
Reuse both IDs with the same transform for each pair of instances. Changing
the seed gives each tree a different silhouette. Changing only the leaf
count preserves the wood, so you can also render the same tree in winter
with `leaves: 0` and omit the empty leaf mesh.

## Shape and motion

Each stem carries one leading shoot at its tip and a spiral of side shoots.
The generator tapers each branch along a curved path and sweeps a capped
tube through it. Branches overlap at their joints. Each leaf is a thin,
folded surface with a curved midrib, pointed ends and its own UV chart.
The tip lies at UV (0.5, 0). The mesh has no billboard dependency or
camera-facing geometry.

| `foliage::Tree` field | Default | Meaning and range |
| --- | --- | --- |
| `seed` | 1 | Unsigned 32-bit shape seed |
| `height` | 2 | Length along the trunk, 0.01 to 1,000 scene units. The crown can extend above it |
| `radius` | 0.075 | Trunk radius before the basal flare, 0.3% to 10% of trunk length |
| `levels` | 3 | Generations of branching, 0 to 5. Zero gives one stem |
| `forks` | 5 | Shoots per branching stem, 1 to 8, including the leader |
| `crown_start` | 0.34 | Lower bound on the first attachment along the trunk, 0 to 0.92 |
| `spread` | 51 | Nominal branch angle in degrees, 5 to 105 |
| `shrink` | 0.56 | Nominal child length relative to its parent, 0.35 to 0.8 |
| `lift` | 0.22 | Upward bias of each new shoot, −0.5 to 0.75 |
| `lean` | (0, 0) | XZ slope of the trunk, vector length up to 1 |
| `sides` | 9 | Trunk cross section, 4 to 16 sides. Later generations lose two sides down to four |
| `leaves` | 9 | Blades on each terminal stem, 0 to 48 |
| `leaf_length` | 0.155 | Nominal blade length in scene units, 0.2% to 50% of trunk length |
| `leaf_width` | 0.078 | Full blade width in scene units, 10% to 150% of blade length |
| `wind` | (0, 0) | XZ sway as a fraction of trunk length, vector length up to 0.12 |
| `hz` | 0.35 | Sway cycles per second, 0 to 10 |

The number of terminal stems is `forks` raised to `levels`. A tree may have
up to 4,096 stems in total and 32,768 leaves. The default tree has 156
stems and 1,125 leaves, for 20,280 triangles. Reduce `levels` first for
trees in the distance. Use a uniform instance scale to resize the entire
plant while keeping the leaf and trunk proportions.

Wind moves the crown more than the trunk and adds a faster roll to the
blades. Pass `f.time` for smooth playback and shutter sampling. Sampling
any time within ±100 million seconds requires no earlier frames. Changing
time preserves face indices and UVs. This is a geometric deformation.
Branches and leaves may intersect and have no collision response.

## Ember

In [Ember](../examples/ember.goose), a warm disk silhouettes a windblown
tree while the camera moves sideways. The pot uses a turned profile
and a narrow brass rim. The moss and two pebbles share one sphere.

```sh
./goose-shot ember --at f36 --size 640x360 --spp 12 --still build/ember.png
```

[![A copper tree in a ceramic bowl against a setting sun](gallery/ember.png)](../examples/ember.goose)
