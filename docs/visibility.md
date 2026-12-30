# Measure visible subjects and motion

Use [framing QA](qa.md) for a quick projection check. Use `visibility`
when a character must actually appear in the rendered samples, a prop
must remain unobstructed, or a hand must rise by a given amount. It
runs a trusted film twice with matching camera samples and compares
[Cryptomatte](layers.md) coverage with and without other subjects.
Python 3.9+ and the usual compiler setup are enough.

## Check the front of a shield

```sh
./goose-shot visibility game/wayfinder --draft --object Enamel \
    --min-pixels 47000 --min-visible 0.9 --out build/enamel-review
./goose-shot direction build/enamel-review/beauty --mask build/enamel-review/masks
```

At 320×320 the front enamel covers 47,343 pixels. It covers 51,935
when rendered alone. The brass rim overlaps its edge, so 91.2% remains
visible. The first command passes. Turn the shield around for a negative
control. This command deliberately exits 3.

```sh
./goose-shot visibility game/wayfinder --draft --object /Wayfinder/Enamel \
    --set turn=3.14 --out build/reverse-review
```

The back exposes zero enamel pixels. The isolated enamel still covers
49,814. At this sample rate the first visible surfaces over that footprint
are Grip (45,890 pixels) and Rim (3,924).

Use `--object` with a unique, case-sensitive name or a full escaped
[scene path](qa.md#follow-a-named-subject). A name resolving to multiple
instances is an input error. Use `--material NAME` instead to follow all
instances with that named material as a group. For example, use
`--material Ember --variant Ember` on Wayfinder. Assign names explicitly
for these checks. Anonymous hashes can change with a pose.

## Check an action

```sh
./goose-shot visibility rig/postmark --draft --at f0,f60 --object PalmR --min-rise-px 100
./goose-shot visibility rig/postmark --draft --at f0,f60 --object PalmR --min-rise-px 100 --set wave=0
./goose-shot visibility rig/postmark --draft --at f30 --object Paper --set mail=0
```

The first command measures a rise of about 136 pixels. The second reports
no rise, and the third reports a missing letter. Both failures exit 3.

- `--at fN,fM` takes distinct increasing frames. `--range A:B` visits
  every frame from A through B. The default is frame zero.
- Each pose must have at least `--min-pixels` pixel equivalents (default
  one, positive fractions allowed). `--min-visible` also requires a
  fraction from 0 to 1 of the isolated coverage. Thresholds are inclusive.
- `--min-move-px` checks straight-line displacement and `--min-rise-px`
  checks upward movement between the **first and last** selected poses.
  Both use the centroid of the visible samples, measured at pixel centers
  from the upper left. Camera movement, deformation and occlusion can
  change this landmark. A round trip can end where it began. Select the
  intended start and peak, or use [contacts](qa.md#check-a-planted-pose-in-world-space) for world space.
- Pass film settings with `--set`, `--draft`, `--size`, `--spp`, `--jobs`,
  `--seed`, `--variant`, `--aperture`, `--ortho`, `--input`, `--clip` or
  `--fit`. Keep source, assets and random seeds stable throughout a run.

## Read the evidence

The command emits one versioned JSON report. Each entry in `frames` has
a frame number, selected label, state, pixel counts, visible fraction,
centroid, blockers and findings. An unmeasurable requested movement
fails at the last pose. Exit 0 means every requested check passed, 3
means one or more failed, and 2 means invalid input or a render error.

| State | Meaning |
| --- | --- |
| `missing` | No matching label exists in this frame's manifest. |
| `unsampled` | The label exists but has no isolated samples. It may be inactive, camera-hidden, offscreen, masked out or too small for the sampling pattern. |
| `hidden` | The isolated subject has samples, and every one is blocked in the scene. |
| `partial` | Some isolated samples are visible. The chosen thresholds determine whether this passes. |
| `visible` | All isolated samples survive. An object cropped by the camera can still have this state. |

Failure pictures go in the directory named by `out` under `build/`.
A failed motion test saves both endpoints. Specify `--out DIR` with a
new or empty directory to save **all** poses. The `beauty` directory
shows the shot. In `occlusion`, green shows surviving coverage and red
shows lost coverage. The grayscale `masks` are 8-bit visible fractions
for [art direction](direction.md). The numeric checks use EXR sample
weights before PNG quantization.

Blockers are first-hit object paths or material labels. Up to five are
listed, ranked by minimum then maximum blocked area. Cryptomatte stores
coverage per pixel, so a mixed pixel can have several plausible blockers.
If L samples were lost among N other hits and a label accounts for K
of those hits, it blocked at least max(0, L + K − N) and at most
min(L, K) samples. The report sums those bounds in pixel equivalents.
Do not add upper bounds as if they were disjoint. Glass counts as a
first hit. Reflections, refractions and shutter motion do not enter the
measurement. The usual EXR restrictions on screen effects and layer
size apply. Raise `--matte-pairs` up to 8 if a pixel has too many labels.

For a reproducible shutter test run `python3 tests/visibility.py`.
The panel has 1,200 visible pixels, then 600, then zero behind the
shutter, and finally zero even in isolation when it leaves the frame.
