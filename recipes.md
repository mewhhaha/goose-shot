# From a brief to a checked game prop

Start with a task, then use the [catalog](catalog.md) to find the code.
The [Goose Shot skill](../skills/goose-shot/SKILL.md) gives coding
agents a short workflow. Keep it with the checkout so its links resolve.
From another project, point your agent at that file. For example, ask
it to read the skill and check that the letter stays visible throughout
the courier's wave.

```sh
./goose-shot recipes
./goose-shot recipes raise hand
./goose-shot recipes webgpu
./goose-shot recipes export glb --json
./goose-shot recipes --json -- check-visibility
./goose-shot catalog name_material --limit 1
```

`recipes` only searches. It uses Python's standard library and runs before
compiler setup. Without a query it lists tasks. Each word must match part
of an ID, title, tag or command, ignoring case. Search a specific ID to
get that task first. For flags such as `--export` use the `--` separator.

JSON output is an array, empty for no matches. Each entry includes `id`,
`title`, `tags`, `directory`, ordered `commands`, `expected`, `recovery` and
checkout-relative `links`. A `checkout` recipe uses repository files such
as a manifest or contact plan. A `project` recipe also works in a clean
directory when you replace `./goose-shot` with the absolute launcher path.
Run each recipe with fresh filenames. Read its expected outcome before
running commands, especially when inspecting a negative control.

Use `recipes make-prop` for a variation from the [library](library.md).
With a trusted [MCP client](mcp.md), use `shot_recipes` or `shot_library`
with a `query`. Start the server with `./goose-shot mcp --project DIR`.
Only enable `--allow-source-edits` when you intend to accept code changes.

## Pose a character and measure effort

[Try Postmark in the browser](https://mewhhaha.github.io/goose-shot/postmark.html)
to see how strength changes the courier’s response to a hit. When moving
between examples, check `--params --json` and the units in each guide.
[Postmark](postmark.md) takes a strength multiplier and a linear impulse
at the paw. [Catch](catch.md) takes a torque limit in N·m and an angular
impulse in N·m·s at the elbow.

For a biped, start with `./goose-shot recipes pose-biped --json`.
Run the listed commands in order in a fresh project. They look up the
body and skin APIs, create a Postmark film, and export a three-key walk
at two proportions. Open `build/stride.png` to inspect the tall clip
reloaded at its first and last keys. Keep the stage disabled during
export. The camera fits the imported model.

To author your own rig, start with [body::adult](body.md) for a standing
height in metres or edit `body::Shape` directly. Keep the indices returned
by `body::build`, apply the root motion, then call `body::reach` with a
goal and pole point. Measure the endpoint residual. Keep the same world
goal and orientation during foot contact. Generate [starter weights](body_weights.md)
with `weights::biped` and inspect the results at the limits of the bend.
For an animated sleeve use the
[rig::attach example](rigging.md#animate-weighted-surfaces-and-rigid-props)
to supply rest vertices, weights and a matching logical node hierarchy.

To check the exported proportions, run this from the same directory.
Use the named logical joints. The sum of the two local link lengths is
independent of how far the knee bends. Expect 0.405 m in the compact
model and 0.572 m in the tall one.

```sh
python3 - <<'PY'
import json, math
from pathlib import Path
for label in ("compact", "tall"):
    model = json.loads(Path(f"build/{label}.gltf").read_bytes())
    joints = {n["name"]: n for n in model["nodes"] if "name" in n}
    length = sum(math.hypot(*joints[name]["translation"]) for name in ("KneeL", "FootL"))
    print(label, round(length, 3), "m")
PY
```

For a loaded arm, run `./goose-shot recipes catch-impact --json` and
follow the commands. Open `build/catch.png` and compare the forearm
with the brass target marker. The first and last selected frames of a
[visibility check](visibility.md) determine the displacement. Measure
each phase separately to avoid cancelling a dip against its recovery.

| Frames | Observation at draft size | Negative control |
| --- | --- | --- |
| 0 to 45 | `Plate1` rises about 80 px | Append `--set strength=1` to the lift check. It should report zero rise and exit 3. |
| 60 to 71 | The plate travels about 68 px, including a 53 px drop | Append `--set impact=0` to this check. Expect less than 1 px of travel and exit 3. |
| 71 to 90 | The plate rises about 55 px | Use the original controls and fixed camera. |

The recipe also exports three poses at frame 60. Read the `Weight`
node's `extras` in `build/hit.gltf` and `build/hold.gltf`. The elbow
angle stays at 1.397 rad. The impulse changes angular velocity by
−5.44 rad/s, and biceps activation rises from 0.42 to 1.00. Compare
`build/hold.gltf` and `build/weak.gltf` to isolate strength. At 1 N m
the same load holds the joint at its lower stop of 0.12 rad. Inspect
the [Catch trace](catch.md#inspect-the-numbers) for the corresponding
muscle geometry and a way to sample the motion without rendering.

## Animate from key poses

Use `./goose-shot recipes keyframe-character --json` for a figure whose
motion lives in [a JSON file](poses.md). Change a pose and run the film
again. Nothing compiles. The last command reviews every frame, checks
the planted feet and renders the key poses.

`./goose-shot recipes review-motion --json` runs the [same review](motion.md)
on an exported GLB and on a film. Append `--planted ForeL` as a control.
The dog steps into its bow, so the check should fail with exit 3.

## Carve a model from drawings

Use `./goose-shot recipes carve-drawings --json` in the checkout to print a
request for an image maker, [carve](carve.md) the sample sheet and render
the result. Open the proof and compare the drawings with the model below
them before replacing the sheet with your own.

## Make a model walk

Use `./goose-shot recipes walk-model --json` in the checkout to carve the
sample cat, [give it a skeleton](bind.md) and review its walk. Swap in your
own standing person or animal for the carved file. A cat also gets a run
and a [leap onto a shelf](feline.md).

## Copy the steps of a real animal

Use `./goose-shot recipes copy-stride --json` in the checkout to solve the
marks on ten photos of a trotting horse, [give those steps to a
model](footage.md) and measure the result against the photos. Replace the
photos with frames from your own video. The control compares the trot with
the model's walk and should fail with exit 3.

## Rig and check a four-legged animal

Use `./goose-shot recipes trace-video --json` in the checkout to turn a
[Trace project](trace.md) into a skinned GLB and render it. For your own
video, [draw the bones](https://mewhhaha.github.io/goose-shot/trace.html),
track a short range and inspect each flagged joint before exporting. A
single side view leaves hidden limbs and depth open to interpretation.

Use `./goose-shot recipes animate-quadruped --json` to create
[Footfall](footfall.md) in a fresh project. Open the cat contact sheet
and `build/paw.png`. Watch the dog's wrist settle over the main pad
and four toes, then rise while the pads stay planted. The recipe also
checks the horse at three points in a gallop and exports a four-second
left-lead run in metres with one 25-joint skin. In the last command,
check the default dog's `Nose` from frame 90 to frame 98. With `strength=0.4`
and `impact=0.8`, the dip exceeds 10 draft pixels. Change only the
impact to 0 or the strength to 1.8. Both controls should now move less
than 3 px and fail that threshold with exit 3.

For a custom animal, edit [measurements](quad.md) in the standing
bind, generate [starter weights](quad_weights.md) once and check
[`gait::transition`](gait.md) or [`gait::run`](gallop.md) at footfall
boundaries. On the running horse, compare the support at frame 11
with the gathered flight at frame 22. Use
`Reaction.feet[i].residual` after a hit to check the actual contact.

## Set up the project

Run `./goose-shot probe --json` in a trusted checkout. Read `ready` and
`problems`. A missing optional tool only affects its particular workflow.
Use Linux on x86-64-v2 or newer with glibc 2.38+, Python 3.9+ and Bash.
Run [setup](../README.md) with `./goose-shot setup` if either compiler is
missing, then repeat the probe. Check `GOOSEW` and `WTIME_AOT_BIN` if
an override still points at a missing binary. For source that nobody has
reviewed, use the [sandbox](sandbox.md).

The following Bash session starts at the checkout root. Keep the same
shell for each step. Films run with project file and worker permissions.

```sh
SHOT="$PWD/goose-shot"
mkdir -p build
cd "$(mktemp -d build/prop.XXXXXXXX)"
"$SHOT" new props/compass.goose game/wayfinder --with-assets
"$SHOT" props/compass.goose --params --json
"$SHOT" props/compass.goose --at f0,f12,f24 --lint --json
```

The goal is a shield with readable turquoise enamel and a brass compass.
Inspect [the template](../examples/game/wayfinder.goose) and
[its mesh generator](../studies/wayfinder.goose). The new file still
imports the checkout's packages. To customize it, edit your copy and
rerun lint. Use a new filename if one exists. If `list --json` reports
missing inputs, run `new --with-assets` from the project root or restore
the listed data there. Keep local edits to existing inputs.

## Inspect the shield

```sh
"$SHOT" props/compass.goose --draft --at f0 --pick 160,160 --lights --json
"$SHOT" props/compass.goose --draft --at f0,f12,f24 --qa --qa-name /Wayfinder/Enamel --qa-margin 10 --qa-strict
"$SHOT" visibility props/compass.goose --draft --object Enamel --min-pixels 47000 --min-visible 0.9 --out build/enamel
"$SHOT" direction build/enamel/beauty --mask build/enamel/masks
```

The pick should identify Enamel with material Tide. The last [QA](qa.md)
line should report zero issues. Open `build/enamel/beauty/f000000.png`
and inspect the emblem, edge highlights and silhouette. The [visibility
check](visibility.md) should report about 47,343 visible pixels at 320×320,
91% of the isolated enamel. The rim covers its edges. Use the
[masked measurements](direction.md) to set targets for future revisions.
Check framing at the intended delivery resolution as well.

Turn the shield away from the viewer as a negative control. This command
should **exit 3**. A successful command here would merit investigation.

```sh
"$SHOT" visibility props/compass.goose --draft --object Enamel --set turn=3.14 --out build/reverse
```

Expect `hidden` and zero visible enamel pixels. Inspect
`build/reverse/occlusion/f000000.png` for red coverage losses. If the
check reports `missing`, copy an exact path from `--scout --json`. For
`unsampled`, inspect the camera and geometry before blaming a blocker.

## Export and verify

Overrides apply to one invocation. Return to the front and leave the
live glow off for a portable GLB. The [Wayfinder guide](wayfinder.md)
describes the separate Godot shader overlay.

```sh
"$SHOT" props/compass.goose --at f0 --set glow=0 --export build/compass.glb
"$SHOT" orbit --input build/compass.glb --fit --draft --at f0 --still build/imported.png
```

Open `build/imported.png`. The fitted camera and lighting differ, so
compare the shape, paint and relief. Verify orientation, scale, variants
and any overlays in the [target engine](engine_checks.md). For animation
use `recipes export-animation` and seek the imported clip. Keep the source,
revision, options, output paths and preview with the delivery.

For a complete [Godot handoff](assets.md), return to the checkout and
follow `./goose-shot recipes package-godot`. Move the entire kit, then
repeat verification at the received path. Only run `--godot` on trusted
bundles. Inspect `verified.godot.checked` and `verified.godot.file_only`
to see which outputs received an engine check.

Return to the checkout to run `python3 tests/recipes.py`. It checks the
instructions in a temporary project including the expected failure.
Use `python3 tests/recipes.py --all` to run the other recipes too.
Add `--godot` to include the optional headless engine check.
For changes to these workflows update [the recipe list](../scripts/recipes.py)
and [its tests](../tests/recipes.py) together.
