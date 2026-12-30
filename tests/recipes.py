"""Follow the agent skill and guide from an empty project using the real launcher."""

import argparse
import json
from pathlib import Path
import re
import shlex
import shutil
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
            target = (path.parent / link.split("#")[0]).resolve()
            assert target.is_relative_to(ROOT) and target.is_file(), (path, link)


def discovery(tmp):
    no_match = run(tmp, "recipes", "no_such_task", "--json")
    assert json.loads(no_match) == []
    run(tmp, "recipes", "--bogus", status=2)
    items = json.loads(run(tmp, "recipes", "--json"))
    tasks = {item["id"]: item for item in items}
    assert len(items) == len(tasks)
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


def all_recipes(tmp, tasks, godot):
    for key, row in tasks.items():
        if key == "raise-hand":
            continue  # Already exercised by the skill.
        directory = tmp / key
        directory.mkdir()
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
        if args.all or args.godot:
            all_recipes(tmp, tasks, args.godot)
    print("Agent walkthrough, negative controls, recipe links and catalog usages passed")
