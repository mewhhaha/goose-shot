# Walk through Alder Ford

[Download the playable Godot project](gallery/alder-ford-godot.zip) · [Edit the terrain in Goose](../bench/valley.goose)

Alder Ford is a playable 48 × 48 meter level generated from seed **6347**.
Follow a dirt trail past a meadow, walk across the stream and turn upstream
to see a shelf of exposed rock below a wooded ridge.

![The first-person trailhead in Godot, looking down the path between trees](gallery/alder-ford-game.png)

## Play the download

Extract the ZIP into its own folder, import `project.godot` in
**Godot 4.7.2 stable** and press **F5**. To play directly, run
`godot --path .` inside the extracted folder. The level loads at
runtime. Keep the original files in `data/` beside the scripts.

Move with **WASD**, look with the mouse, jump with **Space** and release
the mouse with **Escape**. Click the game to capture the mouse again.
Stepping off the edge returns you to the trailhead.

The 1.46 MiB source project contains the terrain, placements, wind data,
daylight, water and bridge. It includes a play guide and the MIT license.
You only need Godot to play locally. The package has no export preset.

## Rebuild from source

Start with the normal Goose Shot setup and the
[Godot and Khronos test dependencies](interchange.md#test-cascade-in-a-game-engine).
Run this command from the repository root.

```sh
python3 bench/valley.py
```

The command compiles [the generator](../bench/valley.goose) with
goose-to-wasm, runs it with wtime and creates the project at
`build/valley/game`. It validates the GLBs and exercises the route in
headless Godot. Use `godot --path build/valley/game` to play. Add
`--zip` to package a verified build. For example, the second command
below generates a ZIP with an alternate section of trail.

```sh
python3 bench/valley.py --zip build/alder-ford-godot.zip
python3 bench/valley.py --edit --zip build/alder-ford-alternate.zip
```

The packager reads the active chunk manifest to select runtime assets.
It excludes editor state, the route test, profiling scripts and the
diagnostic path mask. Fixed entry order, timestamps and permissions
make repeat builds reproducible with the same toolchain.

[The download check](../tests/engine/downloads.py) rebuilds both Alder
Ford and [Postmark](postmark.md), compares each ZIP byte for byte with
the published copy, extracts it into a fresh directory, opens the main
scene in the editor and plays it. It walks the full trail on the unpacked
level. With a display, `--render` also verifies the rendered games and
writes captures under `build/`. Add `--graphical-editor` to open the
editor on that display. The default editor check runs headlessly.

```sh
python3 tests/engine/downloads.py
python3 tests/engine/downloads.py --render --graphical-editor
```

## What the build exercises

- **Ground.** A 97 × 97 parent field at 0.5 meter spacing gets ridges,
  16 hydraulic steps and three thermal steps. Two splines grade a trail
  and cut a downstream channel through both tile rows. A 2.4 meter wide
  timber bridge spans the ungraded section at Z = 5. Four
  [chunks](chunks.md) each contain 48 × 48 fine cells.
- **Masks.** `data/path-mask.png` is linear RGB data, one pixel per terrain
  sample starting at minimum X and Z. Red is the graded path, green the
  stream profile and blue the vegetation exclusion weight. The [biome
  atlas](biome.md) blends trail, gravel, rock, moss and meadow colors.
  The builder also reserves capsules along each bank and trail.
- **Vegetation.** The same [placement rules](ecology.md) and seed produce
  34 oaks, 45 pines, 103 small rocks, four shelf outcrops, 2,332 clumps of
  tall grass and 129 groups of yellow flowers. The trees use the
  reduced branch profile as their near geometry. The [wind shader](wind.md)
  passes a gust across the trees and grass at 5 m/s every ten seconds.
  An animated surface material follows the stream ribbon.
- **Route.** `data/route.json` includes the 121 trail stations, river
  centerline, bridge dimensions and two comparison cameras. The test
  moves the same capsule as the player along the centerline, raycasts
  each station and three extra seam positions and checks bridge height,
  mesh-to-card switches, placement stability and wind time. It then
  verifies respawn, jumping and landing at the trailhead.
  Independent point-to-segment tests check that
  no planted pivot falls on the trail or inside the stream banks.
  The maximum observed difference between ground probes and exported
  heights was under 0.05 mm, including the tile crossing.

## Verify the edit

The build generates two independent copies and compares every output byte
and each placement ID and transform. Both contained 33 files and 2,647
placements. A third build moves the control at X = −14 from Z = 6.9 to
Z = 8.8. The comparison rejects changes in any unrelated tile. All 79
tree IDs, horizontal positions and rotations survived the edit. The
new shoulder raised tree 69 by 1.1 mm. The other 78 tree records matched
exactly. Nine placements were added and 13 removed.

Run `python3 bench/valley.py --edit` to publish the alternate trail. Run
the original command to restore the baseline. Each command regenerates
the candidates for verification and only installs differing assets.
The two trail versions differ in six files.

| Output | Reason for the change |
| --- | --- |
| `path-mask.png` | Grading and growth exclusion |
| `route.json` | Trail positions and terrain heights |
| `tile-0-1-0.glb`, `tile-0-1-1.glb` | Fine and coarse ground and materials |
| `tile-0-1.json` | Local placement records |
| `chunks.json` | Tile instance count |

`build/valley/rebuild.json` contains the reference file digests, changed
filenames, ID counts and local tree adjustments. Repeating the same
command publishes zero changed data files.

## Compare geometry costs

![Ground and aerial views, full geometry on the left and streamed tiles on the right](valley.jpg)

Run `python3 bench/valley.py --render` with a display. The harness launches
four fresh Godot processes so memory and resource caches stay separate.
Each pair shares the exported eye, aim, field of view, 640 × 360 resolution,
2× MSAA, lighting, gust and water timing. The near view looks toward
the bridge at ground level. The far view looks down the stream from above
the south edge. The left column in the reference image retains all geometry
and colliders. The right uses full tiles within 2.8 horizontal meters,
then switches to reduced terrain and static upright tree cards and drops
grass and collision. The bridge and water remain visible in both.

The frame timer starts before wind and streaming updates and stops at
the end of drawing. Load includes parsing and building the scene and
excludes process startup and first draw. Memory is the Godot static
allocator peak, excluding driver and GPU allocations. The table uses
the median of 12 timed frames after six warmups on Godot 4.7.2
Compatibility with Mesa llvmpipe. These CPU-rendered times are specific
to this environment.

| View | Loaded triangles | Instances | Cards | Collision shapes | Load ms | Frame ms | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Near, full | 741,326 | 2,647 | 0 | 193 | 171.06 | 1,439.09 | 47.32 |
| Near, streamed | 230,090 | 943 | 57 | 49 | 374.11 | 552.32 | 43.02 |
| Far, full | 741,326 | 2,647 | 0 | 193 | 168.22 | 1,699.58 | 47.28 |
| Far, streamed | 44,122 | 315 | 79 | 3 | 193.95 | 317.87 | 38.10 |

Streaming reduced median frame time by a factor of 2.61 nearby and
5.35 overhead in this run. Both streamed loads took longer. Each load
is one wall-clock sample on a shared machine and includes creating the
card textures. The near view needs both card and mesh assets.

The largest visual changes are the missing grass across the water and
the flatter tree crowns and shadows in the aerial view. Mean absolute
error across RGB channels was 11.98 near and 16.25 far on an 8-bit
scale. At least one channel changed by 16 or more in 30.9% of near pixels
and 50.5% of far pixels. These differences are computed from the PNGs
before creating the JPEG comparison. The aggressive 2.8 meter radius
makes this tradeoff easy to see. Increase `near_radius` in
[`valley.gd`](../bench/valley/valley.gd) for a longer grass draw distance.

[Recorded frame samples and camera settings](valley-metrics.json) are
included for comparison. Each render writes individual PNGs, JSON
measurements and the comparison sheet under `build/valley/frames`.
