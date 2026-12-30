# Stream terrain and instances in Godot

Bake one regular field into local meshes, then load nearby tiles from a
small index. The engine can keep distant hills resident while releasing
collision bodies and high-detail plants behind the player.

```goose
import shot from "../src";
import os;

fn main() {
    var field = terrain::Field {};
    let grid = terrain::Grid { 33,33,v(-16,0,-16) };
    assert(terrain::build(field,grid,terrain::Relief { seed: 777, amplitude: 2 }) == "");
    var atlas = biome::Atlas {};
    let cfg = chunks::Layout { cells: 16, world_x_mm: 1000000000123 };
    assert(make_dir("build/hills-level"));
    assert(chunks::save("build/hills-level",cfg,field,[],[],atlas) == "");
}
```

Choose an even tile width in cells from 4 to 512. The field width and
height in cells must both divide evenly into tiles. For colored terrain
supply a [biome atlas](biome.md) built on the field and the matching
surface palette as the last two arguments. An empty atlas with no palette
uses the solid `Layout.albedo` above.

## Prepare a reusable library

Each `chunks::Prototype` describes one shared `asset-ID.glb` in the output
folder. Write that model with `save_scene` or [`wind::save`](wind.md) before
streaming. Set `wind` for the latter and include the two wind sidecars.
Use the same numeric IDs and layers as the [ecology rules](ecology.md).
Pass the prototype list and the parent patch's placements to `chunks::save`
in place of the two empty arrays. Each placement belongs to one tile,
including objects exactly on seams. The positive side owns the seam
except at the outermost edge.

- Wind placements and their prototype nodes need positive, uniform scale.
  The exporter and Godot loader reject stretched wind placements. Static
  props can use different positive scales on each axis. Each wind batch
  expands its culling bounds by the part's local displacement multiplied
  by the largest combined prototype and placement scale in that batch.
- Set `collider` to a box's full dimensions at unit scale and set `center`
  relative to the pivot. The default has no collision, including grass.
  The loader builds these shapes and an exact ground triangle collider
  only for nearby tiles. Ground uses physics layer 1 and objects use 2.
- For distant trees, set `card_size` to a square enclosing the model
  and `card_y` to its vertical center. Pass the prototype's scene,
  `"build/hills-level/asset-ID.png"` and the prototype to `chunks::capture`.
  It writes a front orthographic albedo cutout with straight sRGB and
  coverage and rejects clipping. The distant mesh uses a Y-axis billboard.
  It is a single static view, so silhouettes can change at the switch.
- Distant grass is culled. Other assets without a card retain their shared
  geometry. A separate MultiMesh batch per tile, prototype and model part
  reuses geometry and wind attributes. Prototype scenes leave the cache
  when their last tile unloads.

## Read the version 1 package

`chunks.json` is published last. Keep the entire folder together and
include the raw files when exporting a Godot game. Asset paths are relative
to the folder. The index and its sidecars are for trusted build outputs.

| Field | Meaning |
| --- | --- |
| `world_origin_mm` | Signed decimal integers as strings for local (0,0,0) in the large world. One local unit is one meter. |
| `columns`, `rows`, `cells` | Tile grid dimensions and number of fine intervals per side. |
| `prototypes` | Stable ID, layer, model, wind flag, optional box and card. |
| `tiles` | Integer XZ coordinate, scene-local origin, ground bounds, adjacent coordinates and LOD files with step and triangle counts. |
| `collision` | The fine GLB also supplies the ground collider, with no second geometry copy on disk. |
| `instances` | Name of a versioned per-tile JSON file containing string IDs, prototype references, tile-local translation, XYZW quaternion, scale and `coarse_y`. |

Build the terrain and scatter in local scene units. The loader keeps
`world_origin_mm` as signed 64-bit integers. `world_position` returns
double-precision meters for external queries. Keep large numbers out of
single-precision camera, physics and mesh transforms.

`chunks::build` emits fine triangles or a mesh with every second interior
sample. A boundary fan preserves **every** edge sample and its parent normal.
No neighbor-dependent stitching or skirts are needed. Both levels address
the same border texel centers. `chunks::height` uses the emitted coarse face
ranges to sample the exact triangle below each pivot. The exported
`coarse_y` preserves its signed offset from the ground. On an update,
unchanged tile GLBs, instance files and index retain their timestamps.
Publish a completed build folder as a unit for live games.

## Run the loader

Copy `engine/godot/goose_chunks.gd`, `goose_wind.gd` and
`goose_wind.gdshader` together. A controller can attach the loader as a
child and pass a camera in that loader's coordinate system.

```gdscript
var terrain := preload("res://goose_chunks.gd").new()

func _ready():
    add_child(terrain)
    var err = terrain.open("res://hills-level")
    assert(err == OK)

func _process(_delta):
    var camera = get_viewport().get_camera_3d()
    terrain.stream(terrain.to_local(camera.global_position), 14.0, 60.0)
    terrain.seek(Time.get_ticks_msec() * 0.001)
```

Distance is measured to horizontal tile bounds. File reads and swaps are
synchronous. On missing files `stream` returns an error, reports coordinates
in `missing`, and retries next call. A previous LOD stays in place until
the replacement is ready. A first load with missing ground has no collider.
Stop movement into such tiles until they recover. Use `stats()` for loaded
counts and `clear()` to release all tiles and shared assets.

## Measure a fixed route

With the [engine test dependencies](interchange.md#test-cascade-in-a-game-engine)
installed, run `python3 tests/engine/chunks.py --render`. Omit `--render`
for physics and stream timing without a display. The harness verifies all
23 GLBs, stable IDs and file timestamps, raycasts 12 seam positions and
checks the trunk and grass filters. It hides tile (1,0), verifies fallback,
restores the file and checks recovery. The 49-frame route crosses five
columns and returns at Z = −6 with near and far radii of 3 and 14.
Results are written under `build/engine/chunks-*.json`.

This run used Godot 4.7.2 Compatibility at 640×360 with software OpenGL
(Mesa llvmpipe). Peak Godot static memory through the last route frame
was 39.32 MiB, excluding GPU memory. The first six warmup frames precede
the timed interval. Frame
time includes streaming through the end of drawing. Hardware results vary.

| Resident or elapsed | Minimum | Median | 95th percentile | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Tiles | 4 | 6 | 8 | 8 |
| Triangles | 10,316 | 11,008 | 20,632 | 20,632 |
| Instances | 9 | 13 | 18 | 18 |
| Tree cards | 3 | 5 | 6 | 6 |
| Collider shapes | 3 | 3 | 6 | 6 |
| Stream and wind update, ms | 0.061 | 0.217 | 2.819 | 2.901 |
| Frame, ms | 8.274 | 13.101 | 21.369 | 25.277 |
