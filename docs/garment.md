# Sew open triangle garments

See [moving garments](garment-motion.md) for a rig or animated surface and
[cloth contact](garment-layers.md) for folds and overlapping layers.

The [hanging sleeve](../examples/cloth/sewn.goose) starts as two tapered
panels. A brass hoop holds the top edge while gravity pulls the cuff down.
The yellow borders meet along two seams. The red and teal panels retain
their own UV islands and both ends stay open.

| Before sewing | After the seams close |
| --- | --- |
| ![Open pair of panels](gallery/sewn-open.png) | ![Joined sleeve](gallery/sewn-closed.png) |

```sh
./goose-shot examples/cloth/sewn.goose --at f0,f18 --size 330x380 --spp 28 --stills build/panels
./goose-shot examples/cloth/sewn.goose --at f18 --set detail=0 --still build/coarse.png
```

Use [rectangular cloth](simulation.md#draping-a-cloth) for a single sheet
with its built-in pins and simple colliders. The garment solver accepts
your own indexed triangles, seams and physical welds.

For a directional material, [assign warp, weft and shear](weave.md) after binding.

## Cut and join a sleeve

```goose
import shot from "../src";

fn main() {
    var rest = Mesh {};
    var pattern = garment::Pattern {};
    let cut = garment::Sleeve { end:v(0.215,0.19,0.065),gap:0.006 };
    assert(garment::sleeve(rest,pattern,cut));
    let seams = [garment::Seam { pattern.inside[..],pattern.inside_pair[..],0.65,0.08 },
                 garment::Seam { pattern.outside[..],pattern.outside_pair[..],0.65,0.08 }];
    var s = garment::State {};
    assert(garment::bind(s,rest,garment::Settings {},seams,[],pattern.top[..]).status == garment::Status.Ok);
    assert(s.boundaries == 2);

    var detail = Mesh {};
    assert(garment::surface(detail,s));
    subdivide(detail,1);
    var binding = garment::Detail {};
    assert(garment::bind_detail(binding,s,detail).status == garment::Status.Ok);
    let r = garment::solve(s,0.6);
    assert(r.status == garment::Status.Ok && r.max_gap < 0.001);
    var posed = Mesh {};
    assert(garment::drape(posed,s,binding).status == garment::Status.Ok);
    var back = Mesh {};
    assert(garment::unpose(back,s,binding,posed).status == garment::Status.Ok);
    for p,i in back.positions { assert(distance(p,detail.positions[i]) < 0.000001); }
}
```

`sleeve` appends two half tubes between `top` and `end`. The radii are
`upper` and `cuff`. `roll` orients the two seam lines. Each panel has
`rows` cells along the sleeve and `columns` around its half circumference.
The gap tapers to zero at the hoop. Use `sew` as a shortcut for the two
seams and an optional row of fixed pins.

## Bind your own panels

- Supply an indexed triangle mesh with finite positions, nonzero triangle
  areas and consistent winding across each shared edge. Faces meeting at
  a physical particle must form a single connected fan, including after a
  weld. Normals and UVs are optional for the simulation. The render mesh
  retains the input triangles and UV sets, with smooth normals recomputed
  over shared render indices.
- Two different vertex indices remain independent even at identical
  positions. Pass a `Weld` pair to make them share one physical particle.
  Both ends of each pair must agree within `Settings.weld_distance`,
  1 µm by default. Every point in a chain must also be within that
  distance of the lowest-index point.
  `State.indices` maps each original render index to a particle. A static
  pin takes a render index and fixes the corresponding particle.
- Supply each `Seam` as two ordered lists of boundary vertex indices.
  Pair the first points, second points and so on. The lists must have
  equal counts of at least two points. Follow one side along its face
  winding and the opposite side against its winding. Consecutive pairs
  must be boundary edges with rest lengths within the relative
  `mismatch` tolerance, 5% by default.
- Each physical vertex can participate in one stitch. A repeated endpoint,
  an interior edge, a seam across an existing mesh edge or two separated
  fixed pins fails at bind time. Inspect the returned `status`, `seam`,
  `edge`, `vertex` and `face`. A failed bind preserves the active simulation.

## Choose a material and timing

`Fabric.density` is mass per area, 0.24 kg/m² by default. Each incident
triangle contributes one third of its mass to a particle. `stretch` corrects
edge lengths and `bend` resists changes in the distance between opposite
corners of adjacent triangles. These fractions apply per solver pass.
`damping` is in inverse seconds. The defaults use 120 Hz, eight passes
and acceleration of −9.81 m/s² on Y. A seam has its own correction fraction
and `close_time` in seconds. Use a short nonzero closing time for a large
initial gap. Changing resolution, frequency or pass count changes the
effective stiffness.

`step` advances a fixed tick. `solve` samples an absolute time in seconds,
replays on rewind and interpolates adjacent poses for fractional ticks.
Use `reset` to return to rest and rebind for a new pattern or settings.
`surface` writes the coarse render mesh. `bytes` counts persistent solver
arrays, excluding allocator capacity. This basic solve uses structural,
bend and seam constraints. It does not infer a body from a visible prop.

The [regression test](../tests/garment.goose) hangs a 300-particle,
68.4 g sleeve for 240 ticks. From tick 10, after the 80 ms closure, the
largest separation across all 30 stitches was 0.737 mm with strength 0.65.
Peak edge elongation over the full take was 15.45%. The example uses
strength one and a wider initial gap for visibility.

## Round-trip a detailed surface

Bind a separate rest mesh with `bind_detail`. The default `Space.PanelUV`
projects through the first UV set. Keep the simulation and render charts
aligned with separate, non-overlapping islands so touching panels remain
distinguishable. For an unrelated UV layout use `Space.Surface` to search
by rest position. Coincident surfaces are ambiguous in that mode. The
default maximum rest offset is 30 mm.

Each pin stores a triangle, barycentric coordinates and an offset in its
local frame. `drape` carries that offset into the current pose. Sculpt the
result, then call `unpose` with that same pose to transform edited points
back to rest. Rebind the edited rest mesh to keep the changes. `restore`
returns the original detailed mesh exactly. Topology and UV changes require
a new binding. A collapsed source frame reports `BadDetail` with its face.
