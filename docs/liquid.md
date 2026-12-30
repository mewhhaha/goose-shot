# A measured pour

[Cordial](../examples/fluid/pour.goose) fills a measuring cup, closes the
valve and rotates the cup through 96°. The cutaway hides the near wall
to show the inside. All four walls and the bottom still collide. The
same setup drives the film, the [benchmark](../bench/pour.goose) and
the [tests](../tests/liquid.goose).

| Filling at 0.6 s | Settling at 1.5 s |
| --- | --- |
| ![Orange stream and splashes](gallery/cordial-pour.png) | ![Level liquid in the upright cup](gallery/cordial-settled.png) |

| Water-like at 2.33 s | Syrup-like at 2.33 s |
| --- | --- |
| ![A stream hits the floor](gallery/cordial-tip.png) | ![Viscous liquid still clings to the tipped cup](gallery/cordial-syrup.png) |

## Run it

```sh
scripts/build examples/fluid/pour.goose
build/pour --allow-files . -- --at f18,f45,f70 --stills build/cup --spp 32
build/pour --allow-files . -- --at f70 --set syrup=1 --still build/syrup.png --spp 32
build/pour --allow-files . -- --at f18 --set fine=1 --set points=1 --still build/points.png
build/pour --allow-files . -- --set effect=1 --transparent --size 216x144 --spp 7 --atlas build/cordial.png
```

The last command writes 88 straight-alpha frames and a [sprite
manifest](sprites.md) for a one-shot effect at 30 fps. Use its source
rectangles and pivot. The camera widens to include the spill. Keep this
aspect ratio for registration or reframe before changing it. The stream
starts after two empty frames. For compositing, `--stills build/drink`
writes individual PNGs in place of the atlas.

Cordial rebuilds a surface from the current parcel positions. Vertices
appear, disappear and reconnect as the flow separates. Particle counts
also change during filling and escape. A [fixed vertex
cache](vat.md) requires stable topology and vertex order. Use the
sprite sheet, a mesh per sample, or particle records keyed by
`Parcel.id` for this effect.

## Define the shot

One scene unit is a metre in this example. Distances, accelerations,
kinematic viscosity and volume use the same scene unit throughout.

```goose
import shot from "../src";

fn main() {
    var p = liquid::Plan {};
    let center = v(-0.08,0.108,0);
    p.keys.push(liquid::Key { 0,rig::Pose { center } });
    p.inlets.push(liquid::Inlet {
        start:0.05, duration:0.8, center:v(-0.08,0.206,0),
        velocity:v(0,-0.6,0), columns:3, rows:3, count:432
    });
    let config = liquid::Settings { spacing:0.01, viscosity:0.000001 };
    let estimate = liquid::layout(p,config);
    assert(estimate.status == liquid::Status.Ok);
    var s = liquid::State {};
    let r = liquid::solve(s,p,config,1.6);
    assert(r.status == liquid::Status.Ok && r.retained == r.inflow);
    print("mL held ",r.retained*1e6,"  mL unaccounted ",r.error*1e6);
    var m = Mesh {};
    let mesh = liquid::surface(m,s);
    assert(mesh.status == liquid::Status.Ok && mesh.triangles > 0);
}
```

- A `Seed` in `Plan.initial` adds a parcel at time zero with an optional
  velocity. Each parcel represents `spacing³` cubic units. Choose an
  integer count for the required volume with `liquid::volume(config,count)`.
  Doubling linear resolution gives eight times as many parcels for a
  fixed amount.
- Each inlet emits horizontal XZ packets on a lattice one spacing apart.
  For N packets, packet k is due at `start + duration × k / N`, rounded up
  to a simulation tick. Start and duration are converted to ticks
  independently so exact packet intervals stay aligned. The last
  packet may be partial. Choose the downward velocity to clear the
  nozzle by one spacing between packets.
  Crowded sources can hit the pair or substep limits.
- A `Cup` has positive interior half extents, a uniform wall thickness
  and an open local +Y end. Set at least one key for the cavity center.
  Positions interpolate linearly and rotations follow the shortest arc
  between adjacent ticks. Keys hold outside their range. The
  [shot plan](../studies/pour.goose) eases a tilt using 25 keys.
  Motion is sampled at the simulation rate. Key very fast changes
  across several ticks so the solver sees the whole path.
- `lo` and `hi` bound the active world. The lower Y plane is solid
  unless `floor:false`. A parcel center past any open face leaves
  permanently. A source inside a wall or outside the domain returns
  `BlockedSource`. The cup is kinematic. It does not react to fluid
  forces. Keep the cup clear of the floor.
- Use one `State` per shot and treat its contents as read-only after
  `solve`. Playback advances to the last complete tick. Rewinding or
  editing a seed, key, inlet or setting restarts the simulation. Only
  render a successful sample. `s.vessel` is the current pose and
  `s.particles` holds each position, velocity, ID and entry history.

## Follow the volume

`initial + inflow` equals `retained + airborne + spilled + escaped`.
Each parcel occupies exactly one category. `retained` counts centers
inside the cup. `airborne` counts active parcels that have never entered.
`spilled` counts active parcels now outside after entering. A spill
can reenter. `escaped` counts all parcels removed at open boundaries.
`error` is the absolute residual in cubic units.

The nozzle delivers 432 mL from 0.05 to 0.85 s, in 48 packets of nine
parcels at 10 mm or 64 packets of sixteen at 7.5 mm. All four runs
retained the full pour before the tilt from 1.6 to 2.2 s. The table
compares RMS speed at rest and the volume split at 2.9 s. No parcels
remained airborne then.

| Spacing | Viscosity m²/s | RMS at 1.6 s, m/s | Held mL | Spilled mL | Escaped mL | Solver ms | Peak sampled bytes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 10 mm | 0.000001 | 0.0392 | 21.00 | 245.00 | 166.00 | 1,354 | 235,048 |
| 7.5 mm | 0.000001 | 0.0143 | 13.92 | 221.91 | 196.17 | 4,234 | 585,424 |
| 10 mm | 0.004 | 0.00115 | 344.00 | 88.00 | 0 | 1,651 | 235,960 |
| 7.5 mm | 0.004 | 0.00205 | 288.56 | 143.44 | 0 | 4,733 | 584,992 |

These are single native wtime runs on an AMD EPYC 9V74, sampling
all 697 ticks at 240 Hz, excluding meshing and rendering. At 0.8 s the
four RMS speeds ranged from 0.436 to 0.541 m/s. Maximum volume residual
was 5.43 × 10⁻¹⁴ mL or less. Maximum parcel penetration was below
0.00004 mm across every substep. The tests independently check all
four walls, the floor and the bottom at each tick, then compare the
final report and every parcel against a direct seek in the same build.

The accounting is exact up to floating-point rounding. The dynamics
are approximate. The solver uses unilateral position-based density
constraints, a compact 3D kernel and symmetric velocity exchange.
`viscosity` controls interparticle and wall drag. Numerical
`smoothing` and bulk `damping` add loss in inverse seconds.
Wall friction controls tangential slip. Parcel scale, iteration count
and step size affect drainage, especially for syrup. Compare resolutions
before choosing art settings. This model omits surface tension,
entrained air and two-way coupling to a free rigid body. For broad
surfaces with small height changes use the [pool solver](water.md).

## Bound the cost

`layout` validates the schedule and estimates array storage before
simulation. `Settings.limits` defaults to 8,192 total parcels, 262,144
grid cells, 196,608 neighbor pairs, 16 MiB, 32,768 cumulative solver
steps and 12 substeps per tick. The hard maxima are 65,536 parcels,
4,194,304 cells, 2,097,152 pairs, 256 MiB, 1,048,576 steps and 128
substeps. Use 1–4,096 Hz, 1–12 pressure iterations, up to 64 inlets
and up to 4,096 increasing keys. Spacing must be between 0.000001
and 1,000 units. The wall must be at least 0.4 spacings thick.

A linked grid limits the neighbor search to 27 cells per particle.
Extra substeps limit relative travel against a moving wall. Collision
projection uses a conservative cube of half width 0.46 spacings.
`liquid::clearance` returns the signed margin including this radius.
`Report.penetration` tracks the worst residual overlap. A failed
solve reports its reason, including `StepLimit`, `PairLimit` and
`Unstable`. Increase the relevant limit or slow the shot before
retrying. `liquid::bytes(s)` measures active array elements. The
layout estimate reserves the full pair budget. Both exclude allocator
capacity and the caller's input.

`liquid::surface` splats the active particles onto a padded scalar
lattice, clips against the cup and floor, then runs surface nets.
The field leaves a small gap at solid walls, increasing to three
quarters of a grid cell near the rim to keep triangles clear of its
sharp corners. This is a visual approximation. The test samples the
mesh at the vertices, edge midpoints and centroids at two points
during the spill.
`Surface.step` spans 0.25–0.75 spacings. `support`, `level` and
`relax` control merging, apparent thickness and smoothness.
The surface approximates the liquid outline and can lose small
droplets. Use the parcel counts to measure volume. The surface has
a separate default budget of 2,097,152 samples and 64 MiB, including
the added mesh, with maxima of 8,388,608 samples and 512 MiB.
A budget failure leaves the destination mesh unchanged.

```sh
scripts/build tests/liquid.goose
build/liquid --allow-files . --
scripts/build bench/pour.goose build/pour-bench
build/pour-bench --allow-files . --
```
