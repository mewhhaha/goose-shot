# Chip a corner off a bonded prop

[Jade](../examples/jade.goose) has two versions of the same stone. The
default animation gives all 26 fragments velocities and spins. In impact
mode they start at rest with 108 shared faces. A tap leaves every bond
intact. A harder blow to the lower front corner breaks nine faces and
releases piece 14. Gold flecks originate at the broken faces.

| Tap | Corner breaking free |
| --- | --- |
| ![Jade remains intact after a tap](gallery/jade-tap.png) | ![A glancing strike chips the corner](gallery/jade-chip.png) |
| **Impact at frame 51** | **Scripted burst at frame 51** |
| ![Only one fragment separates](gallery/jade-release.png) | ![The same 26 pieces fly apart](gallery/jade-burst.png) |

```sh
./goose-shot jade --set impact=1 --at f24,f35,f51 --size 432x304 --spp 28 --bounces 2 --stills build/impact
./goose-shot jade --set impact=1 --set strength=2 --at f51 --still build/tough.png
./goose-shot jade --set impact=1 --set power=0.25 --at f51 --still build/light.png
./goose-shot jade --at f51 --still build/burst.png
```

The [study](../studies/jade_impact.goose) applies impulses at 0.05 and
0.2 simulation seconds. The film maps 60 display frames onto 0.56 seconds
of simulation with easing. It keeps gravity and planes off so the stone
floats. Each shard uses an inscribed sphere as a collision proxy. Sharp
corners can pass through each other before the proxies touch. Boxes work
well for rectangular pieces.

## Build the connections

Call `fracture::bonds` after [cutting the block](fracture.md). The function
appends one fixed connection per internal polygon, in stable site order.
It measures polygon area and centroid from the double-precision clipping
data. Both local anchor offsets point to that same centroid. Set each
body's position to the piece center and rotate the entire assembly
consistently if placing it in a different frame.

```goose
import shot from "../src";

fn main() {
    var stone = fracture::Block {};
    let sites = [v(-1.5,0,0),v(-0.5,0,0),v(0.5,0,0),v(1.5,0,0)];
    assert(fracture::voronoi(stone,v(4,1,1),sites) == "");
    var bonds: rigid::Bond[>..] = [];
    assert(fracture::bonds(bonds,stone,0.6));
    var bodies: rigid::Body[>..] = [];
    for p in stone.pieces {
        bodies.push(rigid::Body { shape:rigid::Shape.Box { rgb(0.5) },
                                 position:p.center,mass:p.volume });
    }
    var cfg = rigid::Config { gravity:float3_0,planes:[],iterations:48 };
    cfg.impacts.push(rigid::Impact { 0.1,0,v(-0.1,0,0) });
    cfg.impacts.push(rigid::Impact { 0.2,0,v(-1,0,0) });
    var s = rigid::State {};
    var events: rigid::Break[>..] = [];
    assert(rigid::solve(s,bodies[..],cfg,0.15,[],bonds[..]));
    assert(s.visible == 0);
    assert(rigid::solve(s,bodies[..],cfg,0.3,[],bonds[..]));
    rigid::drain(events,s);
    assert(events.len == 1 && events[0].a == 0 && events[0].b == 1);
    assert(rigid::broken(s,0) && !rigid::broken(s,1));
    rigid::drain(events,s);
    assert(events.len == 0);
}
```

The fourth argument to `fracture::bonds` is the index of the first
piece in a larger body array. It defaults to zero. For example, put a
projectile at index 0 and use `first = 1` for the stone. The event's
piece IDs remain relative to that stone. Use `s.bonds[event.bond]` to
look up the two global body indices. Never change piece order between
frames. The fifth argument to `rigid::solve` is still available for
[permanent joints](joints.md) on other pairs.

## Tune the hit

`strength` is positive impulse per unit area. In metres and kilograms
the unit is N·s/m². Change a single bond's strength to score a fault.
A shared area A gets a capacity of `strength × A`. The trial solve
measures the impulse J and angular impulse L needed to keep the two
anchors together. For an equivalent disk radius R = √(A/π), the load
is √(|J|² + |L|²/R²). A face releases when load exceeds capacity by
more than one part per million to allow for floating-point roundoff. A
pure twist can therefore break a face. In the four-brick test the
harder strike demands 0.75, 0.5 and 0.25 N·s. Only the first face
exceeds its 0.6 N·s limit.

- Both timed [impulses and contact responses](rigid.md) contribute to
  load. The solver suppresses contact on an intact pair. It discards
  trial velocity changes whenever a face fails and resolves the same
  substep with the newly exposed contacts enabled. Other faces can
  then overload. Each retry removes at least one bond.
- A cycle of fixed joints can support the same load in several ways.
  The solver redistributes the net impulse and torque on each piece
  using area-weighted least squares. This keeps small cut slivers
  from taking a large share just because of row order. It uses up to
  192 preconditioned conjugate-gradient iterations. If an ill-conditioned
  assembly fails to converge, `s.fallback` flags use of the original
  trial reactions. The solver skips this step on trees and chains,
  where the face reactions are unique.
- This is a brittle impulse model. Slow forces do not accumulate fatigue.
  An impact spread over more substeps can change peak load. Tune
  `hz`, `max_substeps`, `iterations` and collider sizes before choosing
  final strengths. The split position correction never counts as load.
  Each unbroken connection costs six constraint rows. After a successful
  step `s.loads[i].peak` holds the highest demand seen in the simulated
  ticks, including any tick used for interpolation.
- Coincident permanent joints and duplicate bonds on a pair are invalid.
  At least one body per bond must be dynamic. A change to the bond list
  or other inputs starts a fresh trajectory.

## Spawn secondary effects

For gameplay call `rigid::drain(events,s)` after a successful seek. It
replaces the output with newly visible events. Repeated reads at the
same time produce no duplicates. Rewinding behind a release lets the
next crossing emit it again. A new state starts with the entire history
up to the requested sample. To render an arbitrary frame, iterate
`s.history[..s.visible]` without consuming events and use their ages to
rebuild particles. The solver may already have computed a later break
in the same tick, so use the visible prefix or `rigid::broken` for
subframe queries.

Each event stores its simulation time at the end of the failing substep,
bond index, piece IDs, world centroid, trial impulse on A, angular impulse
about the centroid, load and limit. The trial reaction tells you how
hard the bond was loaded. Applying it again to the bodies would inject
momentum.

```sh
scripts/build tests/fracture_bonds.goose
build/fracture_bonds --allow-files . --
```

The tests cover an oblique hexagonal cut, a tap and hard strike, a
returning brick contacting its old neighbour, a separate projectile,
pure twist and the full Jade prop. In the Jade run, summed linear and
angular momenta differed from the applied impulses by 3.13×10⁻⁷ N·s
and 1.51×10⁻⁶ N·m·s respectively. A direct seek reproduced every
break and body pose exactly.
