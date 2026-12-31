# Footfall

A dog, a cat and a horse take four seconds to walk, glance over and break
into a trot. All three use the same 25 joint names. The legs have different
lengths, bending limits and timing. Try a new animal by starting with the
nearest skeleton and changing its measurements.

| Dog | Cat | Horse |
| --- | --- | --- |
| [![A copper dog with a white bib and teal collar](gallery/footfall-dog.png)](gallery/footfall-dog.png) | [![A blue tabby walking with its striped tail raised](gallery/footfall-cat.png)](gallery/footfall-cat.png) | [![A chestnut horse with a white blaze and dark mane](gallery/footfall-horse.png)](gallery/footfall-horse.png) |
| 0.55 m at the shoulder pivot | 0.25 m at the shoulder pivot | 1.40 m at the shoulder pivot |
| `--set animal=0` | `--set animal=1` | `--set animal=2` |

## Render and export

```sh
./goose-shot rig/footfall --set animal=1 --at f43 --still build/tabby.png
./goose-shot rig/footfall --set animal=2 --set stage=0 --export-animation build/horse.glb
./goose-shot rig/footfall --set gait=2 --set impact=0.8 --set strength=0.4 --at f90,f94,f98,f110 --draft --atlas build/dip.png --columns 4
```

[The film](../examples/rig/footfall.goose) is keyed from 0 to 240 at 60 Hz.
The character travels forward along +Z in metres. The camera follows the
integral of that speed so the animal's stride and weight shift remain
visible. Remove the scenery for use in a game. The GLB contains the
animated skeleton, one continuous skin with vertex colors and rigid head
details. Enable vertex colors in a custom material to keep the markings.
Keep root motion on, or extract it before moving the character with game
code. Applying both motions will double the forward travel.

| Control | Default | Effect |
| --- | ---: | --- |
| `animal` | 0 | Choose 0 for dog, 1 for cat or 2 for horse. |
| `gait` | 0 | Choose 0 to change from walk to trot between 1.30 and 2.55 s, 1 to walk or 2 to trot. |
| `strength` | 1 | Scale motor strength from 0.2 to 2. |
| `brace` | 0.4 | Add support and damping from 0 to 1. |
| `impact` | 0 | Apply a vertical impulse. Positive pushes down, negative pushes up. Range −1 to 1. |
| `hit_time` | 1.5 | Choose the impact time in seconds from 0 to 4. |
| `stage` | 1 | Set to 0 for just the animal. |
| `view` | 0.44 | Orbit in radians from the side. The distant hills and orchard are on the trail side, within 0.9 radians. |

Strength and bracing affect the response to a hit. With zero impact the
gait stays the same. `impact` is a fraction of a reference impulse derived
from body mass and shoulder height. Read the resulting N·s, N·m and
activation from [the reaction](gait.md#absorb-a-timed-impact). The
controller solves a bounded spine motor and pins all four feet to the
walking targets. Its support weights describe timing. They don't estimate
ground force, injury or biological muscle strength.

## Change the body plan

Within a four-legged body plan, first change the distance between the hips
and shoulders, then fit each leg's three links and the height of its foot
pivot. The bent joint above a hind paw is the hock. The knee, called the
stifle, sits higher and bends in the other direction. Use different
schedules for a four-beat walk and a two-beat trot. Change the joint graph
when a creature needs extra joints or limbs. A change of preset alone
cannot give a lizard a sprawling gait or a bird its wing controls.

Save this small example as `build/long-dog.goose` in the checkout. It
lengthens the trunk, shortens each stride and reports the pose just after
a hit. It needs no scene, mesh or previous animation frames.

```goose
import shot from "../src";

fn main() {
    var shape = quad::dog(0.48);
    shape.length *= 1.24;
    var actor = rig::Skeleton {};
    let ids,error = quad::build(actor,shape);
    if error != "" { abort(error); }
    var walk = gait::walk(shape);
    walk.stride *= 0.88;
    let t: f32 = 1.6;
    let step = gait::pose(actor,ids,shape,t,walk);
    if step.message != "" { abort(step.message); }
    assert(!step.limited);
    let response = gait::absorb(actor,ids,shape,step,t,
        gait::Effort { strength:0.6,brace:0.4,impact:0.7,hit_time:1.5 });
    if response.message != "" { abort(response.message); }
    assert(response.angle > 0 && response.residual < 0.00001);
    print("Shoulder pitch ",response.angle," rad, effort ",response.activation);
    for foot,i in response.feet {
        print(quad::labels(shape)[ids.legs[i].foot]," on ground ",foot.planted);
    }
}
```

```sh
./scripts/build build/long-dog.goose build/long-dog
build/long-dog --allow-files . --
```

To animate your own model, keep the same measurements for the bind and
all sampled frames.

1. [Build the skeleton](quad.md) in metres with +Y up, +Z forward and
   the right legs on +X. Align the rest mesh to the pre-bent joints.
2. Run [`weights::quadruped`](quad_weights.md) once. Inspect unmapped
   points, apply a mask or corrections, and check the shoulders, soles
   and tail at full stride.
3. [Pose the gait](gait.md) at a time in seconds. Check `message`,
   `limited` and each foot's `residual`. Shorten an unreachable stride
   or adjust the measurements. Apply `gait::absorb` once per fresh pose.
4. Create named nodes in skeleton order and use
   [`rig::attach`](rigging.md#animate-weighted-surfaces-and-rigid-props).
   The [model](../studies/footfall_model.goose) shows how to parent
   blinking eyes, moving ears and a forelock to that hierarchy.

The [sculpt](../studies/footfall.goose) takes its limb positions from
the measured bind. It extracts one surface from rounded cones and
ellipsoids, smooths it while pinning the flat soles and paints each
vertex before binding. Its sampling box, head details and markings are
tuned to these three characters. When changing proportions, adjust
the box to surround the entire shape, including the tail. For a very
different silhouette, keep the controller and replace the sculpt.

## Verify the movement

Run `./goose-shot recipes animate-quadruped --json` for a clean project.
At the default camera, the dog's nose drops about 13 draft pixels from
the strike at frame 90 to frame 98 with `strength=0.4` and `impact=0.8`.
Keep the timing and camera unchanged. Set `impact=0` or `strength=1.8`
and the same points move less than 3 pixels.

[The surface test](../tests/footfall.goose) checks every key of each
default clip for a connected closed skin, consistent face orientation,
edge stretch and contact at the actual sole vertices. It also checks
upward and downward impulses during each steady gait. To repeat it or
rebuild the [gallery](gallery/) media, use the commands below. The MP4
requires FFmpeg and includes frames 0 through 239. Frame 240 is the
endpoint for the exported animation.

```sh
./scripts/build tests/footfall.goose build/check-footfall
build/check-footfall --allow-files . --
./scripts/footfall-clips dog --poster
./scripts/footfall-clips dog
```
