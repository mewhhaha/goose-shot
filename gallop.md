# Gallop on either lead

Use `gait::gallop(shape)` for a right lead. Pass `true` for the left.
The **leading forefoot** is the last forefoot to land.
Left and right refer to the animal. With the [glTF bind](quad.md#fit-the-rest-pose),
the right legs are nearer the camera in the standard side view. The rear pair
takes the opposite lead in the dog and cat presets (rotary gallop)
and the same lead in the horse preset (transverse gallop).

Build the [skeleton](quad.md) once. A call to `gait::run` samples the
whole pose at an absolute time in seconds. You can scrub backwards.
To add a hit, call [`gait::absorb`](gait.md#absorb-a-timed-impact)
on that fresh pose. This example samples a left-lead cat just after
a downward impulse.

```goose
import shot from "../src";

fn main() {
    let shape = quad::cat();
    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let run = gait::gallop(shape,true);
    let time: f32 = 1.59;
    let step = gait::run(s,ids,shape,time,run);
    assert(step.message == "" && !step.limited);
    let hit = gait::absorb(s,ids,shape,step,time,
        gait::Effort { impact:0.6,hit_time:1.5,strength:0.7,brace:0.25 });
    assert(hit.message == "");
    print(step.travel," m, ",hit.activation," activation");
}
```

Save as `build/run.goose` in the checkout.

```sh
./scripts/build build/run.goose build/run
build/run --allow-files . --allow-fork --
./goose-shot catalog gait::Run
```

## Edit a stride

The default clock starts at the first hind strike. Array order is
`ForeL ForeR HindL HindR`. The table shows fractions of a full stride on
the default right lead. A left lead swaps both pairs of columns.

| Profile | Period at default size | ForeL | ForeR | HindL | HindR | Airborne portion |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Dog | 0.30 s | .481 | .620 | .165 | 0 | 7.5% extended, 15.2% gathered |
| Cat | 0.30 s | .500 | .662 | .162 | 0 | 10.3% extended, 5.9% gathered |
| Horse | 0.45 s | .290 | .490 | 0 | .175 | 25% gathered |

- Set `phases[i]` in [0, 1) to choose when each foot lands. A foot
  supports the body for `duty[i]` cycles, strictly between zero and one.
  Check the overlap after editing either value. `Foot.load` peaks in
  mid-stance. `Foot.fold` runs from 0 to 1 and controls wrist or hock
  coupling during recovery. It returns to zero for contact.
  On a horse `Foot.cushion` carries ankle flexion through contact.
  Use the [combined coupling](gait.md#check-the-contacts) when you
  replant a foot after moving the body.
- `stride` gives the distance travelled along +Z in metres. `period` is
  seconds per cycle. Changing period alone retimes every limb without
  changing reach. Track the camera with `Report.travel`. Apply root
  travel once in a game.
- `flex` adds lumbar rotation in radians per segment at gathering.
  Start small and keep it in [0, π/2). The solver preserves the two
  spine links and the three fixed lengths of each leg. The fore
  shoulder can glide relative to the chest.
- `crouch` sinks the trunk by that many metres. It defaults to zero.
  Raise it in small steps when a model with straight legs reports
  `limited` feet in the air.
- The presets scale stride with shoulder height and cycle time with its
  square root. A hoofed shape uses the horse recovery path. For paws,
  [choose the profile](quad.md#choose-a-paw-profile) before calling
  `gait::gallop`. Cat and dog presets keep their recovery paths when you
  edit the legs. Check the new reach before reusing a take.

Check `message` for invalid input, then look at `limited` and each
foot's `residual` in metres. Shorten the stride if a target lies beyond
a joint limit. See [the gait report](gait.md) for the distinction
between a pivot and the sole. Running assumes a flat floor at
`shape.origin.y`. Keep long shots near the origin. A seek is limited to
65,536 cycles. Support timing, spine motion and clearance paths are
authored. The solver has no terrain, self-collision or balance simulation.

## Roll a hoof onto its toe

In the Footfall horse gallop, the sole lands flat and the heel rises
late in support. The toe leaves the trail last. The turn continues
through release as the leg folds. This keeps the original strike and
release times on each lead.

For your own hoofed rig, set `Run.toe.x` for the front pair and
`Run.toe.y` for the rear pair. Each is a nonnegative distance in metres
along +Z from the foot pivot to the **front edge of the flat sole**.
A zero distance keeps that pair flat throughout support. Both default to
zero. Pawed rigs reject nonzero distances.

Measure once in the bind pose. Pass the positions belonging to one rigid
hoof to `gait::toe_edge`. The helper takes the farthest forward vertex
within a millionth of the shoulder height of the floor. It returns zero
if it finds no forward contact. This example uses a 7 cm front lever.
The raised bevel projects farther, so measuring the bounding box would
give the wrong pivot.

```goose
import shot from "../src";

fn main() {
    let shape = quad::horse();
    let centre = quad::neutral(shape,0)-v(0,shape.fore.sole,0);
    let hoof = [centre-v(0,0,0.03),centre+v(0,0,0.07),centre+v(0,0.02,0.08)];
    var profile = gait::gallop(shape);
    profile.toe.x = gait::toe_edge(shape,0,hoof);

    var s = rig::Skeleton {};
    let ids,error = quad::build(s,shape);
    assert(error == "");
    let t = profile.period*(profile.phases[0]+0.95*profile.duty[0]);
    let pose = gait::run(s,ids,shape,t,profile);
    assert(pose.message == "" && !pose.limited);
    let f = pose.feet[0];
    let foot = s.joints[ids.legs[0].foot].world;
    let toe = foot.translation+rotate(foot.rotation,v(0,-shape.fore.sole,f.toe));
    assert(f.planted && distance(toe,f.ground) < 1e-5);
}
```

Check that the two hooves of a pair agree. Footfall caches the mean
of each pair. The front lever is 5.730% of shoulder pivot height and
the rear lever is 5.168%.
Verify the [animated skin](run_measurements.md) after changing the mesh.
A projecting wall or a low bevel can hit the ground as the heel rises.
At the default horse duty fractions the front shoe turns about 36° by
release and the rear about 19°. A new mesh may need a different bevel
or a flat contact profile.

## Compare with moving animals

[Scrub the comparison](https://mewhhaha.github.io/goose-shot/footfall.html#comparison)
or [measure the animated skin](run_measurements.md) in a 60 Hz export.

The presets describe three observed strides. Species, speed, breed,
surface and turning can all change the gait. Foot contacts below are
visual estimates, including the final part of a roll onto the toe.
They do not measure ground reaction forces.

| Source | Hind 1 | Hind 2 | Fore 1 | Fore 2 | Stride |
| --- | --- | --- | --- | --- | --- |
| [Greyhound](https://commons.wikimedia.org/wiki/File:Slow_motion_of_running_greyhound.webm) | R 217–238 | L 230–249 | L 176–193 | R 187–205 | ~79 frames |
| [Milla](https://www.youtube.com/watch?v=XAJW-fq5qQs&t=4s) | L 114–140 | R 125–146 | R 148–170 | L 159–178 | ~68 frames |
| [UVG Jockey](https://ultravideo.fi/dataset.html) | 402–416 | 412–425 | 419–431 | 428–442 | ~54 frames |

The first two rows use touchdown and first clear image. The dog’s
recorded fore pair lands before the hind pair in the table. To put the camera
and solver on the same clock, subtract the first hind strike, divide
by the stride length in frames and wrap into [0, 1). The cat footage
uses the left lead. The horse row lists first and last visible support,
with the second hind hoof leaving the crop at toe-off. Its front and
rear leads agree. Left and right in an oblique view can be ambiguous.

### Dog

Supreme Chungus, *Slow motion of running greyhound* (2020, CC BY-SA 4.0).
Count from zero in the 30 fps playback. Follow the white toes against
nearby grass through the turn. The first forepaw holds about 17 frames
and the second about 18, with an uncertainty of 1–2 frames at each end.
There is a long gathered flight after frame 204. The next interval
between hind release and fore contact is shorter. A real greyhound
rounding a corner reaches farther under its body than many other dogs.

In the sighthound preset the shoulder drops after landing and the wrist
folds as the paw comes off the ground. The hind legs swing wide to clear
the front ones. The white tail tip sweeps up in the gather and down on
the next push. [Trace that motion in 16 frames](greyhound.md).

At image 153 both paws hang close together. Step through images 161, 168
and 173. The first paw extends while the second still hangs below its
wrist. At image 168 the second shoulder blade slides down and forward.
The elbow follows, giving the second paw room to open before it lands.
[Check the two elbows and wrists](../tests/gait_run.goose) on both leads.
To check the same poses on either lead, use
`run.period * (image - 138) / 79` seconds. Measure from the wrist to
the toe tip in side view. Check this angle separately from the forearm
and the planted paw. Watch the hind paws after push-off. They trail
behind the foot joints while the hocks extend, then swing under the
belly before the next plant.

For the landing, [follow the right forepaw](footfall.md#render-and-export)
at frames 11–14. The main pad lands with the four toe pads. The wrist sinks
toward the trail and rises as the chest passes over the paw. At frame 13
on the 0.55 m dog, about 27.4 cm² of skin lies flat. The hind paw
covers 28.3 cm² in full contact. The main pad accounts for about 48%
of the front print and 49% of the hind print. At frame 11 on
the 0.25 m left-lead cat, about 9.5 cm² lies flat. The toe lines and
pads are painted on [one continuous paw](footfall.md#shape-the-paws).
The [surface test](../tests/footfall.goose)
adds up triangles touching the ground in each part of the footprint.
This measures contact area. The force on each pad is unknown.

Watch the foreleg that lands first. As the paw sweeps back under the
body, the shoulder blade slides back by up to an extra 10.4% of standing
shoulder height. This keeps the elbow bent. On either lead the
[stride test](../tests/gait_run.goose) samples 240 intervals per cycle.
The smallest elbow bend in the first half of recovery is about 40°
from straight. This angle comes from the rig. The far elbow is largely
hidden in the recording.

The playback clock cannot establish actual speed. The default 0.30 s
period is near the slower end of the 3.3–3.5 Hz race frequencies in
[Hayati, Mahdavi and Eager, table 3](https://pmc.ncbi.nlm.nih.gov/articles/PMC6832749/).
For an independent view of reach and gathering, see
[Muybridge, plate 710](https://commons.wikimedia.org/wiki/File:Dog_Maggie_galloping_(rbm-QP301M8-1887-710).jpg).

### Cat

Carlo Biancardi, [*Galloping cat*](https://www.youtube.com/watch?v=XAJW-fq5qQs&t=4s)
(CC BY). Count frames from zero. The fixed camera shows Milla gather
her hind legs under the belly, drive off the floor and land on the
near forepaw. The far paw stays folded until late in the reach.
Both wrists flex as the body crosses the planted paws. The tail stays
above the rump. The [side-view study](cat_measurements.md) follows
the toe tips, wrists and hocks through 26 images, including the other
end of the preceding stride.

The preset travels 3.977 shoulder heights per cycle. The right front
and both hind paws unload before the last visible toe leaves the floor.
The solver switches from flat support to swing at that point. The film
shows the toe continuing to roll for up to four more images. The first
clear 60 Hz key differs by less than one key for all four feet.

The video is slowed down. The 0.30 s period is an animation choice.
An independent historical sequence of a running
cat has approximately nine 35 ms intervals per cycle, with irregular
timing. The [1899 caption on page 189](https://archive.org/details/e.-muybridge-animals-in-motion.-an-electro-photographic-investigation-of-consecu/page/189/mode/1up)
describes a transverse gallop. Only the time scale informs this preset.
See [Muybridge, plate 718](https://wellcomecollection.org/works/ku7faefm).

### Horse

Mercat, Viitanen and Vanne, *UVG dataset* (ACM MMSys 2020).
Use the [Jockey sequence](https://github.com/ultravideo/UVG-4K-Dataset#jockey)
at 120 fps, zero-based. The first hind contact goes from frame 25 to
about 563 over ten strides. That gives 0.448 s per cycle. Check the
first full view around frames 25–79, then toe-off in the closer
side view around frames 402–455. Allow about two frames for a visible
contact boundary. The saddle hides part of the topline and the closest
view crops the widest reach. The [Muybridge racehorse sequence](https://commons.wikimedia.org/wiki/File:Muybridge_race_horse_animated.gif)
provides a separate full side view. Its replay delay is arbitrary.

Watch the carpus as the horse passes over a planted forefoot. The
wrist starts to yield before lift-off, then folds the cannon back under
the belly. The leading hoof tucks higher and farther back. Its sole
turns up, then unrolls before the long reach. The leading hind leg
draws forward earlier than the trailing hind leg, and each hock
compresses on landing. The head tips down around fore support.

### Compare the shoe angles

The heel lifts around frames 432 and 442. To inspect the turn separately
from the [100 leg and head measurements](run_measurements.md#trace-the-horse-in-52-images),
compare the projected sole direction in 11 close-ups. The checker reads
[26 hand-marked segments](../tests/fixtures/jockey-shoes.csv) offline.

```sh
./goose-shot rig/footfall --set animal=2 --set gait=3 --set stage=0 --export-animation build/horse-run.glb
python3 tests/jockey.py build/horse-run.glb --shoes
```

Mark the visible shoe rim from heel to toe, with the origin at the
top left of the 960 × 540 image. The horse faces left. Pitch is
`atan2(y1−y0, x0−x1)`, positive as the heel rises. Compare it with the
projected +Z direction of the rigid sole in the skin. Use the same
stride clock and angular interpolation as for the other measurements.
Pass `--lead-left` for a mirrored clip or `--json` for each observation.

| Visible rim | Pairs | Mean absolute difference with flat support | With breakover |
| --- | ---: | ---: | ---: |
| Front | 15 | 63.21° | 27.28° |
| Rear | 11 | 50.81° | 42.30° |

Both runs use the same coat. The first uses `Run.toe` at zero.
These measurements sample the visible part of recovery. Grass hides
the planted sole, and blur and camera angle make short segments hard
to place. The front shoes still turn later than the filmed horse's.
The hind shoes rotate less in recovery to keep the skin around the
fetlock from folding through itself.

No reference footage is bundled. Compare projected shapes in units
of visible withers height, the distance from the ground to the top of
the shoulder during fore support. The shoulder pivot inside the mesh
is lower. Perspective, coat thickness and different body proportions
limit the precision of silhouette comparisons.
