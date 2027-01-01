# Measure the greyhound’s tail through a stride

The white tip rises above the tail root as the hind paws swing forward.
It drops below the root as they push off. The exported dog follows that
change of direction, with a shallower drop late in the push.

## Repeat the comparison offline

Export the four-second right-lead gallop at 60 Hz. With an existing GLB,
only the Python command is needed. It uses the checkout’s
[run checker](../tests/run_export.py), the standard library and
[16 sets of pixel coordinates](../tests/fixtures/greyhound-tail.csv).

```sh
./goose-shot rig/footfall --set animal=0 --set gait=3 --set stage=0 \
  --export-animation build/dog-run.glb
python3 tests/greyhound.py build/dog-run.glb
```

Add `--json` for one row per source image. A positive `tail_lift` places
the tip above the root. The difference is the exported value minus the
recorded value, in withers heights (H).

| Source image | Key | Recorded | Exported | Difference |
| ---: | ---: | ---: | ---: | ---: |
| 209 | 16 | +0.3333 | +0.3336 | +0.0003 |
| 225 | 2 | +0.0915 | +0.0563 | −0.0352 |
| 230 | 3 | −0.1601 | −0.1025 | +0.0576 |
| 241 | 5 | −0.5000 | −0.3708 | +0.1292 |
| 245 | 6 | −0.5523 | −0.4355 | +0.1168 |

Across all 16 images the mean absolute difference is **0.0586 H**.
The largest is **0.1292 H** at image 241. These images helped fit the
tail curve. The comparison tracks changes to this take.

## How to read the points

The source is Supreme Chungus’s [*Slow motion of running greyhound*](https://commons.wikimedia.org/wiki/File:Slow_motion_of_running_greyhound.webm)
([CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)).
Count images from zero in presentation order at 30 Hz. The CSV records
hand-picked positions of the tail attachment and centre of the white tip
in the original 1080 × 1920 image. Pixels increase right and down from
the upper left. At image 194, the withers and the loaded forepaw at
x = 900 give H = 1399 − 1093 = 306 pixels. Each observation uses
`(root_y - tip_y) / 306`. The X coordinates help locate the landmarks.

The [contact clock](run_measurements.md) starts at right hind landing
in image 217 and repeats every 79 images. Wrap `(image - 217) / 79` into
one stride and take the nearest of 18 keys. Rounding can move the match
by up to 2.2 source images. The 16 observations use 14 distinct keys.
Slow playback gives no reliable measure of the original running speed.

On the dog, select the same tip vertices throughout the clip. Their bind
Z is less than the rearmost coat Z plus 1.7% of the bind shoulder height
(0.55 m). Average the skinned Y coordinates of those 23 vertices and
subtract the Y of `TailBase`. For each key take the median over 13 complete
strides. Divide by the median height of the withers during forepaw
support (0.551898 m).

The dog turns away from the camera, its apparent size changes and fur
partly hides the root. Allow roughly ±0.08–0.15 H for reading these
projected heights. This estimate describes the uncertainty of the picks.
A side view cannot establish the tail’s sideways sweep or joint angles.
