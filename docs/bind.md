# Give a standing model a skeleton and a walk

`bind` finds the joints of a person or a four-legged animal inside a
plain GLB, attaches the surface to them and exports the first steps.
It works on a [carved model](carve.md), a scan or a sculpture.

![A carved tabby walking over wooden planks](gallery/cat-walk.webp)

```sh
./goose-shot carve docs/gallery/carve-sheet.jpg --height 0.5 --out build/tabby.glb
./goose-shot bind build/tabby.glb --out build/tabby-walk.glb --proof build/tabby-walk.png
./goose-shot motion build/tabby-walk.glb --clip 0 --loop
```

Binding takes about two seconds and the proof another ten. The new GLB keeps
the materials and textures and adds a named skeleton with skin weights.
A dog or horse gets the clips `Walk`, `Trot` and `Gallop`, with legs that
move [as measured on real ones](gaits.md). A cat gets `Walk`, `Trot`, `Run`
and a `Leap` onto a shelf. All of them get [muscles, breath and
weight](feline.md) in the motion, as 12 extra joints. Each animal loop holds two strides. A person gets `Walk`, one
stride that loops.

## Prepare the model

- Stand it on its feet with +Y up, facing +Z. If it faces another way, the
  command names the `--turn` to add.
- Put all feet on the floor, with left and right side by side. A model
  frozen in mid-stride is refused, or gets a stiffer run.
- Hold a person's arms away from the body, anywhere from a slight angle to
  a T-pose.
- Close the surface. Several closed parts may overlap.
- Use its real size in metres. Small animals take quick, short steps, so a
  cat modelled as tall as a horse moves like a horse.

| Option | Use |
| --- | --- |
| `--like` | `dog`, `cat` or `horse`. It decides the joint positions, the gaits and how far the wrists and hocks fold. By default a short muzzle means cat and a long one dog. Always name a horse, or anything else with hooves. |
| `--turn` | Degrees to turn the model until it faces +Z. |
| `--clips` | Any of `walk,trot,run,leap`. The default is everything the model can do. `gallop` is another word for `run`, and only a cat can `leap`. |
| `--shelf` | How many metres a cat leaps up. By default 2.6 times its shoulder height. |
| `--stride` | A `stride.json` [traced from a film](footage.md). Adds a clip with those steps. |
| `--in-place` | Keep the hips over one spot. Use this in a game that moves the character, at the reported `speed`. Without it the clip travels. A leap always does. |
| `--proof` | A PNG with six moments of the first clip. |
| `--detail` | Cells over the height, 150 by default. Raise it for thin legs or a narrow gap between the arms and the body. |

Exit codes are 0 for a pass and 2 for bad input or a refusal. Agents can
use `shot_bind` over MCP.

## Read the report

`joints` lists the position of every joint in the model's space. For
each clip you get the `stride` in metres, the `speed` in metres per
second, and `miss`, the farthest a foot on the ground strays from its
footprint. `check` is a finished [motion review](motion.md) command that
includes the frames where each foot lies flat and must stay still. Above
1.25 m the allowed slide grows with the model. Run it, then look at
the proof and play the file.

On a dog or cat the ball and toes share the ground. As the wrist lifts,
the contact moves towards the tip. `bind` measures each paw's outline and
rolls it along the ground. It keeps the solver's keys (about 240 per
second) so long toes still clear the floor between frames. If you reduce
the keys on import, check push-off from the side in slow motion.

A leap has the front `edge` of its shelf instead of a stride. [Put a shelf
there](feline.md#start-from-any-cat-model).

`Pelvis` is the root. It carries the travel and the small rise and fall of
each step.

## How close it gets

We bound models whose joints we know and compared, in percent of the
model's height. Necks and tails can bend anywhere, so they are left out.

| Model | Farthest joint |
| --- | --- |
| Footfall dog | 2.4 |
| Footfall cat | 2.2 |
| Footfall horse | 1.7 |
| Mannequin | 1.6 |
| The same mannequin, carved from eight drawings | 2.5 |
| Simple figures with arms from 11° to a T-pose | 2.7 |

On a dog, `bind` follows the centre of each front leg down to the pad.
If the paw slopes forward it places the wrist lower and the ball farther
forward. The [binding test](../tests/stance_animals.goose) checks both
joints against the model within 1% of shoulder height.

We also bound four cats, two dogs and a horse. All 25 clips pass the motion
review. To see how close they come to a real animal, put them
[beside a film](footage.md#compare).

## What it can't do

- Two or four feet only. Birds count as people without arms and are
  refused. So are insects, tables and anything lying down.
- Fingers, ears, a jaw and eyes get no joints.
- A skirt or a long coat that reaches the knees hides the legs. Bind the
  body first, then [drape the cloth](garment.md).
- The surface bends where it is. A crease or web that the carver left
  between an arm and the body will stretch when the arm swings.
- A person can only walk. For other actions write [key poses](poses.md) or
  [retarget a clip](retarget.md).

## Use it from Goose

`stance::bind` turns a loaded scene into a skinned one. Each visible
instance contributes its own rest mesh. Its authored tangents follow the
placement and the optional turn, including mirrored placements. `stance::plan`
picks steps the body can take, and you can change them before you pose
it. This makes the tabby creep, with shorter and slower steps. For its
full range of moves use [`feline`](feline.md) instead.

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    let unread = load_scene(scene,"build/tabby.glb");
    if unread != "" { fail(unread); }
    var actor = rig::Skeleton {};
    var fit = stance::Fit {};
    let refused = stance::bind(scene,actor,fit,stance::Like.Cat);
    if refused != "" { fail(refused); }

    var act,issue = stance::plan(actor,fit,stance::Gait.Walk);
    if issue != "" { fail(issue); }
    act.steps.stride *= 0.6;
    act.steps.period *= 1.8;

    var times: f32[>..] = [];
    var poses: Transform[>..] = [];
    for k in 49 {
        let time: f32 = act.steps.period*k/48.0;
        let moment = stance::perform(actor,fit,act,time);
        assert(moment.message == "" && moment.miss < 0.001);
        times.push(time);
        for &node,i in scene.nodes {
            if i >= actor.joints.len { poses.push(node.local); continue; }
            let p = rig::combine(actor.joints[i].bind,actor.joints[i].delta);
            poses.push(Transform { p.translation,p.rotation });
        }
    }
    let saved = save_actions(scene,"build/tabby-creep.glb",times,poses,[ActionRange { "Creep",0,48,0,true }]);
    if saved != "" { fail(saved); }
}
```

The joints come first in `scene.nodes`, in skeleton order. For an animal
`fit.animal` is the measured [quad::Shape](quad.md) and `act` holds a
[gait](gait.md) or a [gallop](gallop.md). For a person `fit.person` is a
[body::Shape](body.md) and `act.person` a `body::Walk`.

## Walk any biped

`body::walk` works without a model. Give it the shape you built and the
underside of the foot, measured from the ankle.

```goose
import shot from "../src";

fn main() {
    var actor = rig::Skeleton {};
    var shape = body::adult(1.75);
    shape.arm_spread = 0.1;
    let ids,err = body::build(actor,shape);
    assert(err == "");
    let walk = body::walk(shape,body::Sole { height:0.07,toe:0.18,heel:0.05 });
    for frame in 60 {
        let r = body::pose(actor,ids,shape,frame/30.0,walk);
        assert(r.message == "" && !r.limited);
        if frame%15 == 0 { print(r.travel," m, left foot down ",r.feet[0].planted); }
    }
}
```

The foot lands on its heel, stays flat while the body passes over it and
leaves from the ball. `flat` is true while the ankle itself holds still.
`push` and `land` set the angles, `arms` the swing and `spread` keeps the
hands clear of a wide body.

The [solver](../src/stance.goose) fills the model with cells, follows each
leg up from the floor and each arm up from the hand, and places the
joints by proportions measured on our own [animals](footfall.md). The
[walk](../src/body_walk.goose), [binding](../src/stance_bind.goose) and
[arm weights](../src/stance_skin.goose) are separate. Tests cover
[people](../tests/stance.goose), [animals](../tests/stance_animals.goose)
and the [command](../tests/bind_cli.py).
