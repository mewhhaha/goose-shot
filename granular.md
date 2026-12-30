# Sand, snow and footprints

[Tread](../examples/fluid/tread.goose) presses the same boot into 60 mm
of loose sand on the left and compactable snow on the right. Each tray
measures 400 × 400 mm. The shoe descends 33 mm into the surface, then
lifts clear. The sand forms a broad rim. Snow collapses under the load
and holds the rubber bar pattern. The tint inside the print follows
the simulated packing fraction.

![The boots at full pressure](gallery/tread-press.png)

![A broad sand depression beside a sharply imprinted snow sole](gallery/tread-print.png)

```sh
scripts/build examples/fluid/tread.goose
build/tread --allow-files . -- --at f14,f72 --spp 28 --stills build/prints
build/tread --allow-files . -- --set fine=1 --at f72 --still build/fine.png
build/tread --allow-files . -- --set heap=1 --at f72 --spp 28 --still build/piles.png
```

The heap variant pours one litre of loose material into each tray
between 0.05 and 0.85 s. The two heaps have equal volume and different
bulk densities. The more cohesive snow supports a steeper face.

![Sand and snow heaps on the two trays](gallery/tread-heap.png)

## Make an impression

This example uses one rounded pad. The [full boot](../studies/tread.goose)
uses eleven overlapping pads for the forefoot, waist, heel and tread.

```goose
import shot from "../src";

fn main() {
    var p = granular::Plan {};
    p.pads.push(granular::Pad { float2_0,float2 { 0.044,0.07 },0.024 });
    p.keys.push(granular::Key { 0,v(-0.02,0.10,0) });
    p.keys.push(granular::Key { 0.35,v(0,0.027,0),0.15 });
    p.keys.push(granular::Key { 0.61,v(0,0.027,0),0.15 });
    p.keys.push(granular::Key { 1.0,v(0,0.13,0),0.15 });
    let config = granular::Settings { material:granular::snow() };
    var s = granular::State {};
    let r = granular::solve(s,p,config,2);
    assert(r.status == granular::Status.Ok && r.error < 1e-9);
    print("depth mm ",1000*r.depth,"  rim mL ",1e6*r.raised);
    var f = terrain::Field {};
    assert(granular::field(f,s) == granular::Status.Ok);
    var m = Mesh {};
    assert(granular::surface(m,s) == granular::Status.Ok);
    assert(granular::save("build/print.exr",s) == "");
}
```

- A `terrain::Grid` gives the center of the first column, XZ spacing,
  dimensions and world UV scale. Its origin Y sets the rigid floor.
  Each center owns one full cell area, including at the closed edges.
  Start with uniform `depth` or provide nonnegative `Plan.depths` in
  row-major order. All distances are in scene units. Use metres for
  SI values.
- Each `Pad` has a local XZ center, positive half extents, a corner
  radius and an optional upward offset `lift`. The lowest overlapping
  pad determines the ceiling. Sample the footprint with several cells
  across the narrowest groove. Detail between samples can disappear.
  Contact includes the boundary, with a rounding tolerance of 0.00001
  times the smaller cell spacing.
- Set one or more increasing keys for a pad assembly. Keys hold outside
  the range. Translation and unwrapped Y rotation in radians interpolate
  linearly. Each tick splits at every key, then subdivides fast motion
  to limit travel to half the smaller spacing, including rotation.
  Even a press and lift within a single tick count against the substep
  budget. The collider is kinematic.
- Add a `granular::Pour` to `p.pours` for direct deposition. Supply a
  world XZ center, radius at least the larger spacing, loose volume in
  cubic units, start and duration in seconds. A radial kernel distributes
  the scheduled amount, including at a clipped boundary. It models
  grains arriving on the bed. The flight through air is outside the
  simulation.
- Keep the same `State` when advancing time. Rewinds or edits to any
  setup input restart from the original bed. `solve` samples the last
  complete tick. Read the cells and current `pose` after success.

## Material controls

| Control | Units and role | Sand | Snow |
| --- | --- | --- | --- |
| `density` | Loose bulk density in kg/m³ | 1,550 | 240 |
| `friction` | Tangent of the dry repose angle, 0 to 5 | 0.625 | 0.54 |
| `cohesion` | Additional surface shear strength in Pa | 0 | 14 |
| `layer` | Sliding layer depth in metres | 0.03 | 0.03 |
| `compaction` | Maximum fraction of loose volume lost under pressure, 0 to 0.9 | 0.025 | 0.42 |
| `hardening` | Fractional increase in yield grade at full packing, 0 to 10 | 0.08 | 2.4 |

Gravity acts downward at 9.81 m/s² by default. The uncompressed
yield grade is `friction + cohesion / (density × gravity × layer)`.
For each pair the more compacted column increases that grade in
proportion to its packing relative to the compaction limit. Each
sweep relaxes differences above this threshold along the eight
neighbor directions. The transferred depth depends on gravity, the
excess drop, the sliding layer thickness and the elapsed time. A pair
can move at most half the excess drop and must respect the current
collider ceiling.

Each column stores visible `depth` and irreversible pore `loss`.
Pressure first uses up the remaining pore space. Extra intrusion
pushes a mixture of material and its associated pore loss to the
nearest exposed edge of the pad assembly. A breadth-first search
routes that displacement through successively shallower layers of
the footprint. Gravity can then fill in the print after the lift.
The mass in a cell is `(depth + loss) × area × density`. The
`packing` function returns `loss / (depth + loss)` or zero for an
empty column.

## Measured results

The [benchmark](../bench/tread.goose) advances 720 ticks at 120 Hz
with two sweeps per substep. It runs separate pile and foot trials.
The table reports each final sample at 6 s. Heap slope is a linear fit
of height against radial distance between 15% and 80% of peak relief.
The largest remaining sum of pair transfers was below 0.002 mL per
tick. The film shows the trays at 3 s.

| Grid | Material | Pile slope | Pile rise mm | Print deficit mL | Rim volume mL | Rim height mm | Pore loss mL |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 81² | Sand | 32.77° | 72.36 | 395.44 | 354.83 | 21.13 | 40.61 |
| 81² | Snow | 37.26° | 80.97 | 673.56 | 39.00 | 12.76 | 634.55 |
| 121² | Sand | 32.60° | 71.63 | 392.76 | 352.48 | 20.98 | 40.28 |
| 121² | Snow | 37.09° | 80.12 | 672.47 | 39.71 | 13.75 | 632.76 |

`Report.error` is the absolute difference in kg between current mass
and initial mass plus the scheduled pour. The test allows
`1e-10 × max(1, mass)` kg at every tick. Maximum observed error was
below 6.7 × 10⁻¹³ kg over the eight runs. All boot trials left a
33 mm peak depression. The integrated deficit equals the visible
rim volume plus pore loss in the absence of a pour. The tests rewind
from 6 s to 0.375 s and compare every cell and the complete report
against ordered playback, then advance back to 6 s and compare again.

On an AMD EPYC 9V74, one release wtime run took 0.25–0.49 s per coarse
trial and 0.54–0.96 s per fine trial, including reports at each tick
and excluding mesh export. The plans used at most 315,312 and 703,152
bytes of array payload respectively.

```sh
scripts/build tests/granular.goose
build/granular --allow-files . --
scripts/build bench/tread.goose build/tread-bench
build/tread-bench --allow-files . --
```

## Terrain and game export

`field` supplies absolute world elevations to the [terrain
sampler](terrain.md). `surface` appends the equivalent smooth mesh
with world-space UVs. `save` writes 32-bit linear EXR or PFM data
for material lookup. Read red as world Y, green as the packing
fraction and blue as signed displacement relative to the starting
surface. Keep negative values and disable sRGB conversion. Column
`(x,z)` has texture center `((x+0.5)/columns,(z+0.5)/rows)`
in a top-left convention.

One height per column loses folds, overhangs, tunnels and buried
layers. The eight slide directions can leave facets on smooth piles.
This is a shallow granular bed with permanent compaction and local
slope relaxation. It omits free-flying grains, elastic rebound and
clumps breaking off in three dimensions.

## Cost limits

`granular::layout` checks the schedule and array budget before
allocation. Defaults allow 262,144 cells, 32 MiB of simulation
payload, 32,768 cumulative substeps and 12 substeps per tick.
The hard maxima are 1,048,576 cells, 256 MiB, 1,048,576 cumulative
substeps, 128 per tick, 4,096 Hz, eight sweeps, 64 pours, 128 pads and
4,096 keys. Arrays include the bed, displacement queue and input
copies. Estimates exclude allocator capacity and caller-owned data.
Export functions have separate byte budgets.

Grid, memory and step overruns have distinct statuses. `Blocked`
means a pad crossed the rigid floor or the assembly covered the
entire bed while material still needed room to escape. Reduce the
intrusion, open space beside the pads or raise the relevant budget
before solving again.
