# Copy the steps of a real animal

`footage` turns a video or photos of a moving animal into the angles of
its legs. `bind` gives those steps to a model, and `beside` shows both
next to each other and tells how many degrees each bone is off.

![A trotting horse photographed by Muybridge above a model doing the same steps](gallery/horse-trot.webp)

Try it with the [ten photos](gallery/horse-trot/) of this trot. They are
already marked.

```sh
./goose-shot rig/footfall --set animal=2 --set gait=-1 --export build/horse.glb
./goose-shot footage docs/gallery/horse-trot
./goose-shot bind build/horse.glb --like horse --stride docs/gallery/horse-trot/stride.json --out build/horse-moves.glb
./goose-shot beside build/horse-moves.glb docs/gallery/horse-trot --clip "Filmed Trot" --bones --out build/trot.png --movie build/trot.webp
```

`gait=-1` exports the example horse standing still and without bones. Use
your own model there.

## Start from your own film

Film the animal from the side, all of it in view, with the camera level.
It has to walk or run straight past. You need FFmpeg.

1. **Cut out one stride.** Name two moments with the same pose, one stride
   apart.

   ```sh
   ./goose-shot footage dog.mp4 --from 2.10 --to 2.62 --count 12 --facing left --name Trot --out build/dog-trot
   ```

   Photos work too. Give a folder of them, or one sheet with
   `--grid 4x3 --cells 1-10`. Add `--seconds` if you know how long the
   stride took. Otherwise the steps get the usual time for an animal of
   that size.
2. **Mark the joints.** Look at every `f1.png`, `f2.png` and so on, and
   fill in `marks.json` with pixels from the upper left. An agent that can
   see images can do this.
3. **Solve the stride.** Run `footage` again on the folder.

   ```sh
   ./goose-shot footage build/dog-trot
   ```

   Look at `bones.png`. Each line should lie inside its leg. Correct the
   marks and repeat.

| In each frame | Mark |
| --- | --- |
| `hip`, `shoulder` | The joints, not the outline. The shoulder is at the front of the chest |
| `near_hind`, `far_hind` | Knee, hock and the joint above the toes. Near is the side facing the camera |
| `near_fore`, `far_fore` | Elbow, wrist and the joint above the toes |
| `down` | The legs on the ground, `[]` for none |
| `back`, `ground` | Optional. The middle of the spine and the height of the floor. With both, a run also bends its back |
| `far_hip`, `far_shoulder` | Optional, where they don't line up with the near ones |

On a hoofed animal the last joint is the top edge of the hoof, not the
fetlock. Leave anything hidden at `null`. The curve through the other
frames fills it in, and `notes` tells you when a gap is too long to trust.

A foot that has just let go looks as if it still stands. Leave it out of
`down` once the heel is up and the leg trails far behind. If `bind` still
can't reach the steps it lifts the feet a little earlier.

With `--half` you mark half a stride of a walk or trot. The far legs then
do in the second half what the near ones did in the first.

## Compare

`beside` takes an animated GLB or a film with a dog's, cat's or horse's
[skeleton](quad.md). It finds the moment that fits the photos best.

| Option | Use |
| --- | --- |
| `--clip` | Name or number of the animation in the GLB |
| `--out`, `--movie` | A sheet with the photos above the model, and a looping `.webp` or `.mp4` of both |
| `--bones` | Draw the marked and the animated bones |
| `--max-degrees` | Mean difference a bone may have, 20 by default |
| `--shift` | Share of a stride before the first photo, if the best fit picks the wrong one |

`bones` in the report lists the mean and the worst difference of every
bone with its photo. Exit codes are 0 for a pass, 3 when a bone is too far
off and 2 for bad input. Without marks nothing is measured, but you still
get the sheet.

Some difference is normal. The feet stay on their footprints, so the legs
adapt when a model has other proportions than the filmed animal. Marks
made by eye are off by a few degrees themselves. Run the `check` command
from `bind` as well, because `beside` only looks at a few moments.

## Use the stride in Goose

`feline::read_stride` fits a file to any [four-legged shape](quad.md).

```goose
import shot from "../src";

fn main() {
    var horse = rig::Skeleton {};
    let shape = quad::horse();
    let ids,refused = quad::build(horse,shape);
    assert(refused == "");
    var steps = equine::trot(shape);
    // steps now come from equine::trot. A file replaces them:
    // let unread = feline::read_stride(steps,shape,"build/dog-trot/stride.json");
    var trot = feline::Take {};
    assert(feline::stroll(trot,horse,shape,steps) == "");
    assert(feline::play(horse,trot,0.4) == "");
    print("the hips are at ",horse.joints[ids.pelvis].world.translation.z," m");
}
```

Agents can use `shot_footage` and `shot_beside` over [MCP](mcp.md). The
[reader](../scripts/footage.py), the [comparison](../scripts/beside.py)
and the [fitting](../src/feline_film.goose) share one
[test](../tests/footage.py). Dogs and horses that `bind` animates already
use [measured gaits](gaits.md).
