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

For running, use [a gallop on either lead](gallop.md). For steady motion call `gait::pose(s,ids,shape,t,walk)` or pass `trot`.
In a film call the solver once per pose before building nodes or attaching
a skin. The call replaces the animal's joint deltas and refreshes the
world poses of any added sockets. Apply extra gestures afterward. You can
seek backward, skip frames or reload the rig without warming it up.

## Choose a rhythm

A stride covers two alternating steps, from one paw's touchdown to its
next touchdown. The walk lands HindL, ForeL, HindR, ForeR, with two or
three feet supporting the animal. The trot alternates the ForeL–HindR
and ForeR–HindL pairs, briefly lifting all four feet. Shoulder height and
the [movement profile](quad.md#choose-a-paw-profile) set the starting
rhythm and reach. You can edit either motion to suit the character.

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
duty fraction. `target` and `rotation` describe the requested paw or
hoof pivot. To check a foot `f`, transform `v(0,-leg.sole,f.toe)` by
the foot joint's world pose. The result should stay fixed at `f.ground`
throughout stance, including after an impact.

`Foot.toe` is a forward distance in metres. Its default of zero tracks
the centre of the sole. With [hoof breakover](gallop.md#roll-a-hoof-onto-its-toe)
enabled, `ground` tracks the front edge instead. The heel can lift
while the toe still supports the horse. During a gallop swing, `ground`
is the vertical projection of that same landmark onto the floor.

A nonempty `message` signals an invalid request and leaves the rig alone.
An unreachable goal produces the closest permitted pose and sets `limited`.
Read `residual` in metres on the individual foot or on the report for the
largest miss. The `load` weight rises and falls during support. It drives
pelvic sway, spine roll and shoulder motion. The blades glide toward the
next step while the neck and tail lag the body. These are animation
controls. They do not calculate forces, dynamic balance or collisions.

A horse can yield at the carpus or hock while its foot stays planted.
`Foot.cushion` controls this bend into and out of stance. It ranges from
0 to 1 and defaults to zero. `Foot.fold` controls the bend in recovery
and is always zero in stance. Both are animation weights. The walk,
trot and pawed gallops leave `cushion` at zero.

Use `gait::fit_coupling(leg,requested)` when generating a profile for
different rigs. It clips a finite ratio to the range allowed by that
leg. A negative request can produce extension only if `min_ankle` is
negative. The reserved value `gait::AUTO_COUPLING` passes through
unchanged and selects the usual fold and cushion curves.

To override the ratio, set `pose.feet[i].coupling` and use the same
value to place the foot with `quad::plant_coupled`. An explicit IK
call rejects incompatible values. Before applying an impact,
`gait::absorb` checks the actual elbow and wrist or stifle and hock
against the report, even when the tip lands at the expected point.

A dog sets this ratio in the walk and trot, and on its front legs in the
gallop. In a walk or trot the bone from wrist to ball slopes forward about
40–50° from vertical under load. At a gallop the forearm slopes down and
the paw reaches forward, about 76° from vertical at touchdown. The wrist
then sinks to bring that angle close to 81° before it rises for push-off. During
[the reach](gallop.md#dog), the first paw opens while the second still
hangs from its wrist. Follow each wrist through to the toes to see the bend.

The cat's gallop already sets this ratio on every foot. Its wrist folds
back past the forearm in recovery and its hock sinks under load. Read
the reported value before replacing it.

If you move a shoulder after sampling a [gallop](gallop.md), use the
same coupling when placing the foot again. For leg index `i` and
its reported foot `f`, read `gait::swing_leg(shape,i,f).ratio` and pass
it as the last argument to
`quad::plant_coupled(s,ids,shape,i,f.target,f.rotation,ratio)`.
That ratio only applies to this pose. The horse can fold its carpus up
to twice as far as its elbow and the hock up to 1.10 times as far as
the stifle, subject to each leg’s angle limits. The older `gait::recovery`
helper applies only the swing fold within the standing wrist range.
[Impact recovery](#absorb-a-timed-impact) already uses the matching
coupling on all four legs.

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

## Absorb a timed impact

After each fresh `gait::pose`, `gait::transition` or `gait::run`, call `gait::absorb`
once. This example compares two strengths during the same change of pace.
An 80% downward hit arrives at 1.5 seconds. At 1.6 seconds both dogs
are resisting it.

```goose
import shot from "../src";

fn main() {
    var s = rig::Skeleton {};
    let shape = quad::dog();
    let ids, err = quad::build(s,shape);
    assert(err == "");
    for strength in [0.4 as f32,1.8] {
        let t: f32 = 1.6;
        let gait_pose = gait::transition(s,ids,shape,t,gait::walk(shape),gait::trot(shape),1.3,1.25);
        let effort = gait::Effort { strength:strength,brace:0.4,impact:0.8,hit_time:1.5 };
        let hit = gait::absorb(s,ids,shape,gait_pose,t,effort);
        assert(hit.message == "");
        print(100*strength,"% strength, ",hit.angle," rad, ",100*hit.activation,
              "% effort, ",hit.residual," m foot error");
    }
}
```

Set `strength` from 0.2 to 2 for 20% to 200% of the reference strength.
Increasing `brace` from 0 to 1 raises stiffness, damping and available
torque. Set `impact` from −1 to 1. Positive values press down and negative
values lift the shoulders. The default zero leaves the gait unchanged.
At `hit_time` in seconds, angular velocity and muscle effort change
immediately. The pose starts changing after that instant.

The [hinge motor](body.md#tune-the-motor) pitches the spine about local
+X, lowers or raises the shoulder girdle and lets the neck compensate.
Its stops are −0.15 and 0.22 rad. The motor starts at rest at the hit and
runs for up to 60 seconds. Read `motor.velocity` in rad/s, `motor.torque`
and `capacity` in N m, and `motor.inertia` in kg m². `activation` gives
the fraction of available torque in use. `saturated` means the requested
effort exceeded the cap.

For an animal of shoulder height h in metres and mass m in kg, the signed
vertical `impulse` in N s equals `0.11*m*sqrt(9.81*h)*impact`. A fixed
horizontal lever of half the trunk length gives `moment`, the angular
impulse in N m s. Set `mass` in kg or leave it at zero to use a rough
size estimate of `200*h³` for feline motion, `120*h³` for canine motion
or `160*h³` for hooves. Doubling the mass doubles the impulse, inertia
and torque scale together. These are animation controls for a single impulse.

The solver pins all four original foot targets again. On a planted canine
foreleg, the wrist stops yielding when its height above the ball reaches
16% of the last link's length. A lower starting pose can lift freely.
If a joint reaches a stop or a leg runs out of reach, `gain` gives the
accepted fraction of the motor angle. `angle`
is the applied pitch in radians. `limited` flags a joint stop or reduced
gain. Inspect `feet[i].residual` and the largest `residual` in metres.
Start from a reachable gait and pass the report for that same pose.
On failure a nonempty `message` explains what went wrong and leaves the
input rig unchanged.
