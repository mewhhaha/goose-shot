# Make a cat walk, run and leap

The legs bend as a real cat's do: every bone follows angles measured on
walking cats or traced from photographs of a running one. Forces do the
rest. The paws carry the cat's weight, and the trunk rises and falls with
their push. Muscles swell with the force they make, the belly and thighs swing behind
the bones, the ribs breathe and the heart speeds up with the work.

![A carved tabby walking over wooden planks](gallery/cat-walk.webp)
![The same cat in a flat run, its back folding and opening](gallery/cat-run.webp)
![The cat aims, crouches and leaps onto a shelf](gallery/cat-leap.webp)

## Start from any cat model

[`bind`](bind.md) gives a standing cat these moves in one command. This
cat comes from eight [drawings](carve.md).

```sh
./goose-shot carve docs/gallery/carve-sheet.jpg --height 0.5 --out build/tabby.glb
./goose-shot bind build/tabby.glb --like cat --shelf 0.6 --out build/tabby-moves.glb --proof build/tabby-moves.png
```

The GLB holds the clips `Walk`, `Trot`, `Run` and `Leap`. `--shelf` sets
how many metres the cat leaps up, between 0.8 and 4.2 times its shoulder
height. The report gives the front `edge` of that shelf. Put your own
shelf there, with its top at that height, and the paws land on it.
The forelegs open over the last four frames before contact at 60 fps.
On a low hop the cat keeps a little bend in its elbows as it drops.

| In the report | Meaning |
| --- | --- |
| `leaves`, `lands` | Seconds when the hind paws leave the floor, and when the forepaws and hind paws touch the shelf |
| `speed` | Metres per second. For a leap, at the moment it leaves the floor |
| `push` | Strongest push into the ground, in body weights |

## Write a move in Goose

Work a move out once, then ask for any second of it. Seeking gives the
same pose in any order, so frames can render in parallel.

```goose
import shot from "../src";

fn main() {
    var cat = rig::Skeleton {};
    let shape = quad::cat();
    let ids,refused = quad::build(cat,shape);
    assert(refused == "");
    assert(feline::build(cat,shape) == ""); // muscles, ribs and belly

    // A slower, longer-legged stroll than the usual one.
    var steps = feline::walk(shape);
    steps.period *= 1.3;
    var walk = feline::Take {};
    assert(feline::stroll(walk,cat,shape,steps) == "");
    assert(feline::play(cat,walk,2.5) == "");
    print("after 2.5 s the hips are at ",cat.joints[ids.pelvis].world.translation.z," m");

    var run = feline::Take {};
    assert(feline::stroll(run,cat,shape,feline::run(shape)) == "");

    var leap = feline::Take {};
    let flight = feline::spring(leap,cat,shape,feline::Leap { shelf:0.6,look:1.2 });
    assert(flight.message == "");
    print("put the shelf's edge at ",flight.edge.y," m high and ",flight.edge.z," m ahead");
    print("land the sound at ",flight.fore," s");
}
```

| Function | What it works out |
| --- | --- |
| `feline::walk`, `feline::trot`, `feline::run` | Steps for this cat's size. Change `stride`, `period`, `duty` or `phases` before you pass them on |
| `feline::read_stride` | Steps traced from [your own film](footage.md) |
| `feline::paw_rolls` | How far each paw rolls as it tips forward. On a bound cat or dog, assign `feline::paw_rolls(shape,scene.bind_vertices[..])` to `Walk.paws` or `Leap.paws` before making the move |
| `feline::stroll` | A loop of two strides. It shortens the steps for legs that can't reach that far |
| `feline::spring` | One leap. `look` is the time spent aiming, `lean` tilts the launch forward and `gap` starts it farther from the shelf |
| `feline::play` | The pose at any second |

A `Take` also keeps what caused each pose. `force` has the push of every
paw in body weights, `down` tells which paws hold still and `vitals` has
the heart rate and the breath. Time footsteps, dust or panting with them.

The [binding tool](bind.md#read-the-report) measures the paws for you.
If you animate a bare skeleton, the foot pivots about the toe at the
distance given by `Walk.toes`.

For a move of your own, fill a `feline::Stance` with a trunk and four
paws and call `feline::set`. Call `feline::settle` after each step of
time to let the flesh follow. An impossible leap or a leg that can't
reach returns a message and leaves the take unfinished.

## What the moves are measured on

| Move | Source | This cat |
| --- | --- | --- |
| Walk, leg bones | 7 to 10 cats at 0.64 m/s, from [Rahmati 2025](https://par.nsf.gov/servlets/purl/10656748) and its [data](https://github.com/smarahmati/Cat-FullBody-Neuromechanics) | 0.57 m/s. Mean angle difference across the three segments of each leg is 4° |
| Walk, rise and fall | 21 mm at the shoulders and 17 mm at the hips in the same cats | 23 and 19 mm |
| Order of the paws | [Gálvez-López 2011](https://gwern.net/doc/cat/psychology/2011-galvezlopez.pdf) | Hind paw, then the forepaw on the same side 20% of a stride later |
| Run, legs and back | Traced by us from 14 photos of one cat in [Muybridge's plate 720](https://wellcomecollection.org/works/prqxj7y6) | Mean angle difference across the three segments is under 5° on each hind leg and 6° on each foreleg. The back folds 50° and opens to 5° the other way |
| Run, speed and stride | Gallops in [Halbertsma 1983](https://repository.tudelft.nl/file/File_ccd28bb0-3eaa-4fed-b37d-98d758c1aa56) near 3.1 m/s, 1.15 to 1.2 m | 2.32 m/s, 0.82 m. Its legs are shorter |
| Leap, take-off | 3.4 m/s for [18 cats](https://www.rossmanchance.com/iscam2/data/CatJumping.txt) at full effort, after a push of [about 150 ms](https://pubmed.ncbi.nlm.nih.gov/7241037/) | 3.15 m/s and 108 ms onto a 60 cm shelf |

"This cat" is the carved tabby above, bound at 0.5 m including the tail.
Its run follows Muybridge. For Milla's running stride, with a higher tail and
more time between hind landings, use [Footfall](footfall.md#render-and-export). In the air its trunk falls at
9.81 m/s². On the ground the legs push and never pull.

The trot bends like the walk, over longer and quicker steps. We found no
measurements of a cat landing on a shelf, or of its tail and its haunches
as it takes aim. In the air the legs fold as they do in the run. The
muscles are ours: their size is chosen by eye, their timing follows the force.

## Check your own

Run the `check` command that `bind` prints for each clip. The tabby and
three other cats pass all four. Then look at the frames. A review
finds slips and snaps, but it can't tell whether a move looks like a cat.

Put any clip [next to a film of a real cat](footage.md) to see where it
differs, or give your cat the steps from that film.

The leap needs a cat's joints from `bind` or `quad::cat()`. Dogs and horses
have their own [walk, trot and gallop](gaits.md), with the same muscles,
belly and ribs. The skin has no fur that
slides and no claws that come out. One breath is fitted to each pair of
walking strides so the loop closes.

[Poses](../src/feline.goose), [steps](../src/feline_moves.goose),
[leg angles](../src/feline_track.goose), [run](../src/feline_run.goose), [leap](../src/feline_leap.goose) and
[flesh](../src/feline_flesh.goose) are separate files, covered by one
[test](../tests/feline.goose).
