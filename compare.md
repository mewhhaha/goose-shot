# Compare renders and match a reference

Use `compare` to decide whether a change is within tolerance. Use `match` to
try different values of a film's own controls against an existing image.
Both write one versioned JSON object to stdout. Exit 0 means `pass`, 3 means
a threshold failed (`fail`), and 2 means the check could not run (`error`).
Use `--out` with a new or empty directory to save review images. No images
are written there if a frame cannot be processed.

## Find a change

Render a target with the key light on the right, then compare the usual
lighting with that target. The last command deliberately returns 3.

```sh
./goose-shot celadon --at f30 --draft --size 120x72 --set key_x=1 --still build/key.png
./goose-shot celadon --at f30 --draft --size 120x72 --still build/usual.png
./goose-shot compare build/key.png build/usual.png --tolerance 4 --max-fraction 0.01 --out build/key-review
```

A pixel counts as changed if **any** channel differs by more than
`--tolerance` byte levels. The example allows at most 1% of the measured
pixels to exceed four levels. Both options default to zero for exact
comparison. Use `--region X,Y,W,H` to limit the test to a rectangle in
full-frame pixels. The origin is at the upper left.

Read `frames[i].changed_bounds` for the tight rectangle around every
outlier. `hotspots` ranks up to four 32×32 tiles by outlier count. The
`worst_pixel` gives both colors and its position, or null on an exact match.
`mae` is the mean absolute channel error over the region, including pixels
within tolerance. `max_error` is the largest absolute channel difference.

In `diff.png`, red through yellow marks outliers. Blue marks smaller
differences, and black means equal or outside the selected region. A
failure also saves `reference.png` and `candidate.png` cropped to
`changed_bounds` with eight pixels of context on each side. Set `--pad 0`
for the exact rectangle. The `images` paths are relative to `out`.

## Check a sequence

```sh
./goose-shot orbit --draft --at f0,f12,f24 --stills build/original
./goose-shot orbit --draft --at f0,f12,f24 --jobs 1 --stills build/repeat
./goose-shot compare build/original build/repeat --out build/orbit-review
```

Directories match files named `fNUMBER.png` or `fNUMBER.ppm` by numeric
frame, regardless of padding. Other filenames are ignored. Both sides
must contain exactly the same nonempty set, once per frame. A missing
frame or mismatched image dimensions gives an error. Images are never
resized. The report lists each pose in order, and any failing frame
fails the run. Review filenames start with the source frame number.

## Fit a film control

Try three positions for Celadon's key light. Reuse the target above.

```sh
./goose-shot match celadon build/key.png --at f30 --draft --vary key_x=-1:1:3 --max-mae 0 --out build/key-fit
./goose-shot compare build/key.png build/key-fit/best-f000030.png
```

On the same machine and build, the best setting is `key_x=1` with zero
error. The film source stays unchanged. Inspect the `baseline` and `best`
scores, then reuse the values from `best.settings` with `--set`. The output
directory contains `before-f000030.png` and `best-f000030.png`.

- Each `--vary NAME=LOW:HIGH:COUNT` samples evenly, including both endpoints.
  Repeat the option for a Cartesian product. Both bounds must be accepted
  by the film. Hold other controls fixed with `--set NAME=VALUE`.
- The baseline uses the authored defaults plus fixed overrides. The grid
  runs in argument order, last axis fastest. Ties go to the first trial.
  `best` always belongs to the grid. A negative `improvement` means the
  baseline beat every trial.
- The default budget allows 32 grid settings plus the baseline.
  `--max-trials` can set a limit up to 256. Oversized grids fail before
  rendering. Each setting renders every selected frame once.
- Match uses the reference dimensions. For a single image, use `--at fN`
  or let the filename select the pose (`f0` for unnamed frames). For a
  directory, every numbered reference must have the same size. Each
  trial reports `frame_mae` in the same order as `frames` and the arithmetic
  mean `mae`. Use `--region` to limit scoring. An optional `--max-mae`
  applies to the best mean. Without it, a completed search passes.
- Choose matching render settings with `--draft`, `--preview`, `--spp`,
  `--bounces`, `--jobs`, `--transparent` and `--seed` (default 191).
  The report records the render arguments. Keep the scene, inputs and
  build fixed. A grid search cannot recover a setting absent from its
  grid or identify which of several similar settings made the original.

## Inputs and checks

Comparison needs only Python 3.9+ with its standard library. Matching
also runs a trusted [film](films.md) with the usual project grants.
Use non-interlaced RGB, RGBA or grayscale PNG8 (with optional alpha), or
binary P6 PPM with maximum 255. Convert palette and transparency-key PNGs
to RGBA first. Each file is limited to 128 MiB, 32,768 pixels per axis
and 16,777,216 pixels. The same pixel limit applies across all references
for a match.

These metrics compare encoded display bytes. There is no profile
conversion or linearization. Grayscale expands to RGB. If either input
has alpha, include straight alpha as a fourth channel and supply 255
for opaque RGB. Colors in transparent pixels still count. Use the same
display transform and alpha settings on both sides.

Run `python3 tests/visual_compare.py` to check exact matches, tolerance
boundaries, failed crops, sequence errors and a two-pose Celadon fit.
