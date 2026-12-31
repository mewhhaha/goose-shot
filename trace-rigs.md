# Suggest a side-view animal rig

In [Trace](trace.html), pause on a frame with space between the paws.
Choose **Set rest**, clean up the mask, then choose **Suggest rig** and
**Quadruped**. Either facing direction works. To try the same estimator
on the included still, run

```sh
./goose-shot trace docs/gallery/trace-cat.png --rig quadruped --project-out build/cat-rest.json
```

Open the saved project in Trace and attach the still. Compare your result
with the [hand-marked tabby](site/trace-cat.json). Check these points
before [tracking or posing](trace.md).

1. Make sure the pelvis is at the rear and the chest is behind the neck.
   A curled tail, a heavy mane or a lowered head can confuse the estimate.
2. Follow each leg to its actual paw. The numbers within each pair run
   from the back towards the front of the animal in this view. Trace gives
   the first leg positive depth and the second negative depth. Check which
   leg is closer in the source and adjust **Depth** along the whole chain.
3. In **Move**, put the elbows, wrists, knees and hocks at their pivots.
   Check the tip of a hanging tail where it crosses a leg. Use **Draw**
   to add missing branches. Editing the rest skeleton can clear motion.

The estimator uses only the mask. It finds the thick trunk, looks for a
neck and head at either end and tests several horizontal cuts below the
belly. Each separate lower limb gives a paw position. It favours bends
that keep the bones on the silhouette. A thin branch behind the pelvis
can supply a tail.

Two overlapping legs may produce just one chain. Try a frame with at
least one clear foreleg and one clear hind leg, or draw the skeleton by
hand. A side view alone cannot reveal depth order, hidden pivots or
species-specific joint limits.

Run `node tests/trace_quadruped.mjs` to compare landmarks with the hand
estimates on the original and mirrored masks and test generated profiles.
With FFmpeg installed the check also starts from the unedited PNG.
