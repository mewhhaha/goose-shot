# Compress a solid

A brass ram presses the middle of a silicone pad. The wall holds the left
face still. Move the ram at the right and watch the checker pattern spread
around the dent. The surface has thousands of vertices, while only 225
points drive the motion. Change `depth` to adjust the stroke in metres.

[![Teal pad under a brass ram](gallery/solid-press.png)](../examples/rig/press.goose)

```sh
./goose-shot examples/rig/press.goose --at f18 --set depth=0.26 --size 560x360 --spp 32 --still build/press.png
./goose-shot examples/rig/press.goose --at f0,f18,f30,f60 --size 420x300 --spp 8 --stills build/press
```

Use [elastic shells](soft.md) for a light closed surface with one volume
constraint. A solid enforces volume independently inside each tetrahedron.
An open render mesh, extra UV seams or a different surface resolution
can all use the same cage.

## Bind a render mesh

```goose
import shot from "../src";

fn main() {
    var cage = solid::Cage {};
    assert(solid::grid(cage,v(-1,-0.5,-0.5),v(1,0.5,0.5),int3 { 4,2,2 }));
    for &cell in cage.cells {
        cell.region = if cage.points[cell.ids[0]].x < 0 { 0 } else { 1 };
    }
    let materials = [solid::Region { shear:0.31,damping:14 },solid::Region {}];
    var pins: i32[>..] = [];
    for p in cage.points {
        let centre = p.x == 1 && p.y == 0 && p.z == 0;
        pins.push(if p.x == -1 { 0 } else if centre { 1 } else { -1 });
    }

    var rest = Mesh {};
    rounded_box(rest,v(2,1,1),0.105,6);
    var s = solid::State {};
    assert(solid::bind(s,cage,rest,materials,pins[..]).status == solid::Status.Ok);
    let home = solid::Target {};
    let down = solid::Target { rig::Pose { translation:v(-0.15,0,0) } };
    let wall = [solid::MotionKey { 0,home }];
    let ram = [solid::MotionKey { 0,home },solid::MotionKey { 0.15,down },
               solid::MotionKey { 0.30,down },solid::MotionKey { 0.325,solid::Target { down.pose,0 } }];
    let drives = [solid::Drive { wall[..] },solid::Drive { ram[..] }];
    let report = solid::solve(s,0.25,drives);
    assert(report.status == solid::Status.Ok);
    var deformed = Mesh {};
    assert(solid::surface(deformed,s));
    assert(deformed.faces == rest.faces && deformed.positions != rest.positions);
    assert(solid::solve(s,1.5,drives).status == solid::Status.Ok);
}
```

`grid` takes counts of boxes, each split into six positively oriented
tetrahedra. For a fitted cage supply `Cage.points` and `Cage.cells` directly.
For a cell `[a,b,c,d]`, the triple product of `b-a`, `c-a` and `d-a` must be
positive. Every point must belong to a cell. Avoid intersecting elements and
gaps. Bind checks indices, duplicate and degenerate cells, winding and finite
mass. It assumes the tetrahedra form a valid tiling.

The binder finds a containing cell for each render vertex with a spatial
index, then stores barycentric weights. Points shared between cells prefer
the lowest cell index. A point outside the cage reports `Outside` and its
`vertex` index. A bad bind leaves the previous state intact. The output
keeps faces and both UV sets, transports authored normals with the local
cofactor matrix and rebuilds missing normals from triangles.

## Direct the motion

- Assign a `region` per cell. `volume` and `shear` in 0–1 scale the position
  corrections for local volume and edge length per solver pass. Shared
  edges average their neighbouring stiffnesses. Each vertex receives a
  quarter of each incident tetrahedron's mass, computed from rest volume
  and positive relative `density`. Mass-weighted `damping` is in inverse seconds.
- Give each cage point an anchor index or `-1` for free flight. A target
  rotates a rest point around the origin then adds translation. For a bone,
  supply the posed frame composed with its inverse bind. A weight of one
  locks the point, zero releases it and intermediate values pull it toward
  the target each tick. The last drive key holds its final weight.
- Supply strictly increasing key times in seconds. A change to the keys or
  a backward seek replays fixed ticks. An exact tick samples only through
  that tick. A fractional time solves through the next tick and blends the
  two adjacent positions for display. Call `step` with live targets to advance one tick
  manually, or `reset` to restore rest. Calling `solve` after manual stepping
  begins a fresh replay. Rebind to change materials or solver settings.
- The defaults use 120 Hz, six passes and zero acceleration. Stronger
  corrections, more passes and a higher rate can change apparent
  stiffness. This position-based solver uses explicit attachments for
  contact. It has no automatic self-contact, fracture or collision detection.

## Check for damage

`solid::strain(s,i)` gives the current signed volume divided by rest
volume and a dimensionless shear measure. For the local deformation
gradient F, shear is the Frobenius norm of the deviatoric part of FᵀF.
Rigid motion leaves both volume error and shear at zero. Uniform scaling
changes volume alone.

Inspect `Report.status` before using a sample. `InvalidMotion` covers missing
tracks and invalid poses, times and weights. `Inverted` counts elements with
nonpositive volume. `Unstable` flags nonfinite strain or a threshold breach.
The defaults are 0.9 maximum absolute relative volume error and 12 maximum
shear. A failed tick reports the element, region and time in seconds and
keeps the previous accepted tick. Successful reports give the maxima across
the sampled cage. Keep the reports from each tick to measure an entire take.

## Preview cost

Run the [benchmark](../bench/solid.goose) on the target machine.

```sh
scripts/build bench/solid.goose build/solid-bench
build/solid-bench --
```

The following run used goose-to-wasm and wtime on a shared AMD EPYC 9V74
host. Each row gives the median of three one-second takes after one warm-up.
Both bind 1,176 render vertices, use default material settings, press the
right face by 0.15 m, then release it. Timing covers 120 calls to `solve`,
including strain measurements, and excludes binding, surface extraction and
rendering. `solid::bytes` counts the live state arrays including the render
bindings, excluding spare capacity, temporary allocations and caller data.

| Grid | Points | Cells | ms per tick | State bytes | Peak local volume error | Peak shear |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 × 2 × 2 | 45 | 96 | 0.152 | 85,080 | 3.88% | 0.332 |
| 8 × 4 × 4 | 225 | 768 | 1.093 | 163,368 | 4.20% | 0.408 |

Start with the coarse cage for timing. The finer one gives nine driven
points under the ram instead of one and resolves the edge of the contact.
At 0.251 s in the coarse test, free centreline points half a metre and
one and a half metres from contact moved 101.6 mm and 1.0 mm respectively.
At two seconds the largest residual displacement was below 0.001 mm.
