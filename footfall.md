# Footfall

[Try the rig](https://mewhhaha.github.io/goose-shot/footfall.html) · [Get all six animations for Godot](https://mewhhaha.github.io/goose-shot/gallery/footfall-godot.zip) · [Check a gallop against the recordings](run_measurements.md)

A greyhound, a tabby and a bay horse take four seconds to walk, glance over and break
into a trot. Set `gait=3` for a [gallop on either lead](gallop.md).
All three use the same 25 joint names. The legs have different
lengths, bending limits and timing. Try a new animal by starting with the
nearest skeleton and changing its measurements.

| Dog | Cat | Horse |
| --- | --- | --- |
| [![A black greyhound with white socks and a white chest](gallery/footfall-dog.png)](gallery/footfall-dog.png) | [![A brown and white tabby walking with its striped tail raised](gallery/footfall-cat.png)](gallery/footfall-cat.png) | [![A bay horse with a white blaze and black mane](gallery/footfall-horse.png)](gallery/footfall-horse.png) |
| 0.55 m at the shoulder pivot | 0.25 m at the shoulder pivot | 1.40 m at the shoulder pivot |
| `--set animal=0` | `--set animal=1` | `--set animal=2` |

## Inspect a pose in the browser

1. Pick an animal and choose **Gallop**. Select **Side view**, **Bones**
   and **Loop one stride**. Drag the contact chart or use the arrow keys
   on it. The upper bars show the recording, the lower bars show the
   60 Hz export. Dots light up at the current solver time. The preview
   can show a contact between two keys.
   Choose **Head** or press **F** on the viewer to follow the face.
   Choose **Foot** to follow the right front foot. At the
   [dog’s landing](https://mewhhaha.github.io/goose-shot/footfall.html#dog-paw),
   step back and forward to see the wrist yield over the planted pads.
   Drag to look around. Select the same close-up again to restore
   the previous angle or press **Home** to reset the camera.
2. In **Match a pose**, pick a frame to compare the skinned silhouette
   on the same lead as the source. The cat uses a left lead. The horse
   uses Jockey for timing and a separate historical sequence for shape.
   Follow the orange marks to see [the second front paw hang](https://mewhhaha.github.io/goose-shot/footfall.html#dog-161-paw_drop),
   [how it swings forward](https://mewhhaha.github.io/goose-shot/footfall.html#dog-168-paw_drop),
   [where the dog's paws cross](https://mewhhaha.github.io/goose-shot/footfall.html#dog-209-crossover),
   [when the white tail tip lifts](https://mewhhaha.github.io/goose-shot/footfall.html#dog-209-tail_lift),
   [how far the cat reaches](https://mewhhaha.github.io/goose-shot/footfall.html#cat-148-span)
   or [how high the lowest hoof rises](https://mewhhaha.github.io/goose-shot/footfall.html#horse-0-clearance).
   H is the height of the shoulder outline while it carries weight.
   Share the address for this pose. Rotate the view or advance a frame
   to hide the measurement.
3. On the dog, try **Yield** and **Brace** at frame 98. With the same
   downward impulse, the spine bends 8.11° and 0.73° respectively.
   The presets change both strength and bracing. Leave one slider fixed
   to isolate the effect of the other.
4. Choose **Save GLB** for the complete four-second clip. Choose **Data
   (CSV)** for the 241 motor and foot readings, even if you selected
   480 Hz for the model. The file records floor targets in metres,
   support flags, timing weights and target errors. The green points
   in **Bones** show those targets during stance. On the galloping horse,
   follow the toe at the front of each flat sole as the heel rises.
   The other clips use the middle of the sole. **Copy** gives the command
   to reproduce the motion from a checkout.

The browser runs [the same motion code](../studies/footfall_motion.goose)
through [WebAssembly](../bench/footfall_web.goose). It reads the body
and blink curves from the Godot project. Its denser download samples
those blink curves between keys. The command evaluates the eyelids
directly. The game's lighting, browser lighting and film lighting differ.

## Replay a clip in Godot

Unzip the project, open `project.godot` in Godot 4.7.2 and press **F5**.
Choose an animal with **1**, **2** or **3**. Press **G** to gallop,
**C** to inspect contact and **V** to change views. **S** changes speed.
Press **Space** to pause, then step with the arrow keys.

To try a downloaded dog run, copy the GLB into a fresh project under
its own filename. Select the Footfall root of `main.tscn`, set **Dog
Gallop** to that file and enable **Start Galloping**. Keep the original
files together. Each packaged gallop reads geometry from the corresponding
walking GLB. See [the project controls](../examples/game/footfall/README.txt).

## Render and export

```sh
./goose-shot rig/footfall --set animal=1 --at f43 --still build/tabby.png
./goose-shot rig/footfall --set animal=2 --set stage=0 --export-animation build/horse.glb
./goose-shot rig/footfall --set animal=2 --set gait=3 --set lead_left=1 --set stage=0 --export-animation build/horse-run.glb
./goose-shot rig/footfall --set gait=3 --set view=0 --at f0,f4,f8,f12,f16 --draft --atlas build/dog-run.png --columns 5
./goose-shot rig/footfall --set gait=3 --set view=0 --set follow_foot=1 --at f11,f12,f13,f14 --atlas build/paw.png --columns 2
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
| `gait` | 0 | Choose 0 to change from walk to trot between 1.30 and 2.55 s, 1 to walk, 2 to trot 3 to gallop or -1 to stand still. Exported alone, a standing animal has no bones, ready to try [`bind`](bind.md). |
| `lead_left` | 0 | Choose 1 to land last on the left forefoot in a gallop. |
| `follow_foot` | −1 | Frame the whole animal or follow one foot up close. Use 0 for front left, 1 for front right, 2 for hind left and 3 for hind right. |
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
moving targets. Its support weights describe timing. They don't estimate
ground force, injury or biological muscle strength.

## Examine a stride

| Dog | Cat | Horse |
| --- | --- | --- |
| [![Dog extending its paws](gallery/footfall-dog-gallop.png)](gallery/footfall-dog-gallop.png) | [![Tabby reaching on a left lead](gallery/footfall-cat-gallop.png)](gallery/footfall-cat-gallop.png) | [![Horse supporting its weight on the trailing foreleg](gallery/footfall-horse-gallop.png)](gallery/footfall-horse-gallop.png) |

Turn the camera to `view=0` for a side profile. With `gait=3` the dog
and cat take 18 frames per stride and the horse takes 27. The pelvis
advances one stride per cycle. For a running dog, compare frames 8
and 16 to see the back flex and the hind paws sweep past the front.
At frames 5, 7 and 8, look at the second forepaw. It hangs down, swings
through under the first paw and opens just before landing. Use
`follow_foot=1` to see the wrist settle at frames 12 and 13. At frame
14 the wrist rises while the pads still hold their place on the trail.

For a horse, compare frames 11 and 22 to see the hooves gather with
much less bend in the back. The cat poster uses `lead_left=1` to match
[Milla in the film](gallop.md#cat). Start at [the first forepaw
landing](https://mewhhaha.github.io/goose-shot/footfall.html#cat-stride)
and step back to key 8. All four paws are clear of the ground. Step
forward to [key 11](https://mewhhaha.github.io/goose-shot/footfall.html#cat-paw)
for a close view of the main pad and toes under load. At key 17 the
hind paws come past the front paws and the back rounds for the catch.

The [motion checker](run_measurements.md) finds landings and releases
from the exported soles and compares them with the recordings. Use the
default 60 Hz clip for this test. Count from frame zero. With a local
copy of a recording, [step through it beside a fresh render](run_measurements.md#step-through-the-footage-beside-the-render).

```sh
./goose-shot rig/footfall --set animal=0 --set gait=3 --set stage=0 --export-animation build/dog-run.glb
python3 tests/run_export.py dog build/dog-run.glb --json
```

## Export for slow motion

The default GLB has 241 keys. Each planted contact stays fixed at those samples.
Between keys, a viewer interpolates the local transforms on each bone.
In slow motion the sole can dip below the floor even when every key is level.
For close views, sample the actual gait eight times per frame. The clip
still lasts four seconds. Keep all 1,921 keys on import. An engine that
resamples the animation at 60 Hz can lose the extra detail.

```sh
./goose-shot rig/footfall --set animal=0 --set gait=3 --set stage=0 --animation-substeps 8 --export-animation build/dog-dense.glb
```

For the right-lead dog this increases the GLB from 4.90 MB to 5.97 MB.
At 32 samples per frame in Blender 5.3.1, the deepest dip fell from
11.25 mm to 0.24 mm. On the left-lead cat it fell from 4.43 mm to 0.13 mm.
For exact contact at an arbitrary seek, call the
[solver](gallop.md) at that time.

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
   the left legs on +X. Align the rest mesh to the pre-bent joints.
2. Run [`weights::quadruped`](quad_weights.md#fit-a-running-animal) once.
   Footfall uses the long-stride profile for all gaits. Inspect unmapped
   points, apply a mask or corrections, and check the shoulders, soles
   and tail at full stride.
3. [Pose the gait](gait.md) at a time in seconds. Check `message`,
   `limited` and each foot's `residual`. Shorten an unreachable stride
   or adjust the measurements. Apply `gait::absorb` once per fresh pose.
4. Create named nodes in skeleton order and use
   [`rig::attach`](rigging.md#animate-weighted-surfaces-and-rigid-props).
   The [model](../studies/footfall_model.goose) shows how to parent
   blinking eyes, moving ears, a forelock and three groups of mane hair
   to that hierarchy.

The three sculpts start from a [common bind](../studies/footfall.goose).
Keep one closed body surface until the soles are flat and the joints
have weights. Then [paint the coat](../studies/footfall_coat.goose).
The coat uses one 1536 × 1536 texture. It samples a shared
[short hair swatch](../examples/rig/shorthair.jpg) in the standing pose,
so the markings follow the animal through each bend. At the edges of
texture patches, copy the skin weights and shading to both sides.
A different animal can keep the controller and replace the surface and
head attachments.

- The [greyhound](../studies/footfall_dog.goose) has a deep rib cage,
  tucked flank, rose ears and separate muscles over the shoulder and
  thigh. Match the white socks, chest, muzzle and tail tip to the
  [filmed dog](greyhound.md) to compare the same landmarks in motion.
  The hind paws pass outside the front ones during the gather.
- The [tabby](../studies/footfall_cat.goose) has a shorter muzzle, whisker
  pads, a rounded thigh and a raised tail. The hock is the backward bend
  above the hind paw. Keep the leg slender below it. On the tail,
  measure along the curve to spread a bend
  over adjacent links, even where the curl brings two sections close.
- The [horse](../studies/footfall_horse.goose) needs room for the elbow
  to move under the barrel. Its weight profile changes the width of
  that transition and keeps the hoof wall close to the foot joint.

### Shape the paws

Make each dog or cat paw one tapered shape. Keep the heel up behind
a broad, flat sole. Paint the toe divisions, nails and underside pads
in the coat texture. A groove in the mesh can open a gap in the sole
as the wrist bends. Check the [loaded surface](../tests/footfall.goose)
under the main pad, under each toe and across the width of the paw.
[Slope the foot forward](gait.md#check-the-contacts) and put the dog’s
four foot joints 3.6% of shoulder height above the ground.
The greyhound uses the same low arch on all four paws. The longer
segment between the hock and the hind paw takes up the difference in
leg length. The wrist pad and inner digit belong to the front legs.
The shapes follow photographs of [a standing cat](https://www.flickr.com/photos/60858939@N00/540004427),
[a cat's toes](https://www.flickr.com/photos/37581407@N05/5005538040) and
[a dog's forefeet](https://www.flickr.com/photos/37601098@N03/14003430702).

Look at each front leg from the inside. On a
[dog](https://www.petmd.com/dog/care/5-things-you-need-know-about-dog-dewclaws)
or a [cat](https://www.petmd.com/cat/general-health/fun-facts-about-cats)
the dewclaw belongs to a small fifth digit partway up the leg. The
[carpal pad](https://cat-world.com/what-is-the-carpal-pad/) sits higher
on the back of the wrist. Give both a little volume on the same skin.
Mirror the inner digit across the body so it faces the other leg.
Keep the main pad in contact with the ground under load.

![The inner digit, wrist pad, main pad and toes of both front paws](gallery/footfall-paws.png)

For a [greyhound](https://www.greyhoundclubofamericainc.org/wp-content/uploads/The-Greyhound-Form-Follows-Function.pdf#page=16),
arch the top of the paw and carry the two middle toes a little farther
forward. Check the oval outline from above. In profile the arch should
still be visible when the sole lies flat.

The [greyhound](../studies/footfall_dog.goose) starts with its front
paws lying flat. Shape and weight the paw in that pose so you can see
the outline that will carry the dog's weight. Set [`fore_ankle` and
`fore_ball`](quad_weights.md#adjust-a-running-skin-to-the-mesh) to keep
the wrist and toe bends separate. `dog_stand` reverses the skinning
transform at each vertex to recover the standing mesh. Check the
[triangles touching the ground](../tests/footfall.goose) on both sides.
A correctly placed joint can still leave part of the paw floating.

In side view, follow the midpoint between the top and bottom of the
forearm as it reaches forward. If it bows away from the straight line
from elbow to wrist, inspect the weights on the skin. In this example,
`dog_forearm` moves the influence of the chest off the lower arm while
keeping the elbow free to bend. The [skin test](../tests/footfall.goose)
takes ten slices along each forearm during the reach. The centre of
each slice stays within 1.1% of shoulder height of the line joining
the first and last centres.

When changing proportions, adjust the sampling box to surround the
entire shape, including the tail. Check the [coat in Blender](engine_checks.md)
at the most folded poses and halfway between keys.

## Verify the movement

Run `./goose-shot recipes animate-quadruped --json` for a clean project.
At the default camera, the dog's nose drops about 11.4 draft pixels from
the strike at frame 90 to frame 98 with `strength=0.4` and `impact=0.8`.
Keep the timing and camera unchanged. Set `impact=0` or `strength=1.8`
and the same points move less than 3 pixels.

[The surface test](../tests/footfall.goose) checks every key of each
transition and gallop for a connected closed skin, consistent face orientation,
edge stretch and contact at the actual sole vertices. It also checks
the midpoints between keys during the dog's first gallop stride and
upward and downward impulses during each steady gait. To repeat it or
rebuild the [gallery](gallery/) media, use the commands below. The MP4
requires FFmpeg and includes frames 0 through 239. Frame 240 is the
endpoint for the exported animation.

```sh
./scripts/build tests/footfall.goose build/check-footfall
build/check-footfall --allow-files . --
./scripts/footfall-clips dog --poster
./scripts/footfall-clips dog
./scripts/footfall-clips dog --gallop --poster
./scripts/footfall-clips dog --gallop
```
