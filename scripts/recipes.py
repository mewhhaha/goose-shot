"""Find Goose Shot workflows by task, command or example without running them."""

import argparse
import json
import re


def recipe(key, title, tags, commands, expected, recovery, links, directory="project"):
    return dict(id=key, title=title, tags=tags.split(), directory=directory,
                commands=["./goose-shot " + line for line in commands],
                expected=expected, recovery=recovery, links=links)


RECIPES = [
    recipe("setup", "Check the host and find an example",
           "install probe requirements compiler linux troubleshooting api catalog", [
               "probe --json",
               "list --json",
               "catalog Material.roughness --limit 1 --json",
           ],
           "Look for ready=true, example input paths and the Material fields.",
           "Read problems. Run ./goose-shot setup for missing compilers. Use new --with-assets for missing example data.",
           ["README.md", "docs/catalog.md"]),
    recipe("run-untrusted", "Run a film from an untrusted source in isolation",
           "sandbox untrusted unsafe download wasm webassembly isolate security review", [
               "sandbox --check --json",
               "sandbox films/download.goose --out build/untrusted --json -- --at f12 --draft --still still.png",
           ],
           "Look for ok=true and open build/untrusted/still.png. The film saw no project files, network or workers.",
           "Install bubblewrap if the check lists it. Name each runtime input or local package with --with PATH.",
           ["docs/sandbox.md", "docs/mcp.md"]),
    recipe("first-film", "Start a new film and render a contact sheet",
           "create scaffold project first frame still atlas preview draft beginner", [
               "new films/first.goose orbit --with-assets",
               "films/first.goose --info --json",
               "films/first.goose --at f0,f12,f24 --lint --json",
               "films/first.goose --draft --at f0,f12,f24 --atlas build/first.png --columns 3",
           ],
           "Open build/first.png and compare the pearl at the three selected frames.",
           "Use a fresh filename. Resolve the first compiler diagnostic from lint before rendering.",
           ["examples/orbit.goose", "docs/films.md", "docs/diagnostics.md"]),
    recipe("choose-renderer", "Check which renderer drew the frame",
           "webgpu wgpu device adapter hardware gpu cpu fallback driver opengl graphics", [
               "probe --devices --json",
               "orbit --draft --at f4 --preview-json --still build/automatic.png",
               "orbit --draft --at f4 --cpu --still build/cpu.png",
           ],
           "Read backend on the frame record and compare the two PNG files. A CPU fallback includes its reason.",
           "Use ./goose-shot gpu --setup to install wgpu. Add --gpu to require hardware and fail on fallback.",
           ["docs/gpu_preview.md", "docs/probe.md", "examples/orbit.goose"]),
    recipe("edit-material", "Adjust a material parameter within its bounds",
           "control set settings schema diagnostics color glaze roughness", [
               "celadon --params --json",
               "celadon --set glaze=0.16 --at f57 --lint --json",
               "celadon --set glaze=0.16 --at f57 --draft --still build/glaze.png",
           ],
           "Inspect the highlights on the cup in build/glaze.png.",
           "For out_of_range read min and max on stderr. Keep the same overrides during review and export.",
           ["examples/celadon.goose", "docs/diagnostics.md", "docs/textures.md"]),
    recipe("frame-subject", "Find and frame a named subject",
           "qa pick scout object path camera lights framing shield", [
               "game/wayfinder --draft --at f0 --scout --json",
               "game/wayfinder --draft --at f0 --pick 160,160 --lights --json",
               "game/wayfinder --draft --at f0,f12,f24 --qa --qa-name /Wayfinder/Enamel --qa-margin 10 --qa-strict",
           ],
           "The center pick hits Enamel. Read the final QA line for three checks and zero issues.",
           "Copy an unambiguous object_path from scout. For edge findings widen the framing and repeat at the output size.",
           ["examples/game/wayfinder.goose", "docs/qa.md"]),
    recipe("check-visibility", "Measure visible area and identify blockers",
           "occlusion coverage subject missing hidden shield object material mask cryptomatte exr", [
               "visibility game/wayfinder --draft --object Enamel --min-pixels 47000 --min-visible 0.9 --out build/enamel",
               "direction build/enamel/beauty --mask build/enamel/masks",
           ],
           "About 91% of the isolated enamel remains visible. The rim covers its edges.",
           "Inspect red losses in occlusion/. For an unsampled subject check the camera, scale and sample count.",
           ["docs/visibility.md", "docs/layers.md", "docs/direction.md"]),
    recipe("raise-hand", "Check that a courier raises a hand with a letter",
           "character animate animation wave movement rise motion rig asset input postmark negative control", [
               "new films/courier.goose rig/postmark --with-assets",
               "films/courier.goose --at f0,f30,f60 --lint --json",
               "films/courier.goose --draft --at f0,f30,f60 --atlas build/wave.png --columns 3",
               "films/courier.goose --draft --at f30 --qa --qa-name Paper --qa-strict",
               "visibility films/courier.goose --draft --at f0,f60 --object PalmR --min-rise-px 100",
           ],
           "Open build/wave.png. Paper is present at frame 30 and the visible palm rises about 136 px.",
           "Check wave, mail and the selected endpoints. Appending --set wave=0 to the last command should fail with exit 3.",
           ["examples/rig/postmark.goose", "docs/postmark.md", "docs/visibility.md"]),
    recipe("keyframe-character", "Animate a character from key poses in a JSON file",
           "pose poses sheet keyframe key animate animation timing jump crouch wave act perform json character", [
               "catalog poses::apply --limit 1 --json",
               "new films/figure.goose rig/mannequin --with-assets",
               "films/figure.goose --at f0,f14,f27,f40 --lint --json",
               "motion films/figure.goose --set stage=0 --planted FootL:0-20 --planted FootR:34-90 --atlas build/figure.png",
           ],
           "Look for status pass and open build/figure.png. The figure crouches, jumps, lands and waves.",
           "Edit examples/rig/mannequin.json in the project and rerun without compiling. Errors name the pose and joint. "
           "Repeat the last command with --planted FootL for the whole clip. The jump should fail it with exit 3.",
           ["docs/poses.md", "docs/motion.md", "examples/rig/mannequin.goose", "examples/rig/playbow.goose"]),
    recipe("review-motion", "Find jumps, sliding feet, wrong leg bends and loop seams in an animation",
           "motion animation jerky snap pop jitter foot slide loop seam hold key poses glb clip review", [
               "new films/bow.goose rig/playbow --with-assets",
               "films/bow.goose --set stage=0 --export-animation build/bow.glb",
               "motion build/bow.glb --planted HindL --planted HindR",
               "motion films/bow.goose --set animal=1 --set stage=0 --planted HindL --planted HindR --atlas build/bow.png",
           ],
           "Both reports have status pass. Read key_poses, holds and the range of each joint, then open build/bow.png.",
           "Add --planted ForeL to see a failure with exit 3. The dog steps forward into the bow. "
           "Read the joint and frame of each finding and inspect the frames on both sides.",
           ["docs/motion.md", "docs/poses.md", "docs/qa.md", "examples/rig/playbow.goose"]),
    recipe("pose-biped", "Pose and reload a biped with adjustable leg lengths",
           "build body skeleton adult character humanoid joints measurements shoulder arm spread "
           "ik inverse kinematics hand foot lock planted pole limits automatic skin weights rig mesh sleeve animation gltf "
           "character::load_affine animated joint scale signed tangent frames", [
               "catalog character::load_affine --limit 1 --json",
               "catalog character::bind_tangents --limit 1 --json",
               "catalog body::adult --limit 1 --json",
               "catalog body::build --limit 1 --json",
               "catalog body::reach --limit 1 --json",
               "catalog weights::biped --limit 1 --json",
               "catalog rig::attach --limit 1 --json",
               "new films/walker.goose rig/postmark --with-assets",
               "films/walker.goose --params --json",
               "films/walker.goose --set stage=0 --at f0,f15,f30 --export-animation build/compact.gltf",
               "films/walker.goose --set stage=0 --set tall=1 --at f0,f15,f30 --export-animation build/tall.gltf",
               "films/walker.goose --input build/tall.gltf --clip 0 --fit --at f0,f30 --draft "
               "--atlas build/stride.png --columns 2 --jobs 1",
           ],
           "Compare the KneeL and FootL translation lengths. They sum to 0.405 m for compact and 0.572 m for tall. "
           "Inspect the reloaded clip in build/stride.png.",
           "Use logical joint names and local translations. Keep stage off for both clips. "
           "For a missed foot goal inspect body::reach residual and shorten the stride.",
           ["docs/body.md", "docs/body_weights.md", "docs/characters.md", "docs/rigging.md", "docs/postmark.md", "examples/rig/postmark.goose"]),
    recipe("catch-impact", "Measure elbow strength and a timed impact",
           "joint motor biceps triceps muscle effort activation torque load lift arm weight "
           "impulse reaction hit recovery velocity gravity physics negative control", [
               "catalog body::Motor --limit 1 --json",
               "new films/lift.goose rig/catch --with-assets",
               "films/lift.goose --params --json",
               "films/lift.goose --draft --at f59,f60,f71,f85 --atlas build/catch.png --columns 2 --jobs 1",
               "films/lift.goose --at f60 --export build/hit.gltf",
               "films/lift.goose --at f60 --set impact=0 --export build/hold.gltf",
               "films/lift.goose --at f60 --set impact=0 --set strength=1 --export build/weak.gltf",
               "visibility films/lift.goose --draft --object Plate1 --jobs 1 --at f0,f45 --min-rise-px 70",
               "visibility films/lift.goose --draft --object Plate1 --jobs 1 --at f60,f71 --min-move-px 60",
               "visibility films/lift.goose --draft --object Plate1 --jobs 1 --at f71,f90 --min-rise-px 45",
           ],
           "Plate1 rises about 80 px, drops 53 px and rises 55 px. At frame 60 the hit changes velocity "
           "by -5.44 rad/s at the same angle. Compare the Weight extras in hit.gltf, hold.gltf and weak.gltf. "
           "Reducing strength to 1 N m leaves the arm at 0.12 rad.",
           "Keep the camera and draft size fixed. Repeat the first visibility check with --set strength=1 "
           "or the second with --set impact=0. Each negative control should exit 3.",
           ["examples/rig/catch.goose", "studies/lifting.goose", "docs/catch.md", "docs/body.md",
            "docs/muscle.md", "docs/visibility.md"]),
    recipe("trace-video", "Draw bones on a local image, track a video and export a skinned model",
           "silhouette outline image video pose optical flow skeleton bones animation mask reference photo texture tracking", [
               "catalog trace::inflate --limit 1 --json",
               "trace docs/site/trace-cat.json --out build/tabby.glb --project-out build/tabby.json --json",
               "orbit --input build/tabby.glb --clip 0 --fit --at f12 --size 480x320 --draft --still build/tabby.png",
           ],
           "Look for 23 joints, 36 keys, an editable JSON project and a posed tabby in build/tabby.png.",
           "Use Node.js 18.3+ and a fresh output directory. Review uncertain keys in Trace. "
           "Attach the original with --media to retrack a saved project.",
           ["docs/trace.md", "docs/trace.html", "docs/site/trace-cat.json", "docs/trace-tracking.md"], "checkout"),
    recipe("carve-drawings", "Carve a textured model from drawings of every side",
           "image to model picture concept art turnaround sheet normal map depth relief eight views silhouette hull character creature prop 3D", [
               'carve --prompt "a tabby cat with white legs"',
               "carve docs/gallery/carve-sheet.jpg --height 0.38 --out build/carved.glb --proof build/carved.png",
               "orbit --input build/carved.glb --fit --at f12 --size 480x320 --draft --still build/carved-turn.png",
           ],
           "Look for a prompt with eight numbered views, a mismatch below 0.06 in every view and a tabby in both pictures.",
           "Give the prompt and one picture to any image maker. If a view fails, look at its column in the proof "
           "and draw that view again. For shallow features, add a matching --normals or --depth PNG "
           "and check relief.status. Choose new outputs or add --force.",
           ["docs/carve.md", "docs/gallery/carve-sheet.jpg", "docs/unwrap.md"], "checkout"),
    recipe("animate-quadruped", "Rig a dog, cat or horse and verify its response to a hit",
           "footfall quadruped animal four legged walk trot transition gallop rotary transverse run lead front hind foot placement "
           "feline canine paw profile hooves carpus hock coupling recovery Jockey model automatic skin weights "
           "paws pad contact follow_foot fur coat texture gait phase timing animation GLB Godot strength impact", [
               "catalog quad::build --limit 1 --json",
               "catalog quad::PawProfile --limit 1 --json",
               "catalog weights::quadruped --limit 1 --json",
               "catalog gait::transition --limit 1 --json",
               "catalog gait::run --limit 1 --json",
               "catalog quad::plant_coupled --limit 1 --json",
               "catalog gait::absorb --limit 1 --json",
               "new films/trail.goose rig/footfall --with-assets",
               "films/trail.goose --params --json",
               "films/trail.goose --draft --set animal=1 --at f43,f108,f173 --atlas build/cat.png --columns 3 --jobs 1",
               "films/trail.goose --draft --set gait=3 --set view=0 --set follow_foot=1 "
               "--at f11,f12,f13,f14 --atlas build/paw.png --columns 2 --jobs 1",
               "films/trail.goose --set animal=2 --set gait=3 --set lead_left=1 --set stage=0 "
               "--at f0,f11,f22 --qa --qa-name Coat --qa-strict",
               "films/trail.goose --set animal=2 --set gait=3 --set lead_left=1 --set stage=0 "
               "--export-animation build/horse.glb",
               "visibility films/trail.goose --draft --object Nose --set stage=0 --set strength=0.4 "
               "--set impact=0.8 --at f90,f98 --min-move-px 10 --jobs 1",
           ],
           "Open the cat contact sheet, the dog's paw close-up and the four-second left-lead horse gallop. "
           "In paw.png watch the wrist settle and rise over a flat paw. The toe lines are painted. "
           "The last command checks the dog's nose. It drops about 11.4 px as the shoulders give.",
           "Keep the camera, animal and times fixed. Repeat the last check with --set impact=0 or "
           "--set strength=1.8. Both controls should move less than 3 px and exit 3.",
           ["docs/footfall.md", "docs/quad.md", "docs/gait.md", "docs/gallop.md",
            "docs/quad_weights.md", "docs/run_measurements.md", "docs/greyhound.md",
            "studies/footfall_coat.goose", "examples/rig/footfall.goose"]),
    recipe("walk-model", "Give a carved or scanned model a skeleton and make it walk",
           "rig auto rigging autorig bind skeleton bones skin weights static mesh statue model GLB walk trot gallop "
           "cycle loop person creature animate in place game jump leap shelf run cat muscle breath", [
               "carve docs/gallery/carve-sheet.jpg --height 0.5 --out build/tabby.glb",
               "bind build/tabby.glb --out build/tabby-walk.glb --proof build/tabby-walk.png",
               "motion build/tabby-walk.glb --clip 0 --loop",
               "orbit --input build/tabby-walk.glb --clip 0 --fit --at f6 --size 480x320 --draft --still build/tabby-step.png",
           ],
           "Look for a cat with 37 joints, four clips, a motion review that passes and a tabby in mid-step in both pictures.",
           "A refusal names the fix, such as --turn 90 or arms away from the body. Name a horse with --like horse. "
           "Run the check command of each clip to review the planted feet as well.",
           ["docs/bind.md", "docs/feline.md", "docs/carve.md", "docs/motion.md", "docs/gallery/carve-sheet.jpg"], "checkout"),
    recipe("copy-stride", "Copy the steps of a real animal from photos or a video",
           "footage video film photo reference real animal stride gait dog horse cat realistic realism compare beside "
           "side by side bones angle trace motion capture mocap muybridge", [
               "rig/footfall --set animal=2 --set gait=-1 --export build/horse.glb",
               "footage docs/gallery/horse-trot",
               "bind build/horse.glb --like horse --clips walk --stride docs/gallery/horse-trot/stride.json --out build/horse-moves.glb",
               "beside build/horse-moves.glb docs/gallery/horse-trot --clip 1 --bones --out build/trot.png",
           ],
           "The last report passes, with every leg bone within 20 degrees of the photos on average. The sheet shows each photo above the model in the same pose.",
           "Replace --clip 1 with --clip 0, its walk. The report should fail with exit 3 and name the bones.",
           ["docs/footage.md", "docs/gaits.md", "docs/bind.md", "docs/gallery/horse-trot/marks.json"], "checkout"),
    recipe("check-contact", "Check planted feet against a floor",
           "plant slide foot contact motion world space gap penetration walk", [
               "contacts rig/plant examples/rig/plant.contacts.json",
           ],
           "Both walkers pass their stance windows with centimetre tolerances.",
           "Inspect failed_frames and the worst gap, penetration or slide. Check the axis and units in the plan.",
           ["examples/rig/plant.contacts.json", "docs/qa.md"], directory="checkout"),
    recipe("check-color", "Check lamp color, brightness and composition",
           "art direction mask area framing palette luminance centre center", [
               "game/signal --draft --at f12 --still build/lamp.png",
               "game/signal --draft --at f12 --pass object --still build/matte.png",
               "direction build/lamp.png --mask build/matte.png --mask-at 98,82 --area 0.02:0.03 "
               "--center-x 0.28:0.34 --luminance 0.70:0.90 --color FDE76A:12",
           ],
           "The lit lens occupies 2–3% of the frame and passes the four targets.",
           "Check the unlit frame separately. Confirm the mask and beauty were drawn at the same pose and resolution.",
           ["examples/game/signal.goose", "docs/direction.md"]),
    recipe("compare-render", "Compare two frame sequences for regressions",
           "diff image tolerance review visual regression baseline", [
               "orbit --draft --at f0,f12,f24 --stills build/original",
               "orbit --draft --at f0,f12,f24 --jobs 1 --stills build/repeat",
               "compare build/original build/repeat --out build/orbit-review",
           ],
           "The two renders match across all three frames.",
           "Inspect the worst frame and difference crop. Match names, sizes, seed and settings before changing tolerance.",
           ["docs/compare.md", "examples/orbit.goose"]),
    recipe("match-reference", "Fit a lighting control to a reference image",
           "optimize bounded search parameter camera light image target", [
               "celadon --at f30 --draft --size 120x72 --set key_x=1 --still build/key.png",
               "match celadon build/key.png --at f30 --draft --vary key_x=-1:1:3 --max-mae 0 --out build/key-fit",
               "compare build/key.png build/key-fit/best-f000030.png",
           ],
           "Three candidates recover key_x=1 with zero error.",
           "Check the pose and reference resolution. Refine the grid only inside the declared parameter range.",
           ["docs/compare.md", "examples/celadon.goose"]),
    recipe("export-model", "Export a shield GLB and inspect its reimport",
           "prop game asset static model gltf import roundtrip handoff shader", [
               "game/wayfinder --at f0 --set glow=0 --export build/compass.glb",
               "orbit --input build/compass.glb --fit --draft --at f0 --still build/imported.png",
           ],
           "Inspect the imported prop in build/imported.png. Check variants and scale in the target engine.",
           "Keep glow at zero for portable GLB. Add the optional Wayfinder overlay separately in Godot.",
           ["docs/wayfinder.md", "docs/interchange.md", "docs/engine_checks.md"]),
    recipe("export-animation", "Export and replay a transform clip",
           "glb gltf model animated animation tracks dominoes import roundtrip game subframes", [
               "cascade --export-animation build/dominoes.glb",
               "cascade --input build/dominoes.glb --clip 0 --at f0,f40 --draft --atlas build/dominoes.png --columns 2",
               "orbit --at f10,f15,f21 --animation-substeps 4 --export-animation build/nine-keys.glb",
           ],
           "Open build/dominoes.png to check the imported clip at two times. Orbit samples nine keys in 11/24 seconds.",
           "Keep the hierarchy stable. Use dedicated rig, morph or VAT export for changing vertices.",
           ["docs/interchange.md", "docs/cascade.md", "docs/vat.md"]),
    recipe("build-assets", "Plan and rebuild one manifest asset",
           "incremental dependencies cache pipeline game subset batch", [
               "assets game-assets.json --only ring --plan",
               "assets game-assets.json --only ring",
               "assets game-assets.json --only ring",
           ],
           "The plan names ring and the repeat build skips it.",
           "Check failed and blocked before using files on disk. Declare runtime reads in inputs and rerun after fixing them.",
           ["game-assets.json", "docs/assets.md"], directory="checkout"),
    recipe("make-prop", "Customize a seeded lantern from the prop library",
           "procedural brass lamp seed reusable generator model game asset", [
               "library brass posts --json",
               "library/lantern --set seed=10 --set posts=6 --set globe=0.8 --draft --at f0 --still build/lantern.png",
               "library/lantern --set seed=10 --set posts=6 --set globe=0.8 --export build/lantern.glb",
           ],
           "Inspect the six posts and amber globe in build/lantern.png, then load build/lantern.glb.",
           "Use whole numbers for seed and posts. --set seed changes the model and --seed changes pixel sampling.",
           ["docs/library.md", "examples/library/lantern.goose", "library/headland.goose"]),
    recipe("package-godot", "Package effects and verify them in Godot",
           "build deliver delivery bundle engine game handoff shader decals vat animation", [
               "assets game-effects.json --package build/effects-kit",
               "assets --verify build/effects-kit",
               "assets --verify build/effects-kit --godot",
           ],
           "Inspect the bundle inventory and verified.godot.checked. The last step requires Godot 4.7.2 and trusted files.",
           "Use a fresh destination and move the whole kit. On a missing sidecar rebuild the producer and repackage.",
           ["game-effects.json", "docs/assets.md", "docs/engine_checks.md"], directory="checkout"),
]


def search(query):
    words = re.findall(r"[a-z0-9]+", query.lower())
    if not words:
        return []
    matches = []
    for item in RECIPES:
        fields = [item["id"], item["title"], *item["tags"], *item["commands"]]
        text = " ".join(fields).lower()
        if all(word in text for word in words):
            matches.append(item)
    return sorted(matches, key=lambda item: item["id"] != "-".join(words))


def main():
    parser = argparse.ArgumentParser(prog="goose-shot recipes", description=__doc__)
    parser.add_argument("query", nargs="*", help="task words, recipe ID, command or example")
    parser.add_argument("--json", action="store_true", help="print matching recipes as an array")
    args = parser.parse_args()
    query = " ".join(args.query).strip()
    items = search(query) if query else RECIPES
    if args.json:
        print(json.dumps(items, indent=2))
    elif not query:
        for item in items:
            print(f"{item['id']:<20} {item['title']}")
        print("\nTry ./goose-shot recipes raise hand or see docs/recipes.md.")
    elif not items:
        print("No matching recipes. Try fewer words or run ./goose-shot recipes.")
    else:
        for item in items:
            print(f"{item['id']}  {item['title']}  ({item['directory']})")
            for command in item["commands"]:
                print("  " + command)
            print(item["expected"])
            print(item["recovery"])
            print("See", ", ".join(item["links"]), end="\n\n")


if __name__ == "__main__":
    main()
