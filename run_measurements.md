# Measure a Footfall gallop

[Use the interactive comparison](https://mewhhaha.github.io/goose-shot/footfall.html#comparison).
Choose a frame in **Match a pose** to load the matching side view,
then step forward or backward through the stride. Orange dots mark
the points on the skinned mesh used in the calculation. The dotted
line across the back joins the two outer samples. The back rise is
the signed distance from that line to the middle sample. A negative
value means the middle falls below the line.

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
strike. For example, on the left-lead cat, compare keys 9 and 0 for reach
and gathering. All 241 keys contribute to the contact and drift checks.
The shape profile takes the median at each phase over complete strides.

| Field | How to read it |
| --- | --- |
| `feet` | Each foot's first planted key and first clear key. A positive timing difference is late. Duty is the fraction of a stride in contact. |
| `flights` | Consecutive samples with all feet clear. A gathered flight ends at a hind strike. An extended flight ends at a fore strike. |
| `min_ground_m`, `max_slip_m` | Lowest foot vertex relative to the floor and greatest displacement of a sole vertex during one hold, in metres. |
| `withers_m` | The median shoulder outline height H during fore support. |
| `paw_drop` | Vertical distance in H from the wrist of the front leg that lands second to its toe tip. |
| `span`, `crossover` | Side-view separation between the outermost toes and the signed distance from the rearmost fore toe to the foremost hind toe. Positive crossover means a hind toe has passed a fore toe. Both are in H. |
| `arch`, `clearance` | Mid-back rise above the tail-root to withers chord and the height of the lowest foot vertex, in H. |
| `tail_lift` | Signed height of the greyhound's white tail tip above its root, in H. |
| `tail_drop`, `tail_reach` | Vertical drop and backward reach from the visible rump to the centre of the cat's tail tip, in H. |
| `rump_rise` | Height of the top of the cat's rump above its withers, in H. A negative value places the shoulders higher. |
| `comparison` | The reference image, nearest exported key, observed value, measured value and signed difference in H. |

The checker composes the exported joint transforms, compares the 25 skin
joints with their named sockets and applies the inverse bind matrices to
the coat. It assigns each vertex to its strongest joint for measurement
and applies all of its skin weights when posing it. Each foot is measured
against the plane Y = 0. Only its flat sole must be rigid.

A contact requires the lowest point to lie within 0.001% of the bind
shoulder height of the ground. The entire sole must land flat to twice
that tolerance. The horse can then lift its heel over the planted toe.
For each tilted hoof, reconstruct the patch by rotating its landing
positions about the original front edge. The distance from that prediction
to the skinned vertices must stay below 0.004% of bind height. On flat
soles compare each vertex directly to its landing position.

The toe marker is the centroid of the forward tip, within 2% of bind
shoulder height of the foremost vertex. To measure back rise it blends
the weighted skin and samples the upper outline above the tail insertion,
the withers and their midpoint along +Z. Each sample uses a narrow band
within 2.25% of bind shoulder height of the requested position. Rise is
the signed perpendicular distance of the middle sample above the chord.

For the dog and cat the shoulder contour is directly above Chest.
Exclude vertices driven mainly by the tail. A raised tail can project
directly above the rump and obscure its height. On
the bay horse that vertical crosses the neck. Instead, follow the skin
over the ridge between the shoulder blades. Its centre in
[`horse_barrel`](../studies/footfall_horse.goose) is at Z = 0.254 times
the height of the shoulder pivot. Take the average posed Z of the
dorsal points within 2.25% of that height on either side of the centre
and 4% of it from the midline, then sample the outline there. On this
horse the ridge gives H = 1.678 m and the neck gives 1.833 m. The
same 3.55 m span at key 11 would read 1.94 H using the neck.

## Match the references

| Source | First hind strike | Observed period | Use |
| --- | ---: | ---: | --- |
| [Greyhound in slow motion](https://commons.wikimedia.org/wiki/File:Slow_motion_of_running_greyhound.webm) | 217 | 79 images | Timing and silhouette |
| [Galloping cat](https://www.youtube.com/watch?v=XAJW-fq5qQs&t=4s), Milla | 114 | 68 images | Timing and silhouette |
| [UVG Jockey](https://ultravideo.fi/dataset.html) | 402 | 53 images | Timing |
| [Muybridge racehorse](https://commons.wikimedia.org/wiki/File:Muybridge_race_horse_animated.gif) | 3 | 15 images | Silhouette |

The greyhound and cat run toward screen right. Jockey runs toward screen
left in the closer side view. The historical GIF faces right. Measure
forward along the animal's path, +Z in the export. Use the numbered LaSOT
images directly, for example `cat-9/img/00001597.jpg`. Count the videos
and GIF from zero. See the [gallop guide](gallop.md#compare-with-moving-animals)
for source provenance and the anatomical limits of each preset.

In the JSON, `source_frame` and `source_error` give the observation
and its uncertainty in source images. A release denotes the first clear
image after support. For example, the trailing fore hoof in Jockey still
touches the ground at frame 431, so its release is 432 ±2.

For each reference, subtract its first hind strike from the source image
number and wrap the result into the observed stride. Divide by the observed
period and multiply by the exported keys per stride. The checker allows
one rendered key for sampling plus each event's annotation uncertainty
converted to rendered keys. For example, Milla’s first forepaw lands 34 images
after the hind strike, at image 148. At 18 keys per 68 images that
puts it exactly on key 9.

The greyhound and cat playback rates cannot establish physical speed.
The UVG horse covers 53 frames at 120 Hz, about 0.442 seconds. The horse
export uses 0.45 seconds. The historical sequence supplies a separate
side-view comparison. Camera angle, occlusion, body proportions and the
placement of a toe within the fur affect the measured silhouette. Use
shape differences to guide inspection. A positive clearance at one key
does not measure the duration of a flight between keys or the force of a
landing.

## Step through the footage beside the render

Use a local copy of one of the [recordings above](#match-the-references).
The [review script](../scripts/review_gallop.py) needs the Goose Shot
compiler setup and Python 3.9 or later. For video input it also needs
FFmpeg. Pick the command for your source.

```sh
python3 scripts/review_gallop.py dog /path/to/greyhound.webm
python3 scripts/review_gallop.py cat /path/to/Galloping-cat.mp4
python3 scripts/review_gallop.py cat /path/to/cat-9/img --second
python3 scripts/review_gallop.py horse /path/to/Jockey.mp4 --second
```

Open the new HTML file under `build/` in a browser. It contains reference
images from your local copy. Keep it private unless you have permission to
share it. The report works offline and needs no server. Use **Land** or
**Clear** to jump to a contact boundary, then the arrow keys to inspect
the images on either side. **Mirror recording** changes only its display.
Use **Full frame** for the original vertical framing of the greyhound.

The labels assume the named recordings in their original frame order.
Check that the image numbers and foot placements agree. Resampling or
dropping images breaks the alignment. For a trimmed video use
`--first-image 1450` if its first frame was LaSOT image 1450, for example.
For a JPEG directory keep the eight-digit names. Adding `--second` selects
[another observed stride](#check-another-stride).
Use `--output build/another.html` to keep multiple reports.

The review renders a full stride without shutter blur on the observed
lead. Repeated poses are expected. The nearest 60 Hz key can stay on
screen across several images of slow-motion footage. A landing can fall
between keys, so compare the feet just before and after each event.
**Play** repeats one stride containing the selected image. Use the
arrow keys to inspect every image, including the repeated endpoint.
The playback speed of the report does not measure the animal's speed.

## Compare observed and exported motion

These results use `gait=3`, `stage=0` and the default right lead. The cat
example above swaps both foot pairs to match the recording. To reproduce
the table, use the same commands with the corresponding animal index and
omit both `--set lead_left=1` and `--lead-left`.

Each pair of keys below gives touchdown and the first clear pose.
The last two columns compare all eight events with the reference.
The allowed timing error varies with how clearly each event is visible.

| Actor | ForeL | ForeR | HindL | HindR | Largest error in keys | Allowed error in keys |
| --- | --- | --- | --- | --- | ---: | ---: |
| Dog | 9–13 | 12–16 | 3–8 | 0–5 | 0.835 | 1.23–1.46 |
| Cat | 9–15 | 12–17 | 3–8 | 0–6 | 0.882 | 1.53 |
| Horse | 8–15 | 14–21 | 0–8 | 5–12 | 0.755 | 2.02 |

Each entry below gives the observed and exported percentages of a stride
in contact, in that order. The cat's sides are swapped to match the
default right lead. Each additional 60 Hz key changes duty by about
5.6 percentage points for the dog or cat and 3.7 for the horse.

| Actor | ForeL | ForeR | HindL | HindR |
| --- | ---: | ---: | ---: | ---: |
| Dog | 21.5 / 22.2 | 22.8 / 22.2 | 24.1 / 27.8 | 26.6 / 27.8 |
| Cat | 32.4 / 33.3 | 27.9 / 27.8 | 30.9 / 27.8 | 38.2 / 33.3 |
| Horse | 24.5 / 25.9 | 28.3 / 25.9 | 28.3 / 29.6 | 26.4 / 25.9 |

The dog has one sampled extended flight at key 8 and gathers in the air
at 16–17. The cat has an extended flight at key 8 and gathers in the
air at key 17. In Milla’s recording, the right hind toe appears to leave
the floor at 146 and the first forepaw lands at 148. Each pick is uncertain
by about two images. The horse has one flight at 21–26.

These checks cover the **241 authored keys**. A player interpolating the
local joint angles between those keys may move a planted foot slightly
below ground. Keep this default file for the checker. For a second clip
intended for slow playback, try [extra animation samples](interchange.md#export-a-transform-animation)
with `--animation-substeps 8` and inspect the result in the target engine.

The next table follows `comparison` in the JSON report. Each row samples
the nearest matching phase, which can differ from the pose of maximum
reach or tightest gathering. The last three columns use visible withers
heights H. Differences are calculated before rounding the displayed
values. The source measurements are approximate.

| Actor | Measurement | Source image | Key | Observed | Exported | Difference |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Dog | Paw drop | 161 | 5 | 0.320 | 0.317 | −0.003 |
| Dog | Paw drop | 168 | 7 | 0.209 | 0.203 | −0.006 |
| Dog | Span | 168 | 7 | 2.960 | 3.174 | +0.214 |
| Dog | Arch | 176 | 9 | −0.018 | 0.004 | +0.022 |
| Dog | Arch | 209 | 16 | 0.080 | 0.111 | +0.031 |
| Dog | Crossover | 209 | 16 | 1.120 | 1.128 | +0.008 |
| Dog | Crossover | 214 | 17 | 0.820 | 0.854 | +0.034 |
| Dog | Tail lift | 209 | 16 | 0.333 | 0.336 | +0.003 |
| Dog | Tail lift | 245 | 6 | −0.552 | −0.439 | +0.114 |
| Cat | Span | 115 | 0 | 0.248 | 0.282 | +0.035 |
| Cat | Arch | 115 | 0 | 0.064 | 0.162 | +0.098 |
| Cat | Tail drop | 115 | 0 | −0.321 | −0.483 | −0.162 |
| Cat | Rump rise | 115 | 0 | −0.028 | −0.213 | −0.185 |
| Cat | Span | 148 | 9 | 2.578 | 2.275 | −0.303 |
| Cat | Arch | 148 | 9 | 0.027 | 0.049 | +0.022 |
| Cat | Tail drop | 148 | 9 | −0.697 | −0.647 | +0.050 |
| Cat | Rump rise | 148 | 9 | 0.110 | 0.044 | −0.066 |
| Horse | Span | 9 | 11 | 2.200 | 2.185 | −0.015 |
| Horse | Span | 0 | 22 | 0.560 | 0.503 | −0.057 |
| Horse | Clearance | 0 | 22 | 0.220 | 0.158 | −0.062 |

**Dog.** The second forepaw [hangs down](https://mewhhaha.github.io/goose-shot/footfall.html#dog-161-paw_drop)
as the first extends, then [swings forward](https://mewhhaha.github.io/goose-shot/footfall.html#dog-168-paw_drop).
In the original video, count pixels down from the top. On image 161
the bend at the wrist is near (767, 1254) and the toe tip near (824, 1352).
On image 168 they are near (898, 1305) and (993, 1369).
Divide the two drops of 98 and 64 pixels by the [306 pixel shoulder
height](greyhound.md). Both landmarks are estimates through motion blur.

At full reach the hind paws point back after push-off. The distance
between the toe tips at image 168 is 3.174 H, about 7% longer than the
filmed span of 2.96 H. At image 209 the hind toes cross 1.128 H
past the front toes. Compare the turning greyhound's 1.12 H with
roughly 0.78 H in the sixth side exposure of
[Muybridge's Maggie](https://commons.wikimedia.org/wiki/File:Dog_Maggie_galloping_(rbm-QP301M8-1887-710).jpg).
Allow roughly 10–15% variation in projected greyhound lengths from the
turn, camera angle and changing shoulder height. The measured difference
at image 209 is under 1%. The white tip rises above the tail root in
the gather and falls below it on the next push. The [16 tail readings](greyhound.md)
give a mean absolute difference of 0.0582 H.

**Cat.** Both the table and browser use Milla’s left lead. In the
640 × 480 video, H is about 109 pixels during front support. The
[leg study](cat_measurements.md) also checks 189 individual toe, wrist
and hock positions using a fixed camera. The two comparisons reveal
different things. On key 9 the model reaches 2.275 H against Milla’s
2.578 H. The model also rounds its back more in the gather. Both cats
hold their tails up, giving a negative drop.

**Horse.** The table uses the historical side sequence. The modern UVG
frames crop part of the stride. Aligning the girth strap across nearby
views at frames 368, 423 and 477 suggests an extended span of 2.0–2.1 H
with roughly 0.15 H uncertainty. In frame 447 the gathered hooves span
about 137 pixels in a 431 × 242 view. The lowest hoof clears the ground
by about 24 pixels, judging by the adjacent planted frames. A projected
withers height around 250–265 pixels gives roughly 0.53 H of spread and
0.10 H of clearance. The saddle and crop make both estimates approximate.
The two recordings use different clocks. Jockey frame 447 maps to
key 23, where the model spans 0.4720 H and clears 0.1893 H. Historical
image 0 maps to key 22, where the model clears 0.158 H against the
historical 0.22 H. The two recordings disagree on how far the lowest
hoof rises.

Jockey frames 402 and 455 are 53 intervals apart. Over ten strides the
average is closer to 54 intervals, or 0.45 seconds at 120 Hz.

These silhouette estimates describe the recorded poses. Only the contact,
timing and motion checks determine the command's exit status.

## Trace the cat in 26 images

Use [Milla’s film and the 26 hand-marked images](cat_measurements.md)
to check where each paw goes. Use the same GLB with the older
[LaSOT sequence](https://huggingface.co/datasets/l-lt/LaSOT/tree/a97464600e8c1ab91eb91a47332a20732830585e)
to see how a second cat differs. That cat runs on grass with a low tail.

```sh
python3 tests/milla.py build/cat-run.glb
```

Run the [cat comparison](../tests/cat9.py) on the left-lead clip above.
Use `--json` to see which key matches each image.

```sh
python3 tests/cat9.py build/cat-run.glb
```

The [pixel coordinates](../tests/fixtures/cat9.csv) use the upper left
of each 480 × 360 LaSOT image as the origin. Read right and down as
positive. H is 87 pixels, the median of 11 shoulder heights during fore
support. Compare images through 1569 with the [additional stride](#check-another-stride)
and later images with the 79-image clock. Each observation uses the
nearest sampled key.

The tail starts at the back outline above the root. Measure down and
back to the centre of the dark tip. On the rig, use the centre of the
last rounded end in the tail profile, transformed by the final joint.
The tip falls below the rump in all 26 views. Picking the two endpoints
in the grass introduces roughly ±0.09–0.12 H of error. Camera angle and
the changing scale of the cat introduce further uncertainty.

| Measurement | Images | Mean absolute difference in H | Largest in H |
| --- | ---: | ---: | ---: |
| Tail drop | 26 | 1.1729 | 1.5755 |
| Tail reach | 26 | 0.5620 | 0.7670 |
| Back rise | 24 | 0.0255 | 0.0602 |
| Toe span | 24 | 0.3496 | 0.6202 |
| Rump rise | 24 | 0.1017 | 0.2597 |

Two images with missing toe and back landmarks contribute only to
the tail measurements. Rump rise measures the slope of the whole body
separately from the arch of the spine. The largest disagreement is
the tail. It stays below the hips in all 26 LaSOT views and above them
throughout Milla’s stride.

## Trace the horse in 52 images

Export the right-lead horse and compare the side view with
[UVG Jockey](gallop.md#horse) at 120 Hz. The
[checker](../tests/jockey.py) reads the exported skeleton and skin and
the [100 hand-picked pairs of landmarks](../tests/fixtures/jockey.csv).
It runs offline without the video. For a left-lead export, pass
`--lead-left` to the checker.

```sh
./goose-shot rig/footfall --set animal=2 --set gait=3 --set stage=0 --export-animation build/horse-run.glb
python3 tests/jockey.py build/horse-run.glb
python3 tests/jockey.py build/horse-run.glb --json > build/horse-angles.json
```

The coordinates refer to the full 960 × 540 frame, with the origin
at the top left. Count frames from zero. The first hind strike is
the start of each stride. Use frames 402 and 455 as anchors, then
extend the clock by 54 frames in either direction where the feet
leave the crop. Each row samples key
`27 × (image − start) / (end − start)` by interpolating projected
angles between neighboring 60 Hz keys.

- **Legs.** Pick the centre of the carpus or hock at `(x0,y0)` and the
  centre of the hoof wall at `(x1,y1)`. Jockey runs left, so
  `atan2(x0−x1, y1−y0)` measures forward swing from the downward
  vertical. On the export use the joint and the centre of the skinned
  vertices dominated by that hoof below 6.4% of shoulder pivot height
  in the bind pose. `fore1` and `hind1` touch down first in their pair.
  The second limb leads. Group observations by the preset's support
  windows. In the unsupported fore swing, fold covers the first 44%,
  unfold the next 24% and reach the last 32%.
- **Head.** Pick the eye and nostril centres in that order. Compare
  `atan2(y1−y0, x0−x1)` with the pitch of the exported head's forward
  axis. Subtract the mean of each nine-image stride from each series
  to remove the fixed angle between the facial ridge and the joint.
  This measures the nod independently of muzzle shape.

The table shows mean absolute differences from those 100 observations.
The first two columns of angles use the mesh from `ad01135` to isolate
the change in motion. The next column uses that revised motion on the
bay horse. Changes to hoof shape and weights shift its hoof centres.
The final column adds heel lift over a planted toe and adjusts recovery.

| Movement | Pairs | Earlier gallop | New motion | Bay horse | With toe pivot |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fore fold | 23 | 47.90° | 5.22° | 3.47° | 3.05° |
| Fore unfold | 7 | 6.97° | 5.30° | 5.88° | 5.93° |
| Long fore reach | 11 | 3.43° | 3.43° | 5.32° | 5.32° |
| Hock recovery | 31 | 9.07° | 4.28° | 5.01° | 5.18° |
| Support | 10 | 10.43° | 3.66° | 3.72° | 3.96° |
| Head nod | 18 | 2.25° | 1.20° | 1.20° | 1.20° |

The nine leading foreleg folds from keys 21 to 27 average 2.42° of
absolute error with the toe pivot. The largest change in either foreleg’s
projected angle is 17.49° per 60 Hz key. The front hoof turns farther,
up to 29.69° per key as its sole turns upward. The eye-to-nostril angle
spans 13.59° and 11.89° over the two nine-image samples. The exported
head spans 11.74° at the same phases.

These are fitting observations from one horse. Occlusion, perspective,
the rider and a few pixels of landmark uncertainty all affect the
comparison. A contact boundary can shift by about two source frames,
or one exported key. In image 460, the leading hind leg differs by
15.68°. In image 378 the trailing foreleg fold differs by 8.52°.

The limb angle and the pitch of the hoof are separate measurements.
Run `python3 tests/jockey.py build/horse-run.glb --shoes` for the
[26 heel-to-toe observations](gallop.md#compare-the-shoe-angles). The horse in the film
rotates its hooves much farther in the air, especially at the back.

## Try a negative control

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

## Check another stride

These additional observations use other strides in the greyhound
and Jockey recordings and a second cat in the LaSOT sequence.
The solver settings stay fixed. A single set of phases cannot reproduce
all the changes in relative foot timing.

Run the [timing check](../tests/footfall_strides.cjs) from the checkout
root with Node.js. It reads the [observations](site/footfall-reference.json)
and the browser's WebAssembly solver offline.

```sh
node tests/footfall_strides.cjs
```

Each pair below gives estimated touchdown and the first clear image.
Follow the toe against the turf through planting and roll-off. Count the
videos from zero and use the numbered LaSOT images. The lead is the last
forefoot to land. Side assignments are less certain in oblique views,
particularly as the greyhound turns.

| Recording and apparent lead | Successive landings | ForeL | ForeR | HindL | HindR |
| --- | --- | --- | --- | --- | --- |
| Greyhound, left | HindL 33 → 126 | 95–114 | 83–103 | 33–? | 46–65 |
| LaSOT `cat-9`, left | HindR 1494 → 1569 | 1525–1546 | 1510–1529 | ?–? | 1494–1516 |
| UVG Jockey, right | HindL 80 → 134 | 93–108 | 103–119 | 80–96 | 89–105 |

The dog's hind legs cross during release. The cat's far hind paw disappears
behind the near leg in grass. Those three boundaries are `null` in
`second.feet`. Exclude them and the landings used to set the clock.
That leaves **18 events**.

For the original observations, `source_origin` and `source_period` give
the first hind strike and stride length in source images. For each
additional stride, measure from the touchdown of `second.clock`. Divide
the image offset from `start` by `end - start`. On both leads the test
bisects each change of the solver's planted flag between 60 Hz keys.
It checks that reversing the lead swaps both foot pairs, then uses the
recorded lead and measures from the same foot as the recording. It also
checks that the solver's touchdown agrees with `second.clock_phase`,
the anchor used to align the recording offline.

The command prints both phases as fractions of a stride. The signed
difference `delta_pp` is solver minus observation in percentage points
of a stride. Positive means the solver is late. For example, the cat's
ForeL lands at (1525 − 1494) / 75 = 41.33% in the footage and
66.18% − 16.18% = 50.00% in the solver.

| Animal | Events | Mean absolute difference (pp) | Largest absolute difference (pp) | Event |
| --- | ---: | ---: | ---: | --- |
| Dog | 6 | 4.50 | 6.19 | HindR release |
| Cat | 5 | 10.43 | 16.57 | ForeR release |
| Horse | 7 | 3.36 | 6.41 | ForeR touchdown |

Allow roughly ±2 images per visible boundary, including the two landings
that define the stride. Allow ±3 for the cat's ForeL release as the paws
cross. Moving both landings together in the opposite direction to the
event gives the largest phase change, `uncertainty_pp`. That is ±4.30 pp
for the dog, ±5.33 pp for the cat (±6.67 at ForeL release) and ±7.41 pp
for the horse. These estimates describe visual uncertainty. The test
checks that the reported differences remain reproducible.

For the cat, the near forepaw lifts later in the solver than in LaSOT.
Another difference is the dog's interval from final hind release
to first fore touchdown. It spans (83 − 65) / 93 = **19.4%** of this
stride, roughly 14–25% allowing for annotation, versus **7.5%** in the
solver. A fixed timing pattern misses this variation through the turn.

## Check playback in Blender

The optional [Blender check](../tests/engine/footfall_blender.py) measures
the imported, deformed coat at stored keys and between them. Run it in a
fresh Blender background process with one or more GLBs. It uses
Blender’s bundled NumPy and also runs in Blender 5.3.1. These commands compare each default right-lead
run at 60 and 480 Hz.

```sh
for animal in 0 1 2; do
  for n in 1 8; do
    ./goose-shot rig/footfall --set "animal=$animal" --set gait=3 --set stage=0 \
      --set lead_left=0 --animation-substeps "$n" \
      --export-animation "build/run-$animal-$n.glb"
  done
done
blender -b --factory-startup -t 1 --python-exit-code 1 \
  --python tests/engine/footfall_blender.py -- build/run-[012]-[18].glb
```

Each `Footfall` line reports one file in JSON. The first stride starts at
frame 0 and ends at 18 for dog and cat or 27 for horse on the 60 Hz
timeline. Both exports use 32 equal intervals per frame, including every
stored key and midpoint. This gives 577 samples for dog and cat and 865
for horse.

All distances below are in millimetres. Minimum is the lowest coat
vertex along Blender’s world Z axis. Negative means below ground. Slide
is the largest horizontal displacement of a planted sole vertex from its
landing position. On the flat part of stance the check uses the whole
sole. As the heel lifts it follows the front edge of the horse's hoof.
Both endpoint keys of a hold must place the contact within 0.001% of
bind shoulder height of the ground.

| Animal | Hz | Minimum at keys | Slide at keys | Minimum between | Slide between |
| --- | ---: | ---: | ---: | ---: | ---: |
| Dog | 60 | −0.00028 | 0.00095 | −11.249 | 6.038 |
| Dog | 480 | −0.00028 | 0.00095 | −0.236 | 0.143 |
| Cat | 60 | −0.00014 | 0.00025 | −4.431 | 0.709 |
| Cat | 480 | −0.00014 | 0.00025 | −0.130 | 0.048 |
| Horse | 60 | −0.00061 | 0.00096 | −9.571 | 3.365 |
| Horse | 480 | −0.00083 | 0.00144 | −0.212 | 0.086 |

The check fails on a missing contact cycle, wrong strike order, or more
than 0.05 mm of penetration or slide at stored keys. Between-key values
describe the sampled playback. They can differ in another importer.
