# Measure a Footfall gallop

The [checker](../tests/run_export.py) reads the animated GLB and compares its
footfalls with observed landings and releases. It needs Python 3.9 or later
and the checkout's test helpers. An existing export can be checked offline
without starting Goose or a 3D application.

## Try a running cat

Run from the checkout root. Export the entire [Footfall](footfall.md) clip
with its original scale, root travel and 60 Hz clock. This example uses a
left lead to match the recorded cat.

```sh
./goose-shot rig/footfall --set animal=1 --set gait=3 --set stage=0 --set lead_left=1 --export-animation build/cat-run.glb
python3 tests/run_export.py cat build/cat-run.glb --lead-left
python3 tests/run_export.py cat build/cat-run.glb --lead-left --json > build/cat-run.json
```

Choose the animal and lead independently of the filename.

| Film setting | Checker argument | Expected keys per stride |
| --- | --- | ---: |
| `animal=0` | `dog` | 18 |
| `animal=1` | `cat` | 18 |
| `animal=2` | `horse` | 27 |

The default is a right lead. The leading forefoot lands last in the fore
pair. Use `--lead-left` for exports made with `lead_left=1`. Reversing the
lead swaps the timing of both pairs. The dog and cat land on opposite
leads at the hips and shoulders. The horse uses the same side at both.

## Read the result

Each row in `cycle` gives one sampled pose. Key zero is the first hind
strike. For example, on the left-lead cat, compare keys 9 and 16 for reach
and gathering. All 241 keys contribute to the contact and drift checks.
The shape profile takes the median at each phase over complete strides.

| Field | How to read it |
| --- | --- |
| `feet` | Each foot's first planted key and first clear key. A positive timing difference is late. Duty is the fraction of a stride in contact. |
| `flights` | Consecutive samples with all feet clear. A gathered flight ends at a hind strike. An extended flight ends at a fore strike. |
| `min_ground_m`, `max_slip_m` | Lowest foot vertex relative to the floor and greatest displacement of a sole vertex during one hold, in metres. |
| `withers_m` | The height H of the upper shoulder contour, measured above the chest during fore support. |
| `span`, `crossover` | Side-view separation between the outermost toes and the signed distance from the rearmost fore toe to the foremost hind toe. Positive crossover means a hind toe has passed a fore toe. Both are in H. |
| `arch`, `clearance` | Mid-back rise above the tail-root to withers chord and the height of the lowest foot vertex, in H. |
| `comparison` | The reference image, nearest exported key, observed value, measured value and signed difference in H. |

The checker composes the exported joint transforms, compares the 25 skin
joints with their named sockets and applies the inverse bind matrices to
the coat. It measures each rigidly painted foot against the plane Y = 0.
A contact requires the lowest point to lie within 0.001% of the bind
shoulder height of the ground, with the entire sole flat to twice that
tolerance. Slip during a hold must stay below 0.004% of bind height.

The toe marker is the centroid of the forward tip, within 2% of bind
shoulder height of the foremost vertex. To measure back rise it blends
the weighted skin and samples the upper outline above the tail insertion,
the chest and their midpoint along +Z. Each sample uses a narrow band
within 2.25% of bind shoulder height of the requested position. Rise is
the signed perpendicular distance of the middle sample above the chord.

## Match the references

| Source | First hind strike | Observed period | Use |
| --- | ---: | ---: | --- |
| [Greyhound in slow motion](https://commons.wikimedia.org/wiki/File:Slow_motion_of_running_greyhound.webm) | 217 | 79 images | Timing and silhouette |
| [LaSOT](https://huggingface.co/datasets/l-lt/LaSOT), `cat-9` | 1638 | 79 images | Timing and silhouette |
| [UVG Jockey](https://ultravideo.fi/dataset.html) | 402 | 53 images | Timing |
| [Muybridge racehorse](https://commons.wikimedia.org/wiki/File:Muybridge_race_horse_animated.gif) | 3 | 15 images | Silhouette |

Use the numbered LaSOT images directly, for example
`cat-9/img/00001597.jpg`. Count the greyhound WebM and historical GIF from
zero. In the JSON, `source_frame` and `source_error` give the observation
and its uncertainty in source images. A release denotes the first clear
image after support. For example, the trailing fore hoof in Jockey still
touches the ground at frame 431, so its release is 432 ±2.

For each reference, subtract its first hind strike from the source image
number and wrap the result into the observed stride. Divide by the observed
period and multiply by the exported keys per stride. The checker allows
one rendered key for sampling plus each event's annotation uncertainty
converted to rendered keys. For example, cat image 1597 is 38 images into
the wrapped cycle, or 8.66 keys. The shape comparison uses key 9.

The greyhound and cat playback rates cannot establish physical speed.
The UVG horse covers 53 frames at 120 Hz, about 0.442 seconds. The horse
export uses 0.45 seconds. The historical sequence supplies a separate
side-view comparison. Camera angle, occlusion, body proportions and the
placement of a toe within the fur affect the measured silhouette. Use
shape differences to guide inspection. A positive clearance at one key
does not measure the duration of a flight between keys or the force of a
landing.

The command exits with an error for a wrong actor or lead, lost or slipping
contacts, an inconsistent stride clock, or a mistimed footfall. A useful
negative control is a trot exported with the same settings.

```sh
./goose-shot rig/footfall --set animal=1 --set gait=2 --set stage=0 --export-animation build/cat-trot.glb
python3 tests/run_export.py cat build/cat-trot.glb
```

The last command should exit 1. The [regression cases](../tests/run_checks.py)
also lift one foot in its inverse bind matrix while preserving every animation
key, then check a separate sideways displacement during stance.
