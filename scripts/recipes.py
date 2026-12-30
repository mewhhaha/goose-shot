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
           "Open build/wave.png. Paper is present at frame 30 and the visible palm rises about 139 px.",
           "Check wave, mail and the selected endpoints. Appending --set wave=0 to the last command should fail with exit 3.",
           ["examples/rig/postmark.goose", "docs/postmark.md", "docs/visibility.md"]),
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
           "glb gltf model animated animation tracks dominoes import roundtrip game", [
               "cascade --export-animation build/dominoes.glb",
               "cascade --input build/dominoes.glb --clip 0 --at f0,f40 --draft --atlas build/dominoes.png --columns 2",
           ],
           "Open build/dominoes.png to check the imported clip at two times.",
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
