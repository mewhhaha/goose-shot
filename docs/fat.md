# Paint a moving fat layer

The [upper arm study](../examples/rig/padding.goose) drives two characters
from the same skeleton, muscle samples and posed support surface. The upper
arm has 16 mm of padding in the middle, the lower one 6 mm. Both maps
taper to 2 mm at firmly attached landmarks. Blue marks the thinnest areas
and gold marks 16 mm. The strap limits the current depth to 5 mm.

| Before tightening | Under the strap |
| --- | --- |
| ![Two painted arm profiles](gallery/fat-loose.png) | ![Compressed profiles](gallery/fat-strap.png) |

```sh
./goose-shot examples/rig/padding.goose --at f38 --set strap=0 --size 420x360 --spp 28 --still build/loose.png
./goose-shot examples/rig/padding.goose --at f62 --size 420x360 --spp 28 --still build/strap.png
./goose-shot examples/rig/padding.goose --at f0,f38,f62,f120 --set map=0 --set effort=0 --stills build/passive
```

Set `map=0` for uniform shading or `effort=0` for passive muscles. The
thickness map stays the same when effort changes.

## Author a layer

1. Pose the skeleton and evaluate any [muscles](muscle.md). The example
   uses `arm::envelope` to fit a smooth, open support tube to the upper
   bone and the two muscle profiles. You can also supply your own animated
   mesh with positions, outward normals, UVs and a fixed triangle layout.
2. Call `fat::bind` once. Supply one uniform `Region`, one per vertex or a
   palette and a painted blend per vertex. A `Paint` stores the first and
   second region indices and a 0–1 blend. Paint the same values on both
   sides of a smooth UV seam.
3. Call `step` with the already posed support once per fixed tick. The
   output is in the same model space. Applying the joint transforms again
   would double the motion. Use `surface` to recover an editable mesh.
4. Use `inspect` with the maximum thickness in metres to draw a false-colour
   view. Its last argument selects rest thickness when true. The default
   view shows the current compressed thickness.

```goose
import shot from "../src";

fn move_panel(mesh: Mesh&, limits: f32[>..]&, tick: i64, hz: i64) -> bool {
    plane(mesh,0.4,0.18);
    let time: f32 = tick*1.0/hz;
    for &p in mesh.positions { p.x += min(0.2,time*0.2); }
    if time > 1.4 && time < 2 { limits.resize(4,0.008); }
    true
}

fn main() {
    var rest = Mesh {};
    plane(rest,0.4,0.18);
    var s = fat::State {};
    let firm = fat::Region { thickness:0.012,attachment:1 };
    let soft = fat::Region { thickness:0.018,attachment:0.12,damping:14 };
    let a = fat::Paint { 0,1,1 };
    let b = fat::Paint { 0,1,0 };
    assert(fat::bind(s,rest,[firm,soft],[a,b,a,b]).status == fat::Status.Ok);
    assert(fat::seek(s,192,0,move_panel).status == fat::Status.Ok);
    var output = Mesh {};
    assert(fat::surface(output,s));
    assert(s.current[0].depth <= 0.008);
}
```

## Control motion and contact

| Region field | Effect |
| --- | --- |
| `thickness` | Rest offset in metres. Zero reproduces the posed support position and normal exactly. |
| `attachment` | 0–1. Higher values raise spring stiffness and reduce inertia. One follows the landmark exactly unless compressed. |
| `compression` | Fraction of rest thickness that can be squeezed away, between zero and one. |
| `damping` | Nonnegative spring damping in inverse seconds. Raise it to reduce oscillation. |

Each point tracks a damped spring relative to the moving support. Changes
in support velocity drive the lag. A backward Euler update keeps the
spring stable, then bounds tangential travel and normal compression.
This model provides secondary motion for artwork. It does not solve
internal pressure transfer between neighbouring points.

A clearance array sets an upper bound per vertex along the current support
normal. Pass an empty array for free motion. `fat::strap` builds an array
from material coordinates, centre, half width, feather, tight clearance
and loose clearance. The final two values are in metres. Set the tight
clearance no lower than `thickness * (1 - compression)`. An impossible
contact reports `Crushed` with the vertex and tick. A failed step keeps
the last accepted surface.

Work near the model origin and use an instance transform for large world
translations. If rounding erases the offset or changes its normal depth
by more than 1 µm or 0.001% of the rest thickness, whichever is larger,
the step reports `BadMotion` and keeps the previous surface.

## Check motion and folds

The default rate is 120 Hz. `seek` asks the supplied function to build a
posed support and optional limits for each tick needed. It caches the last
accepted tick and replays from zero for a backward seek or a new revision
number. Increment the revision when editing motion. For a live source use
`reset` at tick zero followed by `step`. Rebind after changing maps, rate
or topology.

`Folded` reports a reversed offset edge or triangle. With the default
`Settings.crossings=true`, spatial indices also test the segments from
support to offset vertices against both surfaces. A `Crossing` report
includes the source vertex and intercepted face. Reduce thickness around
the fold, refine its geometry or adjust the support. These segment tests
can miss a triangle crossing between vertices. Turn them off only when a
preview can use local fold checks alone. `fat::bytes` counts persistent
array payloads, excluding capacity and temporary spatial indices.

The [regression test](../tests/fat.goose) moves an 18 mm layer at 0.2 m/s
for one second and stops it instantly. At 120 Hz the region with attachment
0.12 and damping 14 displaced 5.10 mm after the stop. With attachment 0.97
and damping 32 the peak was 0.020 mm. The soft region stayed below 0.1 mm
after 61 ticks, about 0.51 s. A separate strap check squeezes 12 mm to
6 mm, rejects an impossible 1 mm clearance and verifies recovery to within
0.001 mm after release. Both tests run with goose-to-wasm and wtime.

For the next layer see [sliding skin and pose correctives](skin.md).
