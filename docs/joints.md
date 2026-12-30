# Joints and ragdolls

[Brass on blue](../examples/rig/stunt.goose) strikes a door near its
handle. A chain drops from horizontal, with seven ball joints and a brass
weight fixed to its last link. A second strike sends the door back to its
opposite stop. Use the same setup with `dummy=1` to drop the stunt double
and hand it back to animation.

| Before release | First swing |
| --- | --- |
| ![Door beside a horizontal chain](gallery/stunt-0.png) | ![Door swung back and chain falling](gallery/stunt-12.png) |

```sh
film=examples/rig/stunt.goose
./goose-shot "$film" --at f0,f12,f18,f33,f56 --size 480x320 --spp 24 --stills build/gate
./goose-shot "$film" --set dummy=1 --at f15,f28,f56,f84 --size 480x320 --spp 24 --stills build/double
```

## Place a hinge

Keep [rigid body](rigid.md) poses and impulses in world space. Pass the
same array of joints to `rigid::solve` for every sample. Rewinding or
changing any joint, including the collision policy, rebuilds the state.
This short example pushes the right edge of a panel away from the viewer.

```goose
import shot from "../src";

fn main() {
    var state = rigid::State {};
    let pivot = v(0,0.93,0);
    let bodies = [
        rigid::Body { shape:rigid::Shape.Box { v(0.044,0.93,0.044) },position:pivot,mass:0 },
        rigid::Body { shape:rigid::Shape.Box { v(0.42,0.82,0.037) },position:pivot+v(0.46,0,0),mass:1.6 }
    ];
    let hinge,ok = rigid::connect(bodies,rigid::Kind.Hinge,0,1,pivot,v(0,1,0),-0.1,1.21,0.65);
    assert(ok);
    let config = rigid::Config { iterations:32,position_iterations:26,
        impacts:[rigid::Impact { 0.15,1,v(0.23,0.15,-3.3),v(0.36,0.24,0) }] };
    assert(rigid::solve(state,bodies,config,0.5,[hinge]));
    let e = rigid::measure(state,0);
    print("open ",e.angle," radians, pivot separation ",e.gap," metres");
}
```

`connect` converts the world pivot and axis into two local frames at
release. You can also construct a `rigid::Joint` directly. Supply two
distinct body indices `a` and `b`, at least one dynamic. Each
`rigid::Anchor` has an `offset` in metres from the body's centre and a
unit quaternion `frame` in that body's local coordinates. Make the two
points coincide initially. Create an immovable post by giving it zero mass.

| Kind | Rotation | Optional controls |
| --- | --- | --- |
| `Ball` | All three angular axes free | Damping on all three |
| `Hinge` | Only +Z of the anchor frame free | Signed `lower` and `upper` stops, damping about +Z |
| `Fixed` | Align the two frames | No free axes |

Hinge angles measure B relative to A, using the right hand rule. Limits
use radians in [−π, π]. The full interval means free rotation, equal
endpoints lock an angle. A hinge does not count complete turns. A half
turn that points one axis directly away from the other has no unique
twist, so the solver uses zero in this singular case. Damping is an
exponential decay rate in inverse seconds. It applies to relative spin
once per substep, independent of the number of impulse sweeps.

By default the two connected bodies skip contacts with each other.
Set `collide=true` to allow contacts. Other links, unrelated objects
and planes still collide. Avoid overlapping connected shapes with
collision enabled since that can put the joint and contact constraints
in conflict. If a pair has multiple joints any exclusion wins.

The solver alternates linear and angular constraint sweeps with
contacts. Hinge stops bound the relative speed that would cross the stop
during a substep. A separate position solve repairs any remaining gap.
With fast motion, long chains or uneven masses, increase `hz`,
`iterations` and `position_iterations` and inspect the results.
`rigid::measure(state,index)` reports the displayed pose's anchor
`gap`, locked rotation error `axis`, signed hinge `angle` and absolute
`limit` violation. Interpolation between solved ticks can add error.

## Hand a skeleton to physics and back

| Release | Falling | Settled | Recovery |
| --- | --- | --- | --- |
| ![Robot at release](gallery/stunt-15.png) | ![Robot pitching sideways](gallery/stunt-28.png) | ![Robot on floor](gallery/stunt-56.png) | ![Robot returning upright](gallery/stunt-84.png) |

The [study](../studies/stunt.goose) uses a ten-joint skeleton. Each
`rigid::Binding { body, joint, local }` maps a joint to a dynamic body.
`local` is the body's pose relative to the joint. Body and joint indices
each occur at most once. Unmapped descendants such as sockets keep their
authored local deltas.

1. Sample the full animation into two evaluated skeletons with matching
   bind poses, one time step apart. At frame 15 (0.5 s), call
   `rigid::launch(bodies, bindings, previous, current, seconds)`. It
   computes the centre of mass at each time, including the rotated
   offset. Position differences and shortest relative rotations give
   world velocities in m/s and radians/s. Use a short enough interval
   to resolve spin. Capture constraint frames from this release pose.
2. Keep the release bodies and joints unchanged. Solve from elapsed time
   since release. Start each displayed frame with a fresh authored pose,
   then call `rigid::puppet(skeleton, state, bindings, weight)` once. The
   solver converts body targets to local deltas in parent order and
   blends once per joint. At weight 1 the mapped bodies own the pose,
   at zero the authored animation owns it. Render using the resulting
   skeleton. Never feed that mixture back into the physics simulation.
3. At 1.85 s hold the settled simulation and the authored target at
   2.85 s. Ease the physics weight from 1 to 0 over one second. Fixed
   endpoints prevent a rotating target crossing 180° from flipping the
   shorter interpolation arc. Ease the animation clock back in from
   2.85 s. The recovery is an authored transition with no collision
   solve on intermediate blended poses.

## Verify the movement

```sh
mkdir -p build/tests
scripts/build tests/joints.goose build/tests/joints
build/tests/joints --allow-files . --
```

The [test](../tests/joints.goose) samples 420 times at 120 Hz, rewinds
the hardware and checks every pose and velocity for exact equality on a
second pass. A fresh seek also reproduced all bodies at 1.25 s. A
release build through goose-to-wasm and wtime measured the following
maxima.

| Setup | Anchor gap | Angular error |
| --- | ---: | --- |
| Door | 0.00388 mm | 0.0000351 rad outside stops |
| Chain and fixed weight | 0.321 mm | 0.000646 rad fixed rotation error |
| Stunt double while under physics | 1.031 mm | 0.00795 rad outside stops |

The door reached −0.100005 and 1.210035 radians. The weight fell from
1.78 to 0.460 m above the floor. All ten joints match the animation at
release and recovery. The largest displacement between character
samples was 40.97 mm and the largest turn 0.131 rad, including impact.
A direct seek into the recovery reproduced the sequential pose.

## Recreate the constraints in Godot

The test above writes two JSON companions. Export their corresponding
release poses with ordinary body metadata.

```sh
film=examples/rig/stunt.goose
./goose-shot "$film" --at f0 --export build/tests/hardware.glb
./goose-shot "$film" --set dummy=1 --at f15 --export build/tests/actor.glb
python3 tests/engine/joints.py
```

Place the GLB and matching JSON next to
[goose_bodies.gd](../engine/godot/goose_bodies.gd) and
[goose_joints.gd](../engine/godot/goose_joints.gd) in the Godot project
root. Include JSON in the non-resource export filter. The imported GLB
must remain accessible to `GLTFDocument`.

```gdscript
var importer = preload("res://goose_joints.gd")
var stage = importer.load_scene("res://hardware.glb", "res://hardware.json")
if stage:
    add_child(stage)
    await get_tree().physics_frame
    stage.get_node("Door").apply_impulse(Vector3(0, 0, -2.16), Vector3(0.33, 0.22, 0))
```

The importer creates a PinJoint3D, HingeJoint3D or locked
Generic6DOFJoint3D for each ball, hinge or fixed constraint. Godot
measures the opposite relative rotation, so the importer reverses and
negates hinge endpoints. Joint3D infers both anchors from one world
pivot. Export aligned release frames with matching origins. A ball only
needs its origins to agree. The importer rejects mismatches.
Exponential angular damping is kept as `goose_damping` metadata. It has
no direct per-axis equivalent across those joint types.

[The engine test](../tests/engine/joints.gd) loads the exported objects,
checks the four limb hinges and body mapping, then strikes the door.
Godot 4.7.2 reached 1.34 rad with GodotPhysics3D and 1.25 rad with Jolt
at default physics rates. Stop overshoot and contact motion depend on
the engine. Add a floor and game impulses in the level. For deterministic
recorded motion, export `--export-animation` and pass `false` as the
third importer argument. That mode leaves animation in charge and
installs no physics bodies or joints.

### Companion format

Call `rigid::save_joints(path, bodies, names, joints, bindings,
skeleton_size)` and check its error string. The last two arguments
default to an empty binding list and zero. Supply the same unique body
root names as `rigid::bind_body`. Use names that the engine preserves.

| Version 1 key | Value |
| --- | --- |
| `version` | Integer 1 |
| `bodies` | Ordered array of glTF body root names |
| `skeleton_size` | Number of joints in the source skeleton |
| `bindings` | Array of `body`, `joint`, `local` records using zero-based indices |
| `joints` | Array with `kind` (ball, hinge or fixed), `a`, `b`, `local_a`, `local_b`, `lower`, `upper`, `damping` and `collide` |

Every local frame contains XYZ `offset` in metres and XYZW `rotation`
as a unit quaternion. The importer stores `goose_joint` and
`goose_local` on each mapped body. Use the body's transform times the
inverse local frame to recover the source joint. Mapping that index to
a game's Skeleton3D and blending its animation remain game decisions.
