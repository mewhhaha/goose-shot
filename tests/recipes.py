"""Follow the agent skill and guide from an empty project using the real launcher."""

import argparse
import json
import math
from pathlib import Path
import re
import shlex
import shutil
import struct
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SKILL = ROOT / "skills/goose-shot/SKILL.md"
GUIDE = ROOT / "docs/recipes.md"


def run(cwd, *args, status=0):
    p = sp.run([ROOT / "goose-shot", *args], cwd=cwd, text=True, capture_output=True)
    assert p.returncode == status, (args, p.returncode, p.stdout, p.stderr)
    return p.stdout


def execute(cwd, command, status=0):
    tool, *args = shlex.split(command)
    assert tool in ("./goose-shot", "$SHOT")
    return run(cwd, *args, status=status)


def check_links():
    for path in (SKILL, GUIDE, ROOT / "AGENTS.md", ROOT / "docs/catalog.md"):
        links = re.findall(r"\]\(([^)]+)\)", path.read_text(encoding="utf-8"))
        assert links, path
        for link in links:
            page = "https://mewhhaha.github.io/goose-shot/"
            name = link.split("#")[0]
            if name.startswith(page):
                target = (ROOT / "docs" / name[len(page):]).resolve()
                assert target.is_relative_to(ROOT / "docs"), (path, link)
            else:
                target = (path.parent / name).resolve()
            assert target.is_relative_to(ROOT) and target.is_file(), (path, link)


def discovery(tmp):
    no_match = run(tmp, "recipes", "no_such_task", "--json")
    assert json.loads(no_match) == []
    run(tmp, "recipes", "--bogus", status=2)
    items = json.loads(run(tmp, "recipes", "--json"))
    tasks = {item["id"]: item for item in items}
    assert len(items) == len(tasks)
    assert f"include {len(tasks)} tasks" in (ROOT / "docs/llms.txt").read_text(encoding="utf-8")
    overview = run(tmp, "recipes")
    for key, row in tasks.items():
        assert key in overview and row["directory"] in ("project", "checkout")
        assert row["commands"] and row["expected"] and row["recovery"] and row["links"]
        assert all((ROOT / path).is_file() for path in row["links"])
    wave = run(tmp, "recipes", "raise", "hand")
    assert "PalmR" in wave and "wave=0" in wave
    assert json.loads(run(tmp, "recipes", "--json", "--", "RAISE", "hand")) == [tasks["raise-hand"]]
    exports = json.loads(run(tmp, "recipes", "export", "glb", "--json"))
    assert {"export-model", "export-animation"} <= {row["id"] for row in exports}
    assert json.loads(run(tmp, "recipes", "--json", "--", "--qa-name"))[0]["id"] == "frame-subject"

    for query, key in [("inverse kinematics", "pose-biped"), ("rig::attach", "pose-biped"),
                       ("automatic skin weights", "pose-biped"),
                       ("muscle strength", "catch-impact"), ("arm impulse", "catch-impact"),
                       ("quadruped", "animate-quadruped"), ("four legged", "animate-quadruped"),
                       ("feline paw profile", "animate-quadruped"),
                       ("webgpu", "choose-renderer"), ("untrusted wasm", "run-untrusted"), ("optical flow", "trace-video"), ("horse trot", "animate-quadruped"), ("dog gallop", "animate-quadruped"),
                       ("real animal", "copy-stride"), ("motion capture", "copy-stride"), ("beside photo", "copy-stride")]:
        assert json.loads(run(tmp, "recipes", query, "--json"))[0] == tasks[key]
    for query, key in [("key poses", "keyframe-character"), ("jerky animation", "review-motion"),
                       ("foot slide loop", "review-motion")]:
        assert json.loads(run(tmp, "recipes", query, "--json"))[0] == tasks[key], query
    for query, key in [("biped", "body::build"), ("keyed poses", "poses::apply"), ("foot lock", "body::reach"),
                       ("automatic skin weights", "weights::biped"),
                       ("signed tangent frames", "character::bind_tangents"),
                       ("quad::PawProfile", "quad::PawProfile"), ("quad::feline", "quad::feline"),
                       ("skinned mesh", "rig::attach"), ("muscle impact", "body::sample"),
                       ("rig/catch", "body::sample")]:
        matches = json.loads(run(tmp, "catalog", query, "--json"))
        assert key in {row["name"] for row in matches}

    entries = json.loads(run(tmp, "catalog", "--json"))
    files = {}
    kinds = {}
    for entry in entries:
        name = entry["name"]
        kinds[name] = {ref["kind"] for ref in entry["usages"]}
        for ref in entry["usages"]:
            path = ROOT / ref["path"]
            if path not in files:
                files[path] = path.read_text(encoding="utf-8").splitlines()
            code = files[path][ref["line"] - 1].strip()
            assert ref["line"] > 0 and code == ref["code"] and name in code, ref
            if ref["kind"] == "example":
                assert entry["example"] == f"{ref['path']}:{ref['line']}"
    assert {"example", "study", "guide"} <= kinds["name_material"]
    assert "study" in kinds["volume::splat"] and "guide" in kinds["qa::check"]
    assert "Study in studies/" in run(tmp, "catalog", "volume::splat", "--limit", "1")
    assert not list(tmp.iterdir())
    return tasks


def walkthrough(tmp, tasks):
    # Execute only the launcher lines. The caller supplies the temporary
    # working directory and absolute launcher path from the guide's preamble.
    skill = SKILL.read_text(encoding="utf-8").splitlines()
    commands = [s for s in skill if s.startswith("./goose-shot ")]
    assert all(line in commands for line in tasks["raise-hand"]["commands"])
    for command in commands:
        result = execute(tmp, command)
    assert (tmp / "examples/rig/postmark.cues").is_file()
    assert (tmp / "build/wave.png").read_bytes().startswith(b"\x89PNG")
    assert json.loads(result)["motion"]["rise_px"] > 100
    still = json.loads(execute(tmp, commands[-1] + " --set wave=0", status=3))
    assert still["motion"]["rise_px"] == 0 and still["frames"][-1]["findings"]

    results = {}
    for command in GUIDE.read_text(encoding="utf-8").splitlines():
        if command.startswith('"$SHOT" '):
            status = 3 if "--set turn=3.14" in command else 0
            results[command] = execute(tmp, command, status)

    def report(flag):
        text, = [value for cmd, value in results.items() if flag in cmd]
        return json.loads(text.splitlines()[-1])

    assert report("--pick")["object_path"] == "/Wayfinder/Enamel"
    assert report("--qa-strict")["issues"] == 0
    assert report("--min-visible")["frames"][0]["visible_fraction"] >= 0.9
    assert report("--set turn=3.14")["frames"][0]["state"] == "hidden"
    assert (tmp / "build/reverse/occlusion/f000000.png").is_file()
    assert (tmp / "build/compass.glb").read_bytes().startswith(b"glTF")
    assert (tmp / "build/imported.png").read_bytes().startswith(b"\x89PNG")


def rigging(tmp, tasks):
    # Use a second clean project so the walk cannot reuse the previous
    # walkthrough's courier assets.
    tmp.mkdir()
    for command in tasks["pose-biped"]["commands"]:
        execute(tmp, command)
    assert (tmp / "examples/rig/postmark.cues").is_file()
    assert (tmp / "build/stride.png").read_bytes().startswith(b"\x89PNG")

    def exported(label):
        doc = json.loads((tmp / "build" / f"{label}.gltf").read_bytes())
        return doc, {n["name"]: n for n in doc["nodes"] if "name" in n}

    for variant, expected in (("compact", 0.405), ("tall", 0.572)):
        doc, nodes = exported(variant)
        clip, = doc["animations"]
        assert clip["channels"] and all(doc["accessors"][s["input"]]["count"] == 3 for s in clip["samplers"])
        for side in "LR":
            knee, foot = f"Knee{side}", f"Foot{side}"
            chain = (f"Hip{side}", knee, foot)
            for parent, child in zip(chain, chain[1:]):
                assert any(doc["nodes"][i].get("name") == child for i in nodes[parent]["children"])
            length = sum(math.hypot(*nodes[name]["translation"]) for name in (knee, foot))
            assert abs(length - expected) < 1e-5, (variant, side, length)
    replay = run(tmp, "films/walker.goose", "--input", "build/tall.gltf", "--clip", "0", "--fit",
                 "--at", "f0,f30", "--qa", "--qa-name", "Paper", "--qa-strict")
    assert json.loads(replay.splitlines()[-1])["checked"] == 2

    checks = []
    for command in tasks["catch-impact"]["commands"]:
        result = execute(tmp, command)
        if " visibility " in command:
            checks.append((command, json.loads(result)["motion"]))
    assert (tmp / "build/catch.png").read_bytes().startswith(b"\x89PNG")
    (lift, up), (strike, down), (_, recovery) = checks
    assert 79 < up["rise_px"] < 81 and 54 < recovery["rise_px"] < 56
    assert -54 < down["rise_px"] < -52 and 67 < down["move_px"] < 69
    for cmd, override, metric in [(lift, "strength=1", "rise_px"), (strike, "impact=0", "move_px")]:
        result = json.loads(execute(tmp, f"{cmd} --set {override}", status=3))
        assert abs(result["motion"][metric]) < 1
        assert any(f["kind"] == "insufficient_motion" and f["metric"] == metric
                   for f in result["frames"][-1]["findings"])

    def effort(label):
        doc, nodes = exported(label)
        primitive, = doc["meshes"][nodes["Biceps"]["mesh"]]["primitives"]
        bounds = doc["accessors"][primitive["attributes"]["POSITION"]]
        return nodes["Weight"]["extras"], bounds["max"][2] - bounds["min"][2]

    hit, active = effort("hit")
    hold, resting = effort("hold")
    weak, _ = effort("weak")
    assert weak["target_rad"] == hold["target_rad"] and weak["load_kg"] == hold["load_kg"]
    assert weak["strength_Nm"] == 1 and weak["angle_rad"] == 0.12 and weak["biceps"] == 1
    assert hit["angle_rad"] == hold["angle_rad"] and abs(hit["angle_rad"] - 1.397) < 0.001
    assert abs(hit["velocity_rad_s"] - hold["velocity_rad_s"] + 5.44) < 0.01
    assert hit["biceps"] == 1 and abs(hold["biceps"] - 0.42) < 0.01
    assert active > resting + 0.006  # More than 6 mm of bulge at the same angle.


def choreography(tmp, tasks):
    """Edit a pose sheet in a new project without compiling, then review it."""
    tmp.mkdir()
    commands = tasks["keyframe-character"]["commands"]
    for command in commands:
        report = execute(tmp, command)
    assert json.loads(report)["status"] == "pass" and (tmp / "build/figure.png").is_file()
    slide, = json.loads(execute(tmp, "./goose-shot motion films/figure.goose --set stage=0 --planted FootL", 3))["findings"]
    assert slide["kind"] == "slide" and slide["joint"] == "FootL"

    sheet = tmp / "examples/rig/mannequin.json"
    poses = json.loads(sheet.read_text())
    poses["poses"][1]["move"]["Pelvis"][1] = -.1
    sheet.write_text(json.dumps(poses))
    lows = [next(j["low"] for j in json.loads(text)["joints"] if j["joint"] == "Pelvis")
            for text in (report, execute(tmp, "./goose-shot motion films/figure.goose --set stage=0 --range 0:20"))]
    assert lows[1] > lows[0] + .05, lows
    poses["poses"][1]["turn"]["Elbow"] = [0, 0, 0]
    sheet.write_text(json.dumps(poses))
    p = sp.run([ROOT / "goose-shot", "films/figure.goose", "--at", "f0", "--lint"], cwd=tmp, text=True, capture_output=True)
    assert p.returncode and 'pose 1 (dip): unknown joint "Elbow". Joints: Pelvis' in p.stderr, p.stderr

    for command in tasks["review-motion"]["commands"]:
        report = execute(tmp, command)
    assert json.loads(report)["status"] == "pass"
    stepped = json.loads(execute(tmp, "./goose-shot motion build/bow.glb --planted ForeL", 3))
    assert {f["kind"] for f in stepped["findings"]} == {"slide"}


def quadruped(tmp, tasks):
    tmp.mkdir()
    commands = tasks["animate-quadruped"]["commands"]
    for command in commands:
        result = execute(tmp, command)
        if " --qa-strict" in command:
            assert json.loads(result.splitlines()[-1])["checked"] == 3
    motion = json.loads(result)["motion"]
    # Tip of the greyhound’s short white blaze at the default camera.
    assert abs(motion["rise_px"] + 11.39) < .6 and abs(motion["move_px"] - 11.71) < .6
    for setting in ("impact=0", "strength=1.8"):
        control = json.loads(execute(tmp, commands[-1] + " --set " + setting, status=3))
        assert control["motion"]["move_px"] < 3
        assert any(report["kind"] == "insufficient_motion" for report in control["frames"][-1]["findings"])
    for sheet in ("cat.png", "paw.png"):
        assert (tmp / "build" / sheet).read_bytes().startswith(b"\x89PNG")
    raw = (tmp / "build/horse.glb").read_bytes()
    assert raw[:4] == b"glTF"
    doc = json.loads(raw[20:20+struct.unpack_from("<I", raw, 12)[0]])
    skin, = doc["skins"]
    clip, = doc["animations"]
    assert len(skin["joints"]) == 25
    assert all(doc["accessors"][s["input"]]["count"] == 241 for s in clip["samplers"])
    assert "Coat" in {node.get("name") for node in doc["nodes"] if node.get("skin") == 0}
    assert abs(doc["nodes"][0]["translation"][1] - 1.4) < 0.12

    def translation_z(name, frame):
        node, = (i for i in skin["joints"] if doc["nodes"][i]["name"] == "Skin_0_" + name)
        channel, = (c for c in clip["channels"] if c["target"] == {"node": node, "path": "translation"})
        output = doc["accessors"][clip["samplers"][channel["sampler"]]["output"]]
        view = doc["bufferViews"][output["bufferView"]]
        start = 28 + struct.unpack_from("<I", raw, 12)[0] + view.get("byteOffset", 0) + output.get("byteOffset", 0)
        return struct.unpack_from("<f", raw, start + frame * view.get("byteStride", 12) + 8)[0]

    assert abs(translation_z("Pelvis", 27) - translation_z("Pelvis", 0) - 1.4 * 4.1) < 1e-4
    # In a left lead, the left shoulder reaches forward as the right
    # retracts just before the last forefoot lands. Check the actual skin.
    assert translation_z("ShoulderL", 13) > 0 > translation_z("ShoulderR", 13)
    assert translation_z("ShoulderL", 0) < 0 < translation_z("ShoulderR", 0)


def all_recipes(tmp, tasks, godot):
    for key, row in tasks.items():
        if key in ("raise-hand", "pose-biped", "catch-impact", "animate-quadruped",
                   "keyframe-character", "review-motion"):
            continue  # Already exercised by the walkthroughs.
        directory = tmp / key
        directory.mkdir()
        if key == "trace-video":
            if not shutil.which("node"):
                continue
            sample = Path("docs/site/trace-cat.json")
            (directory / sample.parent).mkdir(parents=True)
            shutil.copyfile(ROOT / sample, directory / sample)
        if key in ("carve-drawings", "walk-model"):
            sample = Path("docs/gallery/carve-sheet.jpg")
            (directory / sample.parent).mkdir(parents=True)
            shutil.copyfile(ROOT / sample, directory / sample)
        if key == "copy-stride":
            shutil.copytree(ROOT / "docs/gallery/horse-trot", directory / "docs/gallery/horse-trot")
        if key == "run-untrusted":
            if not shutil.which("bwrap"):
                continue
            # Stand in for the file somebody else sent.
            run(directory, "new", "films/download.goose", "orbit")
        if row["directory"] == "checkout":
            # Use private copies to keep manifest receipts and outputs isolated.
            for folder in ("examples", "studies", "src"):
                shutil.copytree(ROOT / folder, directory / folder)
            for path in ROOT.glob("game-*.json"):
                shutil.copyfile(path, directory / path.name)
        for command in row["commands"]:
            if "--godot" in command and not godot:
                continue
            execute(directory, command)
        if key == "copy-stride":
            # The walk is the control. It doesn't match a trot.
            report = json.loads(execute(directory, row["commands"][-1].replace("--clip 1", "--clip 0").replace("trot.png", "walk.png"), status=3))
            assert report["findings"][0]["kind"] == "pose"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--all", action="store_true", help="also run every recipe in a private directory")
    parser.add_argument("--godot", action="store_true", help="include optional Godot verification with --all")
    args = parser.parse_args()
    check_links()
    with tempfile.TemporaryDirectory(prefix="shot tasks ") as base:
        tmp = Path(base)
        tasks = discovery(tmp)
        walkthrough(tmp, tasks)
        rigging(tmp / "rig controls", tasks)
        choreography(tmp / "key poses", tasks)
        if args.all or args.godot:
            quadruped(tmp / "four legs", tasks)
            all_recipes(tmp, tasks, args.godot)
    print("Agent, biped, impact and negative controls passed with recipe links and catalog usages")
