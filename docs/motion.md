# Review an animation

`motion` reads the joints of a film or an animated GLB and lists faults
that are hard to see in a contact sheet. It needs no render. Start with
it after every change to a performance.

```sh
./goose-shot motion rig/mannequin --set stage=0 --planted FootL:0-20 --planted FootR:34-90
./goose-shot motion build/clip.glb --loop
```

Use `--clip 6` to review the seventh animation of a GLB. The reviewer
samples all joint tracks at the union of their stored key times. It
supports STEP, LINEAR and CUBICSPLINE translation, rotation and scale
on nodes with explicit transforms. It composes the axes of each parent
before measuring a planted foot or a local step in metres. It compares
the speeds between neighbours using their actual timestamps, so dropping
redundant keys on a smooth path does not create a jump. A movement
entirely between consecutive key times needs a rendered check.

The report is one JSON object. `status` is `pass` or `fail`. The command
exits 0 on a pass, 3 on findings and 2 when it cannot read the motion.

| Finding | Meaning | Usual cause |
| --- | --- | --- |
| `jump` | One frame covers far more than the frames beside it. | A bind pose in the first key, a flipped knee or a sharp corner in a curve. |
| `flash` | The joint leaves for a single frame and returns. | A state that is not cleared, or a wrong branch at a contact. |
| `slide` | A joint named with `--planted` left its place. | Body motion without inverse kinematics, or a target out of reach. |
| `bend` | An elbow or stifle of a four-legged animal folds below 30° or opens past 170°. Real cats use 54° to 151°. | A target too near or too far for the leg, or a leg driven by its paw alone. |
| `loop` | With `--loop`, the last frame differs from the first. | The range misses the frame that repeats the first pose. |
| `loop_speed` | The poses match but the joint changes speed or direction there, more abruptly than in the frames beside it. | An ease at the seam. |

Each finding has a joint, a frame and a size in degrees or metres.
`--planted JOINT` covers the whole clip and `--planted JOINT:A-B` covers
frames A to B. The limit is 5 mm. Change it with `--max-slide METRES`.
`--max-jump DEGREES` sets the smallest step to report, 6 by default. A
fast swing passes because its neighbouring frames are fast as well.
`bend` needs the joint names `ShoulderL`, `ElbowL`, `CarpusL`, `HipL`,
`StifleL` and `HockL`, or the same with `R`, which `bind` and `quad` use.
Change its limits with `--bend LEAST MOST`.

The rest of the report helps you direct the next change:

- `key_poses` lists the frames where the motion pauses or turns. Add
  `--atlas FILE.png` to render those frames of a film as one sheet, and
  `--poses N` for more or fewer of them.
- `holds` lists spans of 0.3 seconds or more with almost no movement.
- `joints` gives the start position, the lowest and highest point, the
  range in degrees and the fastest moment of every named joint. Elbows
  and stifles also have `bend_deg`, the least and most they open.

A pass means that none of these faults were found. It does not judge
timing, weight or anatomy. Look at the atlas and play the clip. Then
check [planted feet against the floor](qa.md#check-a-planted-pose-in-world-space),
[rendered movement](visibility.md) and the
[receiving engine](engine_checks.md). To see whether an animal moves like a
real one, put its clip [beside a film](footage.md#compare).

The [regression test](../tests/motion.py) builds small clips with one
fault each. The check also covers the [running cat](cat_measurements.md#read-the-current-fit),
whose wrist once turned 84° between two frames while every still
matched the footage.
