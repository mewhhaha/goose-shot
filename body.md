# Build and drive a body

`body::build` constructs a [rig::Skeleton](rigging.md) with named joint
indices. Use `body::reach` to place a foot or hand. Use `body::drive` when
you want a load or an impact to change how a joint follows a target.

Watch the [Catch study](catch.md) to see elbow torque drive a weighted
forearm and both upper-arm muscles.

## Try a loaded elbow

Save this program as `build/lift.goose` in the checkout. It plants one
foot on a bent leg, raises the right hand against gravity, then knocks
the forearm back. The final sample prints the angle in radians, effort
as a fraction of maximum torque and foot error in metres.

```goose
import shot from "../src";

fn main() {
    var s = rig::Skeleton {};
    let ids, err = body::build(s,body::adult(1.75));
    assert(err == "");
    s.joints[ids.pelvis].delta.translation = v(0,-0.05,0);
    let ankle = v(0.09625,0.07,0.12);
    let foot = body::reach(s,ids.foot_r,ankle,ankle+v(0,0,1));
    assert(foot.message == "" && !foot.limited);

    let motor = body::Motor { load:0.5,lever:0.2,strength:2.4,min_angle:0,max_angle:2.5 };
    let lift = [Key<f32> { 0,0 },Key<f32> { 0.6,1.3 }];
    let strikes = [body::Impact { 1,-0.08 }];
    let arm = body::drive(s,ids.elbow_r,v(-1,0,0),motor,1.05,lift,strikes);
    assert(arm.message == "");
    print(arm.angle," rad, effort ",arm.activation,", foot error ",foot.residual," m");
}
```

```sh
./scripts/build build/lift.goose build/lift
build/lift
./goose-shot catalog body::Motor
```

Change `strength` to `0.3` and compare the hold at 3 seconds. With the
same target and load, the weaker motor cannot supply the roughly
0.95 N m needed near the target angle. To measure a response without
changing a skeleton, call `body::sample(motor,time,lift,strikes)`.

## Choose proportions

Distances are in metres, +Y is up and +Z is forward. `body::adult(height,
origin)` returns an editable `body::Shape` with approximate proportions.
The default height is 1.75 m. The floor point between the heels defaults
to the origin. The straight legs put the ankles at 4% of standing height,
leaving room for a foot mesh. The head joint is near the base of the
skull. Use `rig::place` for rigid parts. For a modeled surface, call
[`weights::biped(binding,actor,ids,mesh)`](body_weights.md) in the rest
pose for editable starting weights, then [attach the mesh](rigging.md#animate-weighted-surfaces-and-rigid-props).

| Shape field | Placement |
| --- | --- |
| `pelvis` | Absolute root position |
| `width` | Half the hip separation, with the right hip at +X |
| `thigh`, `shin` | Hip to knee and knee to ankle lengths |
| `chest`, `tail` | Offsets from the pelvis |
| `head`, `shoulder` | Offsets from the chest. The right shoulder's X is mirrored on the left |
| `upper`, `forearm` | Shoulder to elbow and elbow to wrist lengths |
| `arm_spread` | Outward bind rotation of each shoulder, in radians from 0 to π/2 |
| `jaw` | Offset from the head |

Use `body::Shape { arm_spread:0.93 }` for an A-pose with room for sleeves
or `1.57079633` for a T-pose. The left arm rotates toward −X, the right
toward +X. Joint deltas are relative to these rest rotations. A world-space
hand goal still uses the same coordinates. The default is arms down.

`body::build(s)` creates 17 joints. Its root starts below the height for
straight legs, ready for a crouched stance. Use `body::names()` for this
layout. [Postmark](postmark.md) adds eight joints for clothing and three
for the tail, giving the exported character 28 joints.

A custom shape can omit the jaw or tail with `has_jaw` and `has_tail`.
Both default to false for an adult. Use `body::labels(shape)` for the
matching export order. Missing indices are -1. Use the returned `ids`
after every build because limb indices shift when optional joints are
omitted. The hands are `grip` on the left and `paw` on the right. Invalid
dimensions return an error and preserve the previous skeleton.

## Pin a foot or reach for an object

Apply the root pose and [actions](actions.md) first. Pass the ankle or
wrist joint, goal, pole point, optional orientation and optional
`body::Flex` to `body::reach`. All three spatial inputs use the skeleton's
world frame. Undo any external instance transform before solving. For
a stance, keep the same ankle point and orientation throughout contact.
Offset the goal from the floor by the distance from the sole to the ankle.

The analytic solver uses two rigid links along local −Y. It chooses the
bend plane from the pole and sets a single-axis hinge. Point the pole
forward for a knee or backward for an elbow. Flexion is zero when straight.
The default range is 0 to 2.55 radians about local +X. Use
`body::Flex { 0.05,2.4,true }` for a 0.05 to 2.4 radian hinge about −X.
The range must lie within 0 to π. The hand or foot is oriented independently,
defaulting to identity. Avoid a pole on the goal axis or a goal exactly at
the hip or shoulder. A deterministic fallback resolves these ambiguous
planes but cannot infer a preferred bend.

A nonempty `message` reports invalid input. An unreachable goal still
produces a pose at the nearest allowed radius. Check `residual` in metres
and `flex` in radians. `limited` flags a residual above 0.001% of the total
link length. Move the pelvis or shorten the stride if a foot slips.
Use [general IK](rigging.md) for arbitrary bind axes and longer chains.

## Limit a shoulder in its bind frame

Use `body::constrain` after posing or retargeting a ball joint and before
attaching meshes or reading sockets. This 1.75 m biped starts in an A-pose.
Its right shoulder swings 1.8 radians from that pose and twists 1 radian
around the upper arm. The example caps those angles at 1.55 and 0.8.
Choose limits for your character and action.

```goose
import shot from "../src";

fn main() {
    var s = rig::Skeleton {};
    var shape = body::adult(1.75);
    shape.arm_spread = 0.96;
    let ids, err = body::build(s,shape);
    assert(err == "");

    let swing = spin(v(0,0,1),1.8);
    let twist = spin(v(0,-1,0),1.0);
    s.joints[ids.shoulder_r].delta.rotation = mul(swing,twist);
    let limits = body::Cone { max_swing:1.55,min_twist:-0.8,max_twist:0.8 };
    let arm = body::constrain(s,ids.shoulder_r,limits);
    assert(arm.message == "" && arm.swing_limited && arm.twist_limited);
    print(arm.swing," rad swing, ",arm.twist," rad twist");
}
```

`axis` is a nonzero direction in the joint's local frame. It defaults to
−Y, along the measured biped's limbs. The cone limits the angle between
this axis at rest and its posed direction. `max_swing` ranges from 0 to π.
Twist follows the right-hand rule about the same axis. Reversing the axis
reverses the twist sign. Set `min_twist` and `max_twist` in ascending order
within −π to π. Equal endpoints lock twist. `body::Cone {}` allows all
rotations.

The result reports the applied angles. `limited` means the swing or twist
changed. The nearest twist endpoint is measured around the circle, with
ties going to the lower endpoint. When the axis points backward within
float precision, twist is ambiguous. The solver sets `singular` and uses
the permitted twist closest to zero. This preserves the orientation if
a full swing is legal.

A successful call preserves local translations and updates all world
poses and skin transforms. If a hand or foot was planted, measure its
distance from the goal again because the cap can move it. A nonempty
`message` indicates invalid input and leaves the skeleton unchanged.

## Tune the motor

Each motor models a single rotary degree of freedom about a fixed pivot.
Its angular position starts at the first key clamped to the stops, with
zero initial velocity. Supply targets as ordered `Key<f32>` values in
radians. The motor applies a proportional spring and active damping. For
angle θ and angular speed ω the model uses

- effective inertia `I = inertia + load × lever²` in kg m²
- requested torque `stiffness × (target − θ) − damping × ω`
- muscle torque clamped to `[−strength, strength]` in N m
- external torque `−load × gravity × lever × sin(θ + offset) − friction × ω`
- angular acceleration equal to total torque divided by `I`

`inertia` is the unloaded limb's positive moment of inertia. `load` is a
point mass in kg and `lever` its radius in m. `offset` is the angle from
downward vertical when the hinge is at zero. Set `gravity` to zero for a
horizontal swing. Stiffness is in N m/rad. Both active damping and passive
friction are in N m s/rad. Passive friction can settle an overloaded
joint after the active motor saturates. Strength zero disables active
torque. The stops discard outward velocity. Check `stopped` for contact
and `saturated` when the requested torque exceeds available strength.

`body::Impact { seconds, angular_impulse }` adds a signed velocity change
of `angular_impulse / I` at that exact time. Units are N m s. For a linear
impulse in N s, `body::hit(time,axis,arm,impulse)` projects
`arm × impulse` onto the normalized hinge axis. The arm is the vector
from hinge to contact in metres. Express all vectors in one frame.
Simultaneous hits combine before applying a stop. Positive torque flexes
a positive hinge. For a [muscle surface](muscle.md) use the sign of
`torque` to choose flexor or extensor and `activation` for the fraction of
strength in use, zero when disabled.

The solver replays from time zero at 240 Hz and splits steps at events,
keys and the requested time. It integrates the spring, damping and drag
implicitly and gravity explicitly. Sample in any order, including for
motion blur. `drive` replaces one local rotation relative to bind. A later
reach on that limb overwrites its hinge. Motors are independent and
assume a fixed vertical plane. They do not model collisions, whole-body
balance, or forces transferred between joints.

For bounded work use 0 to 60 seconds, 1 to 1024 strictly increasing
target times and at most 256 impacts in time order. Angles and offsets
are limited to one turn either way and stops to ±π. Parameters must be
finite. The solver rejects loads with `load × gravity × lever / I` above
14,400 s⁻² and unrepresentable inertia, gravity torque or angular speed.
Check `message` before using a sample. An invalid drive preserves the pose.

## Keep a hand clear of an obstacle

A motor stop limits the angle at a joint. It cannot see another part of
the body. After posing the arm, use `body::avoid` to turn a single joint
far enough to clear a fixed sphere. Place small spherical probes on the
palm and fingertips. Supply all centres in world coordinates and all
radii in metres. A zero radius represents a point.

```goose
import shot from "../src";

fn main() {
    var s = rig::Skeleton {};
    let ids, err = body::build(s,body::adult());
    assert(err == "");
    let hand = s.joints[ids.paw].world.translation;
    let palm = body::Ball { hand,0.06 };
    let thumb = body::Ball { hand+v(-0.05,0.02,0),0.025 };
    let obstacle = body::Ball { hand+v(0,0,0.03),0.11 };
    let result = body::avoid(s,ids.shoulder_r,v(0,0,1),0.8,[palm,thumb],obstacle);
    assert(result.message == "" && !result.limited);
    print("Shoulder correction in radians ",result.angle);
}
```

The axis is a nonzero world direction. Its length is ignored. The turn
is positive by the right-hand rule. Reverse the axis to turn the other
way. Supply a finite, nonnegative maximum in radians. A larger allowance
than one revolution adds no new poses. For each probe the solver computes
the open angle ranges of overlap, then takes the earliest angle outside
their union. A single tangent angle can be the only feasible solution.

A successful turn updates just the selected joint's local rotation and
refreshes world poses. An already clear rig returns zero. If no turn in
range works, `limited` is true. Invalid inputs return a nonempty `message`.
All three cases leave the original rig untouched. Allow a few units of
single-precision rounding at contact, capped at 0.001% of the combined
radius. Add clearance to a radius if a visible gap is important.

Recompute probe centres from the current pose before each call. Every
probe must turn rigidly with the joint. The obstacle must remain fixed
during the correction. This checks the final pose against sphere proxies.
It does not check the swept path, drive a collision response, or preserve
a previous hand goal. Recheck any other constraints after the turn.
