# Headland prop library

Search by name, category, tag or control. Each result includes a Goose
generator, a small film, its controls and commands for a preview, a
turntable and a budgeted GLB export. Search works offline with Python 3
before compiler setup.

| [Cairn](../examples/library/cairn.goose) | [Lantern](../examples/library/lantern.goose) | [Rosette](../examples/library/rosette.goose) |
| --- | --- | --- |
| ![Five stacked stones capped with chalk](library/cairn.png) | ![An enamel storm lantern with brass hoops](library/lantern.png) | ![Jade leaves tipped with coral](library/rosette.png) |
| `stones` 3–6, `width` 0.75–1.25 | `posts` 4–8, `globe` 0.45–0.9 | `leaves` 12–32, `spread` 0.65–1.4 |

```sh
./goose-shot library
./goose-shot library plant --json
./goose-shot library brass posts
```

Search ignores case and matches every word. JSON version 1 returns
`assets`, `manifest` and `composition`. An empty result gives `assets: []`.
Each asset has a film name and repository-relative paths to the source,
module and preview. Run the argument arrays under `commands` directly
from the repository root. Append a pair such as `--set` and `leaves=18`
to vary a control. Each control includes its kind, default and limits.

## Try a variation

[Install the compilers](../README.md#first-frame) and run these commands
from the checkout. Movie encoding also needs FFmpeg and a fresh output name.

```sh
./goose-shot library/lantern --params --json
./goose-shot library/lantern --set seed=10 --set posts=6 --set globe=0.8 --at f0 --still build/lamp.png
./goose-shot movie library/lantern build/lamp.mp4 --draft --set seed=10 --set posts=6 --set globe=0.8
./goose-shot library/lantern --set seed=10 --set posts=6 --set globe=0.8 --export build/lamp.glb
```

Use whole numbers for the seed and part counts. The films truncate
fractions on these controls. `--set seed=N` selects the model in the
range 0–65535. The renderer's separate `--seed` option controls pixel
sampling. A cairn seed varies each stone's shape and placement. A lantern
seed varies the canopy and enamel. A rosette seed varies leaf positions,
lengths and colors. Each 48-frame orbit takes two seconds at 24 fps and
leaves the geometry still, so exporting any frame gives the same prop.

## Compose a scene

[![A cairn, lantern and three succulents on a sandy shoal](library/headland.png)](../examples/library/headland.goose)

```sh
./goose-shot new build/shoal.goose library/headland
./goose-shot build/shoal.goose --set seed=91 --at f12 --still build/shoal.png
```

Edit [the composition](../examples/library/headland.goose) or its copy.
The scaffold rewrites both package imports. For a film under
`examples/library/`, import `shot` from `"../../src"` and `headland` from
`"../../library"`. The [module](../library/headland.goose) provides three
functions with the same argument order.

| Generator | Settings with their defaults | Named children |
| --- | --- | --- |
| `headland::cairn` | `headland::Cairn { seed:31, stones:5, width:1 }` | Stone1, Stone2, … |
| `headland::lantern` | `headland::Lantern { seed:59, posts:5, globe:0.62 }` | Reservoir, Globe, Post1, Canopy, Bail, … |
| `headland::rosette` | `headland::Rosette { seed:17, leaves:30, spread:1 }` | Skirt, Crown |

For example, call
`headland::rosette(s,"Yucca",at(v(1,0,2)),headland::Rosette { seed:8 },parent)`.
Pass a scene, a distinct root name and a local transform. Settings and
parent node ID are optional. The default parent is the scene root.
Each call returns the new root node ID, or `-1` for invalid controls,
an invalid transform, an empty or malformed name, or an unknown parent.
Use a uniform scale when composing rotated nodes. Each prop stands on
its bottom center with +Y up, owns a local random stream and prefixes
its material names with the root name. Call `headland::turntable` only
when you want the example camera and lights.

## Batch and budget

```sh
./goose-shot assets library-assets.json --plan
./goose-shot assets library-assets.json
./goose-shot assets library-assets.json
```

The [manifest](../library-assets.json) builds one GLB, one cost report
and a 320×320 PNG per prop in `build/library/`. The second run skips
unchanged assets. Edit a single entry's `params` to rebuild that prop.
The [strict profile](../library/budgets.json) caps each GLB at 4,096
placed triangles, 20 instances, four materials and 500,000 encoded bytes.
These are per-prop limits. A scene with repeated generators needs its own
budget. The default reports give these measurements.

| Prop | Placed triangles | Instances | Materials | GLB bytes |
| --- | ---: | ---: | ---: | ---: |
| Cairn | 2,560 | 5 | 3 | 390,156 |
| Lantern | 2,616 | 16 | 4 | 88,644 |
| Rosette | 1,200 | 2 | 1 | 78,888 |

Each extra stone costs 512 triangles and stores split corners for its
facets. Each post shares a mesh and adds 32 placed triangles. Each leaf
adds 40 triangles. Stone shading and leaf tints use vertex colors.
Keep `COLOR_0` enabled in your engine's material.

Run `python3 tests/library.py` to check the catalog against the compiled
films, build and reimport the GLBs, inspect indexed triangles, vary seeds,
test budget limits and compare repeated exports. The images here were
rendered at frame zero with `--spp 32` and the default controls. The
composed view also uses `--size 640x640`.
