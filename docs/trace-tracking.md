# Tracking landmarks through video

Place a joint on a feature that survives motion, such as a marking on a paw or
the corner of an outline. Inspect the frame **before** two limbs overlap and
the first one where they separate. Add a correction on a clear frame if
either point slips. A featureless region or a long straight edge gives little
evidence of where the joint moved along the surface.

## Track a pair of frames

[Trace](trace.html) uses the same [tracking module](site/trace-track.mjs)
in the browser and in Node. For a custom host, pass two decoded frames of
the same size. This example imports the module from the repository root.

```js
import {trackPoints} from './docs/site/trace-track.mjs'

function follow(previous, current, landmarks) {
  const {points, confidence} = trackPoints(previous, current, landmarks)
  const review = points.flatMap((_, i) => confidence[i] < 0.5 ? [i] : [])
  return {points, confidence, review}
}
```

Frames can be canvas `ImageData` or `{width, height, data}` with four
row-major RGBA bytes per pixel in a `Uint8Array` or `Uint8ClampedArray`.
Supply an array of normalized `[x, y]` pairs in the range 0–1, increasing
right and down from the upper left. Pixel column `i` and row `j` have their
centre at `[(i + 0.5) / width, (j + 0.5) / height]`. The returned arrays
preserve input order. The module leaves frames and input points unchanged.

The optional fourth argument controls each search.

| Option | Default | When to use it |
| --- | --- | --- |
| `predicted` | Input points | Supply one normalized position per point in the new frame to centre the search, for example from recent velocity. |
| `mask` | All pixels | Use one byte per pixel of the **previous** frame. Nonzero marks foreground. A point outside the mask stays put. Update the mask with motion. |
| `radius` | 8 pixels | Choose an integer from 4 to 20. Increase for a larger pattern or reduce to avoid a neighbouring limb. |
| `searchRadius` | 32 pixels | Choose an integer from 1 to 48 per axis around the prediction. Sample more frames if motion regularly exceeds this window. |

The tracker compares tapered patches of brightness across up to three
image scales. It refines translation and in-plane rotation at full
resolution. It checks for competing matches and tracks each result back
to its source. Poor texture, ambiguity and round-trip error reduce
`confidence`. Scores below 0.2 yield **zero confidence and the original
point**, even with a prediction. Trace marks scores below 0.5 in amber. Higher
scores can still follow the wrong surface. These scores are heuristics.

The pairwise tracker treats each landmark independently. [Trace's motion
layer](site/trace-motion.mjs) adds velocity hints, projects the observations
onto fixed bone lengths and uses manual keyframes. A bone can still move
with its parent when the image gives no evidence for its tip.

## Checks and limitations

Run `node tests/trace_track.mjs` for deterministic generated images. The
tests check subpixel translation and rotation, faint contrast, large
shifts, stationary points, crossed and hidden marks, foreground masks,
alpha silhouettes, frame edges and malformed inputs.

A separate development check used 480 × 360 images 1494–1682 of
[LaSOT cat-9](https://huggingface.co/datasets/l-lt/LaSOT/tree/a97464600e8c1ab91eb91a47332a20732830585e)
from `cat.zip`. For each landmark, pair consecutive visible hand picks
2–7 frame steps apart. Start at the first pick and track through **every**
intermediate image with default settings. Measure Euclidean distance in
pixels to the last pick, including held points. There were 117 short tracks
and 528 individual steps, with 48 holds. No velocity hints, masks, bone
constraints or future labels entered the search.

| Landmark | Tracks | Median endpoint error | Under 5 px |
| --- | ---: | ---: | ---: |
| Near hind toe | 16 | 1.1 px | 16 |
| Near hock region | 16 | 1.9 px | 14 |
| Near fore toe | 17 | 1.5 px | 14 |
| Near wrist region | 17 | 6.4 px | 6 |
| Far fore toe | 2 | 0.7 px | 2 |
| Withers | 15 | 2.8 px | 14 |
| Rump | 17 | 10.0 px | 2 |
| Tail tip | 17 | 9.7 px | 6 |
| **All** | **117** | **2.8 px** | **74** |

Keeping each starting point fixed gave a median error of 13.4 px. Tracking
missed by over 10 px on 22 intervals, including six where every confidence
was at least 0.5. Grass moving behind dark fur can produce a strong
reversible match. Hand picks of the [upper outline and tail](run_measurements.md)
and additional manual leg marks carry several pixels of uncertainty,
especially at the tail and wrist. Wrist and hock marks describe visible
surface features. They give no direct measurement of internal joint centres.
This single clip informed development. It cannot establish accuracy on new
subjects or on long uninterrupted tracks. No reference images are included.
