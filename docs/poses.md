# Animate a character from key poses

Write the key poses of a performance in a JSON file and let `poses`
fill in the motion. A film reads the sheet at run time, so you can
change a pose and render again without compiling. Joints use the names
of your skeleton. Feet stay where they stand unless a pose moves them.

[Mannequin](../examples/rig/mannequin.goose) crouches, jumps and waves
from [one sheet](../examples/rig/mannequin.json).
[Play bow](../examples/rig/playbow.goose) drives the Footfall dog and cat
from [another](../examples/rig/playbow.json).

![A plain figure crouches, launches, jumps, lands and waves. Below it a greyhound stands, lifts a forepaw and bows.](gallery/poses.png)

## Make a first change

```sh
./goose-shot new films/figure.goose rig/mannequin --with-assets
./goose-shot motion films/figure.goose --atlas build/figure.png
```

Open `build/figure.png` for the key poses. Edit
`examples/rig/mannequin.json` in the new project and run the second line
again with a new image name. Work in this order:

1. Name the poses that tell the story. Start with the extremes and the
   contacts, then set their frames with `at`.
2. Place the body with `move` on the pelvis. Planted legs bend to follow.
3. Turn the chest and head against the pelvis to keep the balance.
4. Send hands to a point with `reach` instead of guessing at angles.
5. Run [`motion`](motion.md) and fix what it lists before polishing.

## Write a sheet

```json
{
  "version": 1,
  "fps": 30,
  "plant": ["FootL", "FootR"],
  "poses": [
    {"at": 0, "name": "stand"},
    {"at": 12, "name": "crouch",
     "move": {"Pelvis": [0, -0.2, -0.05]}, "turn": {"Chest": [20, 0, 0]}},
    {"at": 24, "name": "point",
     "move": {"Pelvis": [0, 0, 0]}, "turn": {"Chest": [0, 0, 0]},
     "reach": {"HandR": [0.4, 1.5, 0.4]}}
  ]
}
```

| Field | Meaning |
| --- | --- |
| `version` | Always 1. |
| `fps` | Frames per second of `at` and `length`. It can differ from the film's rate. |
| `length` | Last frame. Defaults to the last pose. A loop needs a length beyond the last pose. |
| `loop` | Repeat the sheet and blend the last pose into the first. |
| `plant` | Hands or feet that hold their place while the body moves. |
| `poses` | Poses in time order. |

Each pose accepts these fields:

| Field | Meaning |
| --- | --- |
| `at` | Frame of this pose. |
| `name`, `note` | A label for `copy`, `mirror` and error messages, and a comment for the next reader. |
| `turn` | Degrees around the joint's x, y and z axes. On both rigs positive x tips the front down and swings a hanging limb back. |
| `move` | Offset in the joint's parent space. For a planted foot it is an offset along the world axes. |
| `reach` | World-space point for a hand or foot. `null` lets go. |
| `copy` | Start from an earlier named pose. Fields in this pose replace the copied ones. |
| `mirror` | The same with left and right exchanged. |
| `blend` | How the motion leaves this pose, listed below. |

A pose lists only what changes. A joint that is missing passes smoothly
through this frame on the way to its next key. Repeat its value to hold
it. The first pose sets every unlisted joint to rest.

`flow` is the default and passes through a pose without stopping unless
the motion turns back there. `smooth` stops at both ends. `out` starts
fast and settles, `in` starts slowly and leaves fast, `linear` keeps one
speed and `hold` stays until the next pose. Use `in` on the way down to
a landing and `out` after a launch.

Unknown fields, joints and poses are errors. The message names the pose
and lists the joints the skeleton has.

## Read it in a film

Declare a `poses::Sheet` outside `draw` and call
`poses::open(sheet,path,names)` in `main`. The names follow the order of
the skeleton's joints. In `draw`, build the skeleton at rest, call
`poses::apply` with the time in seconds, and stop on
`Report.message`. `Report.residual` gives the largest distance in metres
between a hand or foot and its goal. A goal beyond the length of the
limb leaves a residual. List the sheet as a runtime input when you
[isolate the film](sandbox.md) or build it from a
[manifest](assets.md).

`Sheet.scale` converts `move` and `reach` to metres. Set it to the
shoulder height to share one sheet between animals of different sizes.

## Bow, stretch and crouch on four legs

Compare these poses with a photograph from the side. A dog that
[stretches](https://www.flickr.com/photos/31579588@N00/3018698244) or
[bows](https://www.flickr.com/photos/51035597937@N01/3604759449) reaches
far ahead, and its forearm and wrist form one line that slopes down to a
flat paw.

- Move the forepaws forward by about half a shoulder height before
  lowering the chest. Paws left under the shoulders force the leg to fold.
- `poses::apply_quad` keeps the wrist of a planted foreleg in line with the
  forearm as the paw reaches ahead or the elbow folds. A paw lifted by its
  own `move` hangs from a bent wrist. The change is complete at 0.15
  shoulder heights.
- Lift one forepaw at a time and give each step about seven frames at 30 fps.
  Faster steps snap at the wrist in [`motion`](motion.md).

## Add a pose to a gait

Poses add to the skeleton's current motion. Apply the gait first and the
sheet second. For a [quadruped](quad.md) use `poses::apply_quad`, and
pass the ankle ratios the gait used so that its feet keep their places.
This walking dog looks to its left.

```goose
import shot from "../src";

var sheet = poses::Sheet {};

fn draw(s: Scene&, f: Frame) {
    let shape = quad::dog();
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    if err != "" { fail(err); }
    let gait_report = gait::pose(actor,ids,shape,f.time,gait::walk(shape));
    var ratios: f32[4] = [0;4];
    for i in 4 { ratios[i] = gait::swing_leg(shape,i,gait_report.feet[i]).ratio; }
    let r = poses::apply_quad(actor,ids,shape,sheet,f.time,ratios);
    if r.message != "" { fail(r.message); }

    var bone = Mesh {};
    sphere(bone,0.03*shape.fore.height,2);
    let id = add_mesh(s,bone);
    let mat = add_material(s,Material {});
    for j in actor.joints { instance(s,id,Transform { translation:j.world.translation },mat); }
    s.camera = Camera { eye:v(4,1,1.5),aim:v(0,0.5,0.2),ortho_height:1.6 };
    s.environment = rgb(0.7);
}

fn main() {
    let problem = poses::read(sheet,
        "{\"version\":1,\"plant\":[\"ForeL\",\"ForeR\",\"HindL\",\"HindR\"],\"poses\":[{\"at\":0},{\"at\":20,\"turn\":{\"Neck\":[0,20,0],\"Head\":[0,35,0]}}]}",
        quad::labels(quad::dog()));
    if problem.message != "" { fail(problem.message); }
    film(Film { title:"Look left",frames:61,render:Render { width:360,height:270 } },draw);
}
```

A sheet does not simulate weight. Check the balance of a held pose and
the arc of a jump yourself. The pelvis should be over the feet at rest,
and a jump should rise and fall in equal times for equal heights.
Use a [body motor](body.md) for a limb that gives under a load and
[`gait::absorb`](gait.md#absorb-a-timed-impact) for a hit.
