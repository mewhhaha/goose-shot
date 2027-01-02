# Check a running cat against side views

Compare the **exported coat** and the **underlying rig** separately.
A paw can land on the right frame while the wrist folds the wrong way.
A straight forearm can still look crooked if the skin pinches above the paw.

Export the standard four-second, 60 Hz left-lead clip as in
[Measure a Footfall gallop](run_measurements.md#try-a-running-cat). Run
these commands from the repository root with Python 3.9 or later.

```sh
python3 tests/milla.py build/cat-run.glb
python3 tests/cat_legs.py --self-test build/cat-run.glb
python3 tests/cat_fore.py --self-test build/cat-run.glb
python3 tests/cat_hock.py build/cat-run.glb
```

The checks run offline. The last three accept `--json` and use the loaded
withers height H, measured at the top of the shoulders.

## Read the current fit

The Footfall cat follows Milla in Carlo Biancardi's
[Galloping cat](https://www.youtube.com/watch?v=XAJW-fq5qQs&t=4s)
([CC BY](https://creativecommons.org/licenses/by/4.0/)). The first
hind paw lands at image 114. One stride takes 68 images. The right
legs are nearer the camera. See the [gather and reach](footfall.html#cat-stride)
and [front paw under load](footfall.html#cat-paw).

The [189 hand marks](../tests/fixtures/milla.csv) cover 26 images, numbered
from zero at 640 × 480. Empty cells mean the landmark is out of frame or
hidden. Track the same vertices on each toe throughout the stride. Compare
them and the wrist and hock joints with the film. Where both ends are
visible, compare the **direction** from the joint to the toe, too. A small
position error at one end of a short paw can turn it quite far.

| Measure | Observations | Earlier cat | Milla fit |
|---|---:|---:|---:|
| Mean distance to a mark | 189 | 30.96 px | 7.85 px |
| Left wrist to toe | 25 | 18.30° | 16.18° |
| Right wrist to toe | 26 | 34.60° | 13.81° |
| Left hock to toe | 18 | 20.42° | 5.55° |
| Right hock to toe | 23 | 15.23° | 4.90° |

The earlier cat is the left-lead clip at `cdcf636`. Both clips use the
same projection and clock. The largest remaining position error is 28.7 px
at the right hind toe on image 103 as that paw comes forward. The directions
are less certain at the wrists than at the hocks. See
[the checks on the GLB](../tests/milla.py) for the per-limb breakdown.

To repeat the projection, subtract constant forward travel from the
18-key cycle and interpolate between neighbouring keys. Use 100 px per
0.25 m of standing shoulder height. Put the horizontal origin at
`136 + 5.75 × (image − 114)` px. The floor at a mark's x is
`295 + 0.014x` on the far side, `300 + 0.021x` for the near foreleg and
`301 + 0.026x` for the near hind leg. Subtract the projected height from
that floor. These estimates apply to the entire sequence. A single slow
motion view cannot give exact depth, physical stride rate or pad pressure.

## Cross-check against a second cat

The [leg picks](../tests/fixtures/cat9-legs.csv) cover 44 visible limb
poses in 27 frames of [LaSOT cat-9](https://huggingface.co/datasets/l-lt/LaSOT/tree/a97464600e8c1ab91eb91a47332a20732830585e).
The [forequarter cuts](../tests/fixtures/cat9-fore.csv) sample 44 stations in
seven frames. Use the original 480 × 360 images, one-based filenames and the
[existing phase alignment](gallop.md) for whole-body measurements. Image coordinates start at the upper
left and increase right and down. Foreground here means the animal's
apparent right side. The camera moves above the grass. Its calibration and
physical cadence are unknown.

This cat carries its tail low and releases its paws at different times.
For leg comparisons only, [match each paw](../tests/cat9.py) at the same
fraction of ground contact or swing. This keeps a loaded leg in one film
from being compared with a lifted leg in the other. The
[whole-stride report](run_measurements.md#check-another-stride) keeps the
differences in timing visible.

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

### Differences from LaSOT cat-9

The [regression check](../tests/run_checks.py) covers 178 leg measurements
and all 44 chest and arm cuts. Here are the mean and largest absolute
differences for selected groups.

| Group | What it compares | Picks | Mean | Largest |
|---|---|---:|---:|---:|
| `fore_fold_deg` | Wrist-to-toe direction as the paw folds back | 5 | 46.1° | 77.5° |
| `fore_reach_deg` | Wrist-to-toe direction at reach | 10 | 14.7° | 20.3° |
| `fore_shaft_deg` | Forearm pitch at landing and under load | 6 | 12.4° | 18.9° |
| `fore_support_deg` | Wrist-to-toe direction under load | 6 | 3.5° | 7.8° |
| `hind_height_h` | Hock height at landing | 6 | 0.068 H | 0.094 H |
| `hind_land_deg` | Hock-to-toe direction at landing | 6 | 17.7° | 20.8° |
| `hind_shaft_deg` | Shank pitch at landing | 6 | 27.7° | 30.4° |
| `hind_swing_deg` | Hock-to-toe direction in the swing | 11 | 29.0° | 47.2° |

The front outline differs by 0.18 H under load, 0.24 H in the fold and
0.42 H at reach. The largest differences in leg direction occur as the
wrist folds and the hind paw swings. The forepaw under load is closer.
Pad pitch differs by 14.6° over three fore picks and 8.7° over six hind
picks. Grass and the near leg hide the far hind paw for much of the stride.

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

The model's right hock measures 0.23 H on approach, 0.19 H under load,
0.22 H as it rises and 0.25–0.28 H in the push. The first three phases
fall inside the observed ranges. The heel rises less in the push.
