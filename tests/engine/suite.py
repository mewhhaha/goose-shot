"""Run independent engine checks on the outputs of the Goose toolchain."""
import argparse
import os
from pathlib import Path
import shlex
import subprocess as sp
import sys
import tempfile
import time

from check import VALIDATOR

ROOT = Path(__file__).resolve().parents[2]
BASE = Path("build/engine")
HERE = Path("tests/engine")
PYTHON = sys.executable
GODOT = os.environ.get("GODOT", "godot")
HEADLESS = ("check", "actions", "rig", "material_keys", "cutouts", "sprites", "joints")
RENDER = ("cascade", "postmark", "footfall", "wayfinder", "shaders", "chunks", "daylight",
          "gesture", "impostors", "vat", "wind", "volume", "decals", "valley",
          "breakwater", "downloads")
BLENDER = ("cutscene", "fibers", "layers", "trace", "carve")
CONFIRMATION = {
    "events": "Godot confirmed foot contact and hit windows at 15 and 144 Hz",
    "viseme": "Godot confirmed three dialogue curves and the independent blink",
    "pinna": "Both Pinna arms played Guard with the baked game materials",
}
CASES = HEADLESS + RENDER + ("events", "viseme", "variants", "pinna") + BLENDER


def run(*args):
    sp.run(args, check=True)


def validate(*models):
    run("node", HERE / "validate.cjs", VALIDATOR, *models)


def playback(name, *args):
    # A Godot script error can still leave the process running or exit
    # successfully. Require the final message from each SceneTree.
    result = sp.run([GODOT, *args], timeout=120, text=True, errors="replace", stdout=sp.PIPE, stderr=sp.STDOUT)
    print(result.stdout, end="", flush=True)
    result.check_returncode()
    if "ERROR:" in result.stdout or CONFIRMATION[name] not in result.stdout.splitlines():
        raise RuntimeError(f"No clean playback result for {name}")


def guest(stem):
    executable = BASE / stem
    run("scripts/build", f"tests/{stem}.goose", executable)
    run(executable, "--allow-files", ".", "--allow-fork", "--")


def standalone(name, render):
    """The three standalone GDScript consumers need files from Goose first."""
    if name == "pinna":
        run("scripts/build", "bench/pinna.goose", BASE / "pinna-demo")
        run(BASE / "pinna-demo", "--allow-files", ".", "--", "assets")
        files = ["pinna-polygon.glb", "pinna-clay.glb"]
    else:
        files = ["dialogue.glb"] if name == "viseme" else ["walk.glb", "walk.events.json"]
    guest(name)
    inputs = [ROOT / "build" / f for f in files]
    validate(*(f for f in inputs if f.suffix == ".glb"))
    with tempfile.TemporaryDirectory(dir=BASE) as folder:
        project = Path(folder)
        (project / "project.godot").write_text(
            'config_version=5\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n')
        args = ["--path", project, "--script", ROOT / HERE / f"{name}.gd", "--"]
        playback(name, "--headless", *args, *inputs)
        if name == "pinna" and render:
            playback(name, "--audio-driver", "Dummy", *args, *inputs, "--render")


def check(name, render):
    if name in CONFIRMATION:
        standalone(name, render)
    elif name == "variants":
        guest(name)
        run("scripts/build", "examples/game/shield.goose", "build/tests/examples/game/shield")
        run(PYTHON, "tests/variant_export.py")
        validate("build/variants/shield.glb")
        run("node", HERE / "variants.cjs")
    else:
        script = Path("bench/valley.py") if name == "valley" else HERE / (name + ".py")
        flags = ["--blender"] if name == "wayfinder" else []
        run(PYTHON, script, *flags)
        if render and name in RENDER:
            run(PYTHON, script, "--render")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true", help="print the available checks")
    parser.add_argument("--render", action="store_true", help="also check actual frames on a display")
    parser.add_argument("--only", choices=CASES, nargs="+", action="extend", help="limit the run to named consumers")
    args = parser.parse_args()
    if args.list:
        print("\n".join(CASES))
        return 0
    os.chdir(ROOT)
    BASE.mkdir(parents=True, exist_ok=True)
    Path("build/tests/examples/game").mkdir(parents=True, exist_ok=True)
    selected = list(dict.fromkeys(args.only or CASES))
    failed = []
    for case in selected:
        start = time.monotonic()
        print(f"\n=== {case} ===", flush=True)
        try:
            check(case, args.render)
        except (OSError, sp.SubprocessError, RuntimeError) as error:
            failed.append(case)
            print(f"FAIL {case} ({error})", file=sys.stderr, flush=True)
        else:
            print(f"PASS {case} ({time.monotonic() - start:.1f} s)", flush=True)
    print(f"\n{len(selected)-len(failed)}/{len(selected)} engine checks passed")
    if failed:
        retry = ["python3", sys.argv[0], *(["--render"] if args.render else []), "--only", *failed]
        print("Retry with", shlex.join(retry))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
