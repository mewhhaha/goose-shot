# Hair on a moving character

[Marigold](../examples/rig/locks.goose) turns her head 108° in 0.4 seconds.
Her head stops abruptly, her shoulders finish tilting 50 ms later and her
hair swings across them. The [study](../studies/locks.goose) keeps 48
combed curves attached to her skull. Each drives five copper fibres.

| Before the turn | Just after the stop | Settled |
| --- | --- | --- |
| ![Marigold looks left](gallery/locks-rest.png) | ![The tips swing across the shoulders](gallery/locks-turn.png) | ![Locks hang in front of the shoulder](gallery/locks-settle.png) |

```sh
./goose-shot examples/rig/locks.goose --at f3,f20,f51 --size 376x442 --spp 29 --stills build/locks
./goose-shot examples/rig/locks.goose --at f20 --set camera=1 --set spread=0 --still build/profile.png
./goose-shot examples/rig/locks.goose --set guide=1 --export-vat build/locks.gsvat --vat-substeps 4
```

The [vertex texture bake](vat.md) captures the hair at instance zero.
With one fibre per guide it stores 2,304 vertices at 301 times in
22,271,732 bytes. Omit `--set guide=1` for all 11,520 vertices. Keep
the style, guide order and counts fixed during a bake. Four samples
per film frame include every solver tick. Interpolation between recorded
samples can still cut through an obstacle, so check the playback rate
and clearance in the target engine.

## Attach guides before recording motion

Start with [authored or scattered guides](groom.md) and an evaluated rig
in the same coordinates. Attach in guide order. Each joint binding keeps
the rest root offset and rotates the entire comb, including the disk of
child roots. Bind any moving obstacles before the first key.

```goose
import shot from "../src";

fn main() {
    var s = groom::State {};
    var m = groom::Motion {};
    var d = groom::Driver {};
    var r = rig::Skeleton {};
    let id = rig::joint(r,-1,v(0,0.5,0));
    rig::evaluate(r);
    let path = [v(0,0.62,0),v(0,0.61,-0.1),v(0,0.48,-0.13),v(0,0.37,-0.15)];
    assert(groom::guide(s,path[..],37,v(0,1,0)));
    assert(groom::attach(m,s,r,id));
    m.colliders.push(garment::Collider { id,float3_0,float3_0,0.1,0.22 });
    assert(groom::key(m,r,0));
    r.joints[id].delta.rotation = spin(v(0,1,0),1.2);
    rig::evaluate(r);
    assert(groom::key(m,r,0.25));
    d.dynamics.radius = 0.005;
    let report = groom::seek(s,d,m,0.265);
    assert(report.status == groom::Status.Ok);
    var out = Mesh {};
    assert(groom::fibres(out,s,d,groom::Style { children:6,radius:0.002 }));
}
```

Alternatively use `groom::pin(m,s,scalp,rig::SurfacePin { face,weights })`.
At each key pass the deformed mesh to `groom::key(m,r,scalp,time)`. The
root follows the barycentric point and any offset from it. The first
edge and geometric normal define the tangent frame, so the lengths of
bending or stretching scalp edges do not scale the hair. A pin needs the
same ordered face indices at every key and a nondegenerate face. Use an
empty skeleton for pins alone. Joint and pin bindings can coexist.

Record increasing nonnegative times in seconds. Each key stores a world
pose per joint and per pinned guide, without retaining the scalp mesh.
Between keys the driver interpolates position and takes the shortest
rotation. It holds the first and last poses outside the keyed interval.
Capture intermediate frames on a large turn or a rapidly deforming scalp.
Keep joint order and guide roots fixed throughout the track.

## Shape, volume and contact

- `d.dynamics` uses the gust, wind, gravity, drag, root and bend settings
  from [guide dynamics](groom.md). Leave `sway` zero. `d.volume.carry`
  is the fraction of rigid displacement transported down each guide.
  With carry 1, no acceleration, no spacing and no contacts, the groom
  rotates rigidly. Lower values let the ends trail behind.
- A `garment::Collider` stores a joint index, two local endpoints, a
  radius and a nonnegative friction coefficient. Equal endpoints define
  a ball. Up to 16 moving capsules can accompany the static ground and
  spheres. The driver sweeps predicted knots in each moving body's frame,
  then restricts entire links at the sampled pose and restores their
  lengths. Static contact uses `physics.friction`. Roots must stay
  outside solids by at least `d.dynamics.radius`.
- `d.volume.spacing` in scene units enables repulsion between different
  guides. Zero disables it. A stable sweep along X finds candidate link
  pairs. The closest points on each pair share a correction scaled by
  `strength` in [0,1]. Each pass averages corrections per free knot,
  then restores lengths and obstacle constraints. Use 1–8 passes.
  `budget` bounds all pair tests per step across the passes, including
  rejected candidates. The default is 262,144 and the limit is 16,777,216.
  Check `checked`, `contacts` and `truncated` in the report. Marigold's
  `spread` control adjusts strength, with a default of 0.27 for a 13 mm
  target gap.
- Spacing is a soft target. Dense roots, crossing segments and limited
  passes can leave overlaps. Individual child fibres do not repel one
  another. Fast rotations can miss a contact between ticks and conflicting
  obstacles can leave residual penetration. Inspect `report.penetration`
  for depth into the requested guide margin. Increase tick rate for fast
  motion or adjust the shape layout.
- Call `groom::fibres(mesh,s,d,style)` after a successful seek. Child
  zero follows its guide. The builder checks full segments of every
  child after trimming and frizz, allowing for the maximum tube radius.
  It halves unsafe offsets toward the corresponding untrimmed guide,
  falling back to that guide after six attempts. `d.tightened` counts
  adjusted children. If even a guide lacks space the call fails before
  appending geometry. Reserve a guide radius larger than the fibre radius.

The driver stores completed ticks. A fractional seek predicts from the
last whole tick without overwriting the trajectory. Rewind, edits to
the keyed poses, dynamics or volume settings, switching between drivers
and static `solve` all invalidate stale poses. Seek again after changing
driver settings before building fibres. Reports describe the
requested sample. Iterate at simulation rate to collect peak values.
`RootInside` gives the offending guide. `BadMotion`, `BadSettings` and
`InvalidPose` flag invalid inputs or an unusable result.

## Cost and motion checks

```sh
scripts/build bench/locks.goose build/locks-bench
build/locks-bench --allow-files . --
scripts/build tests/groom_motion.goose
build/groom_motion --allow-files . --
```

One release run on AMD EPYC 9V74, 301 sequential samples at 120 Hz,
11 links per guide, two volume passes, both colliders. Time includes
validation and excludes fibre generation and rendering. `groom::bytes`
counts active arrays for the track, groom and solver, excluding spare
capacity, sort scratch and render meshes. Settling measures time after
the shoulder stop until every free knot stays below 0.03 m/s through
the end of the clip.

| Guides | ms per tick | Bytes | Peak candidate pairs | Settling time |
| ---: | ---: | ---: | ---: | ---: |
| 24 | 0.78 | 50,304 | 14,482 | 0.475 s |
| 48 | 2.13 | 99,528 | 56,866 | 0.483 s |
| 96 | 7.03 | 197,976 | 209,034 | 0.658 s |

In the 48-guide film, measured root drift was zero, maximum relative
length change was 0.00000179 and the largest intrusion into the guide
margin was 0.00025 mm. Across all 76 film frames the closest triangle
of the generated fibres stayed 2.68 mm from the moving shoulder. The
test also compares the positions, normals and UVs of every vertex at a
fractional time after sequential playback and a direct rewind.
