# How dogs and horses move

[`bind`](bind.md) gives dogs and horses a walk, a trot and a gallop that
follow real ones. Each leg bone turns as it did in the animals below. The
feet are then placed on the ground and the legs adapt to the model. Shoulder
and thigh muscles swell as a leg takes the weight, and the belly and ribs
move with the steps.

![A walking horse in photos and as a model](gallery/horse-walk.webp)
![A galloping horse in photos and as a model](gallery/horse-gallop.webp)
![A galloping dog in photos and as a model](gallery/dog-gallop.webp)

## Use them in Goose

```goose
import shot from "../src";

fn main() {
    var dog = rig::Skeleton {};
    let shape = quad::dog();
    let ids,refused = quad::build(dog,shape);
    assert(refused == "");
    var steps = canine::trot(shape);
    steps.period *= 1.1; // a little lazier
    var trot = feline::Take {};
    assert(feline::stroll(trot,dog,shape,steps) == "");
    assert(feline::play(dog,trot,0.25) == "");
    print(trot.travel.z/feline::seconds(trot)," metres a second");
}
```

`canine` and `equine` each have `walk`, `trot` and `gallop`. They return a
`feline::Walk`, the same steps a [cat](feline.md) uses, fitted to the size
and the leg lengths of the shape.

| Field | Meaning |
| --- | --- |
| `stride`, `period` | Metres and seconds of one stride. A shorter stride swings the legs less |
| `duty`, `phases` | Share of the stride a foot is on the ground, and when each one lands |
| `supple` | How much the trunk sways, 1 for a cat and 0.25 for a horse |
| `head`, `tail` | Rise of the neck and of the tail's links |
| `bones` | The angles themselves |
| `paws` | The [outline of each bound paw](feline.md), used as the foot rolls off the ground |

To use an animal you filmed, see [footage](footage.md).

## What they are measured on

| Animal | Source | Used for |
| --- | --- | --- |
| Dog | Markers on six retrievers that walk, trot and gallop, from [Catavitello, Ivanenko and Lacquaniti 2015](https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0133936), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). We averaged their strides and kept 20 moments | All leg bones, footfalls, times, and the rise and fall of the trunk in the gallop. The front markers run to the toe tip, so we take the flat toes off at landing |
| Horse | Three plates of Muybridge's *Animal Locomotion*, 1887, public domain: [576](https://wellcomecollection.org/works/trjyv5sm) walk, [601](https://commons.wikimedia.org/wiki/File:Horse_Beauty_trotting_saddled_with_rider_(rbm-QP301M8-1887-601).jpg) trot and [626](https://wellcomecollection.org/works/uwc8xuuu) gallop. We marked the joints by eye | Leg bones, footfalls and the length of the stride |
| Horse | [Criollo horses](https://www.scielo.br/j/cr/a/78nBthf7XrxbTZFn6jjWJVt/?lang=en) 1.42 m tall | Seconds per stride in the walk and trot |

## How close they get

Mean difference of all leg bones from the marked photos, for two example
models, after the feet are placed.

| Move | Difference | Speed |
| --- | --- | --- |
| Horse walk, plate 576 | 7.6° | 2.1 m/s |
| Horse trot, plate 601 | 10.9° | 4.0 m/s |
| Horse gallop, plate 626 | 8.4° | 13.3 m/s |
| Dog gallop, [plate 707](https://wellcomecollection.org/works/x353z8n2) | 12.8° | 5.8 m/s |

The speeds are for a horse 1.41 m and a dog 0.55 m tall at the withers. That
dog also walks at 1.3 m/s and trots at 2.2 m/s. Plate 707 shows another
dog that had no part in the tables, in only seven photos.

## What is not measured

- The bend of the back is set by eye. The rider hides the horse's.
- Near and far legs look alike in the gallop photos, so which of the two
  leads is our reading of the silhouettes.
- The time of a galloping horse's stride, 0.42 s, is chosen to give a
  plausible speed.
- A dog's paw has no marker between wrist and toe tip. We work out that
  bone from both. In the greyhound gallop, the distance from the ball to
  the toe tip is about 70% of the distance from the wrist to the ball.
  The full paw bears weight before the wrist lifts and the toes leave.
  The elbow comes back about five degrees to fit the running pose.
- The neck stays near the angle it has when the animal stands, a little lower
  at a run. It gives up to 11 degrees either way to steady the head. The head
  rises and falls with the rest of the shoulders' motion.
- Tails, heads and the sway of the trunk are ours. So are the muscles, and
  the way a dog's toes hang slack while its paw is in the air.

A gait fits animals built like these. A cow, a deer or a fox gets by with
the nearest one, but a real film of it is better. The [dog](../src/canine.goose)
and [horse](../src/equine.goose) tables and their
[test](../tests/gaits.goose) are short files.
