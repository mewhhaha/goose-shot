# Rig a four-legged animal

Start with `quad::cat()`, `quad::dog()` or `quad::horse()`. Build the
skeleton once, put the body in motion and use `quad::plant` to hold each
supporting paw or hoof against the ground. All three builds share the
same 25 joint names, hierarchy and contact order.

## Keep the feet still as the body moves

Save this program as `build/stance.goose` in the checkout. The fore
shoulder pivot stands 48 cm above the floor. The animal leans forward
and lowers its head. All four foot pivots stay fixed.

```goose
import shot from "../src";

fn main() {
    var shape = quad::dog(0.48);
    shape.length *= 1.08;
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    if err != "" { abort(err); }
    let names = quad::labels(shape);
    actor.joints[ids.pelvis].delta.translation = v(0,-0.01,0.06);
    actor.joints[ids.neck].delta.rotation = spin(v(1,0,0),0.23);
    for limb,i in ids.legs {
        let goal = quad::neutral(shape,i);
        let hit = quad::plant(actor,ids,shape,i,goal);
        if hit.message != "" { abort(hit.message); }
        print(names[limb.foot]," error ",hit.residual," m, bend ",hit.flex," rad");
        assert(!hit.limited);
    }
}
```

```sh
./scripts/build build/stance.goose build/stance
build/stance
./goose-shot catalog quad::plant --json
```

Try the other presets. Keep the lean small compared with the height.
A positive residual measures the remaining distance in metres. To see
a leg approach its extension stop, increase the forward shift and remove
the assertion. Use `rig::reset(actor)` to return to the standing pose.

## Fit the rest pose

Measurements follow [glTF’s coordinate system](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#coordinate-system-and-units).
Use metres with +Y up, +Z forward and +X to the animal’s left.
Viewed from −X, a running animal faces screen right and its right legs
are closest to the camera. The origin lies on the floor midway between the
hip and shoulder lines. Each preset scales uniformly with its argument,
the fore shoulder **pivot height**. The top of the back can sit higher.

| Preset | Default pivot height | Shape |
| --- | ---: | --- |
| `quad::cat()` | 0.25 m | Arched spine, short forepaws, deep hind bend and raised tail |
| `quad::dog()` | 0.55 m | Longer forefeet, a sloping neck and a trailing tail |
| `quad::horse()` | 1.40 m | Long distal links above the hooves, shallow back and tall neck |

If you used a pre-release build with `ForeL` on −X, rebuild the bind,
weights and clips together. Relabel any hand-painted side assignments.
The slot order and touchdown phases are unchanged.

Edit `shape.length` for the horizontal shoulder-to-hip distance and
`arch` for the spine’s rise above the midpoint. The pelvis is the root.
The spine leads to the chest, neck and head. `neck` and `head` are
successive offsets. Four `tail` offsets form a second chain from the
pelvis. Use `shape.hoof` to choose foot geometry for a horse.

Set `fore` and `hind` separately. Each `quad::Leg` defines the pivot
`height`, half the lateral spacing in `width`, and three link lengths
`upper`, `lower` and `distal`. The standing foot pivot sits `sole`
metres above the floor, shifted by `advance` along +Z from the root of
that leg. Keep this neutral point within reach when changing the links.
Rebuild the rig and refit the mesh after editing dimensions.

| Index | Proximal joint | Main bend | Ankle | Foot pivot |
| --- | --- | --- | --- | --- |
| 0 | ShoulderL | ElbowL | CarpusL | ForeL |
| 1 | ShoulderR | ElbowR | CarpusR | ForeR |
| 2 | HipL | StifleL | HockL | HindL |
| 3 | HipR | StifleR | HockR | HindR |

Use `ids.legs[i].root`, `.bend`, `.ankle` and `.foot` for these columns.
The links point down local −Y. The standing bends are in the bind
rotations. Fit the mesh to these world positions and
[generate its skin weights](quad_weights.md) before applying any motion.
A rigid claw or shoe can follow the same foot node. The solver leaves
appended child joints in place and updates their world transforms.

## Choose a paw profile

Set `shape.paw_profile` before generating a [walk or trot](gait.md) or
a [gallop](gallop.md). The same choice controls recovery, body motion and
the default impact mass. A hoofed shape always uses the horse profile,
regardless of this field.

| `quad::PawProfile` | Effect when `shape.hoof` is false |
| --- | --- |
| `Feline` | Cat motion. Selected by `quad::cat()` |
| `Canine` | Dog motion. Selected by `quad::dog()` |
| `Auto` | Cat motion when `fore.distal` is strictly below 19% of `fore.height`, dog motion otherwise |

Custom `quad::Shape` literals default to `Auto` for compatibility.
For example, set `shape.paw_profile = quad::PawProfile.Feline` to fit a
cat with longer forefeet. The cat preset already keeps that choice when
you edit link lengths. Use `quad::feline(shape)` to check the resolved
choice. After resizing, check the stance and each foot’s reach again.

## Place a contact

Use `quad::neutral(shape,i)` for a standing pivot. During a stance,
hold the world goal fixed as the body moves. For sloped ground, supply
a normalized orientation `q` as the last argument to `quad::plant`.
Place the pivot at `ground + rotate(q,v(0,leg.sole,0))` where `ground`
is the desired sole contact. The default orientation is upright.

To slide a shoulder along its parent’s +Z axis, assign
`rotate(conjugate(shoulder.bind.rotation),v(0,0,distance))` to its
`delta.translation`. Other leg translations would stretch the links
and are rejected. Set body motion before planting. The solver derives
the bend plane from the parent’s lateral axis on every call, so a seek
does not depend on the last foot placement.

Elbows fold backward and stifles forward. The standing `ratio` in the
shape ranges from −2 to 1. Zero holds the carpus or hock straight.
A positive ratio bends it in the opposite direction to the elbow or
stifle. A negative ratio extends it past straight and requires a negative
`min_ankle`. All angles use radians measured from straight. Set `min_flex`
and `max_flex` in [0, π), and `min_ankle` and `max_ankle` in (−π, π).
A new `quad::Leg` sets `min_ankle` to zero, permitting flexion only. `quad::dog()`
uses a standing ratio of −0.5 and allows up to 1.36 radians of wrist
extension so the front paws can lie flat under load.

For one pose, `quad::plant_coupled(actor,ids,shape,i,goal,q,ratio)` takes
a foot orientation `q` and a temporary ratio from −2 to 2. A ratio of 1.5
pairs 60° of elbow flexion with 90° at the carpus. To let a loaded wrist
extend 15° past straight at the same elbow angle, allow at least that
much extension in `min_ankle` (for example, −0.30 radians) and pass −0.25
as the ratio. Read the signed angle in `result.ankle` and the nonnegative
elbow or stifle bend in `result.flex`.

The solver rejects a ratio if the ranges admit no common pose. It also
limits the total bend between the first and last links to π so the
root-to-foot distance decreases throughout the search. See [running leg recovery](gait.md#check-the-contacts)
to retain the gallop's bend when moving a shoulder.

Unreachable goals still set the requested foot orientation and stop
at the nearest permitted radius. Inspect `limited` and `residual`.
A target exactly at the root uses the parent’s down direction.
Invalid input returns a nonempty message and preserves the previous rig.
The presets suit stylized digitigrade and hoofed animals. They use a
single distal hinge and a free foot pivot. Author the toe roll, scapula
slide and weight shift separately. These controls do not simulate
individual toe joints, collisions or balance.
