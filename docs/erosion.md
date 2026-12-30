# Drainage and slope relaxation

`erosion::solve` edits a [terrain field](terrain.md) in place. It replaces
a row-major array of `erosion::Sample` records and returns volume totals and
an error string. Run the solve before creating terrain meshes. Keep the
original field if the watershed will need another edit.

The example protects a strip along the west bank and colors frequently
travelled channels blue. UVs sample the centre of each map texel.

```goose
import shot from "../src";

fn main() {
    var f = terrain::Field {};
    let g = terrain::Grid { 49,49,v(-6,0,-6),float2 { 0.25,0.25 },1.0/12.25 };
    let relief = terrain::Relief { seed: 33, amplitude: 0.16, wavelength: 1.7 };
    assert(terrain::build(f,g,relief) == "");
    var mask: f32[>..] = [];
    for &h,i in f.heights {
        let x: f32 = (i%49)*0.25-6;
        let z: f32 = (i/49)*0.25-6;
        h += 0.44*abs(x+0.9*trig::sin(z*0.68))+0.12*(6-z);
        mask.push(if x < -5.3 { 1 } else { 0 });
    }
    var maps: erosion::Sample[>..] = [];
    let p = erosion::Model { seed: 491, steps: 48, rain: 0.008, thermal_steps: 4, talus: 0.5 };
    let stats,err = erosion::solve(f,maps,p,mask,16);
    assert(err == "" && stats.exchanged > 0);
    var pixels: float3[>..] = [];
    for sample in maps {
        let wet = clamp(sample.runoff*0.05,0.0,1.0) as f32;
        pixels.push(lerp(v(0.52,0.32,0.11),v(0.03,0.29,0.56),wet));
    }
    var s = Scene {};
    let map,issue = texture_linear(s,49,49,pixels);
    assert(issue == "");
    var m = Mesh {};
    assert(terrain::tile(m,f,0,0,49,49) == "");
    let soil = Material { texture: map, albedo: float3_1, uv_offset: float2 { 0.5,0.5 } };
    instance(s,add_mesh(s,m),Transform {},soil);
    s.suns.push(Sun { v(0.7,-1,0.2),3,v(3.9,3.8,3.5) });
    s.environment = v(0.4,0.46,0.52);
    assert(save_scene(s,"build/erosion.glb") == "");
}
```

## Model

Each hydraulic tick adds water with mean depth `rain`. The amount at a
sample varies between 0.5 and 1.5 times the mean using the seed, tick and
global sample index. Up to the fraction `flow` of water and suspended load
moves one sample. The steepest downhill grade among eight neighbors wins,
using actual X and Z spacing. Ties follow row-major order.

Sediment capacity equals the outgoing water depth times `capacity` and the
grade clamped to 1. Pickup and settling apply fractions of the deficit or
surplus. Pickup is capped at a quarter of the next height drop. A fully
protected sample passes water and suspended sediment without editing the
bed. Intermediate protection scales the change by one minus the mask.

Interior sinks and flats retain water and allow sediment to settle.
Water depth does not raise the routing surface. On an open outer edge,
a sample with no downhill neighbor drains outward with zero carrying
capacity after settling. A closed edge acts like the interior. Each
`Sample.direction` gives the final world XZ heading, zero at a sink.
`runoff` sums outgoing depths over the hydraulic ticks. It can exceed the
local rain by a large factor in a channel.

Thermal relaxation follows the hydraulic phase. Set `steps` to 0 for
thermal alone or `thermal_steps` to 0 for hydraulic alone. Each thermal
pass moves up to one ninth of the excess height above the `talus` grade
toward the steepest eligible neighbor, scaled by `relaxation` and both
samples' editable fractions. Thermal transport stays within the field.

### Accounting

A sample represents one full cell area, including at the boundary. Local
water, suspended sediment and cumulative erosion and deposition are
depths. Report totals multiply these by cell area. The balances are

- `rain = water_retained + water_lost`
- `eroded = deposited + suspended + sediment_lost`
- `final bed volume − original bed volume = deposited − eroded + rounding`

The solver accumulates in float64 and writes float32 terrain at the end.
The rounding term includes small transfers lost during both accumulation
and final storage. Use local elevations when a high offset would obscure
small changes.
The remaining suspension is available in the map. A new call starts a
new rainfall event.

## Tile exchange and edits

A positive `tile_size` partitions the field into disjoint sample blocks.
Each reads a one-sample halo from the same immutable bed for that tick.
A shared transfer buffer delivers outgoing flux, including cross-tile
moves, in fixed global order. `Report.exchanged` counts those moves.
This mode still requires a shared resident watershed. Processing isolated
tiles as separate watersheds changes their drainage.

A changed neighbor can redirect outgoing flux to a second neighbor.
Allow up to two samples of influence per tick in each direction and one
more for the final direction or mesh normal. Rebuild the full watershed
when that halo would encompass it. Repeated storms can propagate a change
to the outlet.

### Measurements

[The benchmark](../bench/erosion.goose) solves the same 128-unit basin in
one block and in 32 × 32 sample tiles for 24 hydraulic and six thermal ticks.
Run `scripts/build bench/erosion.goose build/bench-erosion` and then
`build/bench-erosion -- 129` and `build/bench-erosion -- 257`.

| Grid | Whole | Tiled | Maximum height error | Array payload per solve |
|---|---:|---:|---:|---:|
| 129 × 129 | 59.9 ms | 62.1 ms | 0 | 1,597,536 bytes |
| 257 × 257 | 228.6 ms | 226.8 ms | 0 | 6,340,704 bytes |

These are medians of three timed solves after a warmup on a shared AMD
EPYC 9V74 CPU using the pinned wtime build. The benchmark also checks
exact equality of every sample map. `erosion::bytes` counts 96 bytes per
sample across output and scratch arrays. It excludes allocator rounding,
the input field and the caller's optional mask. Both modes use this budget.
