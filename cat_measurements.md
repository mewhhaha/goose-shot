# Check a running cat against side views

Compare the **exported coat** and the **underlying rig** separately.
A paw can land on the right frame while the wrist folds the wrong way.
A straight forearm can still look crooked if the skin pinches above the paw.

Export the standard four-second, 60 Hz left-lead clip as in
[Measure a Footfall gallop](run_measurements.md#try-a-running-cat). Run
these commands from the repository root with Python 3.9 or later.

```sh
python3 tests/cat_legs.py --self-test build/cat-run.glb
python3 tests/cat_fore.py --self-test build/cat-run.glb
python3 tests/cat_hock.py build/cat-run.glb
```

All three work offline and accept `--json`. A group reports the number
of observations, the mean absolute difference and the largest difference.
Distances use each source's own loaded withers height H. The last command
groups a second set of observations by phase.

## Where the measurements come from

The [leg picks](../tests/fixtures/cat9-legs.csv) cover 44 visible limb
poses in 27 frames of [LaSOT cat-9](https://huggingface.co/datasets/l-lt/LaSOT/tree/a97464600e8c1ab91eb91a47332a20732830585e).
The [forequarter cuts](../tests/fixtures/cat9-fore.csv) sample 44 stations in
seven frames. Use the original 480 × 360 images, one-based filenames and the
[existing phase alignment](gallop.md). Image coordinates start at the upper
left and increase right and down. Foreground here means the animal's
apparent right side. The camera moves above the grass. Its calibration and
physical cadence are unknown.

The observed H is 87 px, the median over 11 loaded frames ranging from
75 to 94 px. The checker uses the model's median loaded height and blends
the adjacent baked vertex positions at each observation. The timing,
projection and point selection all contribute to the differences.

### Wrist, hock and pad

Measure an apparent shaft, bend and toe only where the outline supports
that interpretation. Pitch runs from forward (0°) through down (90°) to
back (180°). A straight shaft has a 180° included angle. A long white mark
may contain more than one bone. Straight reaches give a terminal direction
without a distinct bend. Uncertain toe picks are marked `partial`.

For example, the near-ground corners in frames 1609, 1613 and 1617 are
only 4–7 px above ground. They show the white outline spreading into the
forepaw. Those rows are `pad_only`. They contribute no wrist angle.

Nine paws have measurements across the pad. Starting at the foremost
white edge near the marked toe, take vertical cuts 3–5 px and 9–11 px
behind that edge. Use the mean centre of each band to estimate pitch
over the six-pixel run. The rear band's mean full height gives the span.
One pixel of error can change this angle by about 9°. In the GLB,
height and pitch follow triangles touching a vertex dominated by the
terminal paw. The span includes the lower limb, so a shaft overlapping
the paw can make it larger.

### Chest and arm

Use the [marked withers](../tests/fixtures/cat9.csv) as the origin.
At each station in a visible patch of white coat, move from a marked
interior pixel toward grass. Interpolate the crossing of the darkest RGB
channel through 125. Avoid the harness and occluded areas. Frames 1597
and 1676 sample loading in successive strides.

The checker cuts the projected near-side coat into connected intervals.
`front` and `back` locate horizontal edges. `arm`, `belly` and `breast`
measure the underside on vertical cuts. `bridge` counts uncovered height
between 25 and 50 px below the withers in the reference scale. A missing
edge prints the offending station and produces `null` in JSON. The summary
counts only measured edges. A missing bridge counts as a full gap.

To reproduce the automatic cuts, install Pillow separately and use a local
copy of the original images. The pad tool retains the manually marked
landmarks from its input. JPEG decoding can affect subpixel crossings.

```sh
python3 tests/trace_fore.py /path/to/cat-9/img > build/cat9-fore.csv
python3 tests/trace_pads.py tests/fixtures/cat9-legs.csv /path/to/cat-9/img > build/cat9-legs.csv
cmp tests/fixtures/cat9-fore.csv build/cat9-fore.csv
cmp tests/fixtures/cat9-legs.csv build/cat9-legs.csv
```

## Read the current fit

The left-lead Footfall cat gives these mean absolute differences. The
[regression check](../tests/run_checks.py) guards the angles and heights
that separate a folded wrist and a low heel from a leg swinging as one piece.

| Group | What it compares | Picks | Mean | Largest |
|---|---|---:|---:|---:|
| `fore_fold_deg` | Wrist-to-toe direction as the paw folds back | 5 | 23.2° | 50.0° |
| `fore_reach_deg` | Wrist-to-toe direction at reach | 10 | 4.8° | 17.6° |
| `fore_shaft_deg` | Forearm pitch at landing and under load | 6 | 18.1° | 26.8° |
| `fore_support_deg` | Wrist-to-toe direction under load | 6 | 5.2° | 9.2° |
| `hind_height_h` | Hock height at landing | 6 | 0.039 H | 0.060 H |
| `hind_land_deg` | Hock-to-toe direction at landing | 6 | 7.0° | 10.0° |
| `hind_shaft_deg` | Shank pitch at landing | 6 | 9.0° | 11.1° |
| `hind_swing_deg` | Hock-to-toe direction in the swing | 11 | 3.5° | 7.3° |

Several differences remain:

- **Chest.** The front outline falls short of the footage by 0.24 H under
  load, 0.29 H in the fold and 0.49 H at reach, on average. The breast is
  0.20 H too shallow. The filmed cat carries its forequarters farther
  forward and lower.
- **Fold timing.** The model folds its wrist about one key later than the
  filmed cat. In image 1613 the filmed paw has reached 147° and the model
  97°. The gap closes to 39°, then 19°, and the last two images
  agree within 7°. An earlier fit matched these poses more closely, but
  turned the wrist 84° between two keys and the leg snapped in playback.
  This fit limits the change of speed at every leg joint.
- **Pads.** The heel side of a planted paw sits higher than in the
  footage. Pad pitch differs by 30° over three fore picks and 16° over six
  hind picks. One pixel changes these picks by about 9°.
- **Shank.** The visible centre of the lower shank lies 0.09 H from the
  pick, although its angle and the hock height agree.
- **Hidden limbs.** Grass and the near leg cover the far hind paw through
  much of the stride. Those poses have no picks.

## Check the hind leg against another cat

Muybridge's 1887 [plate 718](https://wellcomecollection.org/works/ku7faefm)
and [plate 720](https://wellcomecollection.org/works/prqxj7y6) give a second
view of the heel lifting into the push. See the [original species index](https://archive.org/details/animallocomotion00univ/page/100/mode/1up).
Use the 7658 × 6068 Wellcome scans and the [15 hand picks](../tests/fixtures/cat-hock.csv).
Subtract the y coordinate of the heel turn from the local floor y and
divide by 278 px for 718 or 218 px for 720.

| Visible phase | Exposures on 718 | Exposures on 720 | Apparent hock height |
|---|---|---|---|
| Approach | 15 | 7 | 0.22–0.23 H |
| Compressed | 16, 23 | 8, 9, 20 | 0.15–0.21 H |
| Rising | 17, 24 | 10, 21 | 0.20–0.25 H |
| Push | — | 11, 12, 22, 23 | 0.32–0.34 H |

A 10–15 px difference in picking the heel or ground shifts the ratio by
about 0.04–0.07 H. The measured intervals are bounds on these picks.
The GLB report gives the key before right hind support and divides support
into load, rise and push. It separates pitch to the paw base from pitch
to the end of the fur. Compare the order of the poses. The two cats
need not share a stride rate or an exact sequence of contacts.

The model's right hock measures 0.16 H on approach, 0.14–0.17 H under load,
0.24 H as it rises and 0.32–0.35 H in the push. It sits 0.06 H below the
picks on approach and agrees within 0.01 H from there.
