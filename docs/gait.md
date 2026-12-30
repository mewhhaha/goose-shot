# Walk and trot on four planted feet

Build a [quadruped](quad.md), then ask for a pose at any time in seconds.
The rig travels forward along +Z. This four-second example starts at a
walk, accelerates at 1.3 seconds and reaches a trot at 2.55 seconds.
The grade rises 8 cm per horizontal metre along +Z.

```goose
import shot from "../src";

fn main() {
    var s = rig::Skeleton {};
    let shape = quad::dog(0.55);
    let ids, err = quad::build(s,shape);
    assert(err == "");
    var walk = gait::walk(shape);
    var trot = gait::trot(shape);
    walk.slope = float2 { 0,0.08 };
    trot.slope = walk.slope;

    for frame in 241 {
        let t: f32 = frame/60.0;
        let r = gait::transition(s,ids,shape,t,walk,trot,1.3,1.25);
        assert(r.message == "" && !r.limited);
        if frame%60 == 0 {
            print(t," s, ",r.travel," m, ForeL planted ",r.feet[0].planted);
        }
    }
}
```

Save as `build/steps.goose` and run the following from the checkout.

```sh
./scripts/build build/steps.goose build/steps
build/steps
./goose-shot catalog gait::Motion
```

For steady motion call `gait::pose(s,ids,shape,t,walk)` or pass `trot`.
In a film call the solver once per pose before building nodes or attaching
a skin. The call replaces the animal's joint deltas and refreshes the
world poses of any added sockets. Apply extra gestures afterward. You can
seek backward, skip frames or reload the rig without warming it up.

## Choose a rhythm

A stride covers two alternating steps, from one paw's touchdown to its
next touchdown. The walk lands HindL, ForeL, HindR, ForeR, with two or
three feet supporting the animal. The trot alternates the ForeL–HindR
and ForeR–HindL pairs, briefly lifting all four feet. The presets vary
the rhythm and reach with the size and proportions of the cat, dog and
horse rigs. Adjust these starting values to suit the character.

| Motion field | Meaning |
| --- | --- |
| `stride` | Positive horizontal distance in metres per cycle |
| `period` | Positive seconds per cycle. Steady speed equals stride divided by period |
| `duty` | Fraction of the cycle on the ground, strictly between 0 and 1 |
| `phases` | Touchdown offsets in cycles from 0 inclusive to 1 exclusive, in **ForeL, ForeR, HindL, HindR** order |
| `lift` | Positive sole clearance in metres at mid-swing, measured perpendicular to the ground |
| `slope` | Ground rise per horizontal metre along X and Z, through `shape.origin` |

For a different four-beat order, set `walk.phases = [0.09,0.59,0.34,0.84]`.
For a slower stride, lengthen `period`. If a planted foot misses the floor,
shorten `stride` or move the body closer to the ground. On steady, level
ground a stance spans half of `stride*duty` ahead of the neutral foot
and the same distance behind. Check that the joints can reach both ends.

## Check the contacts

`Report.feet` follows the same order as `phases`. Each foot's `phase`
starts at zero on touchdown. `planted` is true until lift-off at the
duty fraction. `ground` is the world point on the plane. `target` and
`rotation` describe the requested paw or hoof pivot. To measure actual
contact, transform the local sole offset `v(0,-leg.sole,0)` by the foot's
world pose. The result should stay fixed at `ground` throughout stance.

A nonempty `message` signals an invalid request and leaves the rig alone.
An unreachable goal produces the closest permitted pose and sets `limited`.
Read `residual` in metres on the individual foot or on the report for the
largest miss. The `load` weight rises and falls during support. It drives
pelvic sway, spine roll and shoulder motion. The blades glide toward the
next step while the neck and tail lag the body. These are animation
controls. They do not calculate forces, dynamic balance or collisions.

## Change pace without sliding

Use the same transition call throughout the clip. The two motions must
share a ground plane. The solver integrates speed and cadence separately,
then centers each anchor on the distance traveled between its own touchdown
and lift-off. A foot can anticipate the transition if its next stance spans
the tempo change. An extremely short transition can reverse the order of
events on a leg. Increase its duration if the solver reports this.

Track the camera with `r.travel` along +Z and `r.travel*walk.slope.y` along
+Y. `r.speed` is horizontal metres per second, `r.cycle` counts elapsed
strides and `r.blend` increases from 0 to 1 during a transition. Time must
be nonnegative. Keep long journeys near the origin to preserve float
precision. A single seek is limited to 65,536 cycles. The ground is one
plane, so this model does not detect stairs or sample terrain meshes.
