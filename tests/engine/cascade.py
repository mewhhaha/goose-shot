"""Regenerate Cascade twice and play each standalone project in Godot."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile


HERE = Path(__file__).resolve().parent
GALLERY = Path("docs/gallery")
VALIDATOR = "2.0.0-dev.3.10"


def exercise(godot, folder, push, render):
    archive = folder / "game.zip"
    generate = [sys.executable, "scripts/cascade_game.py", "--zip", archive]
    if push is not None:
        generate.extend(["--push", str(push)])
    subprocess.run(generate, check=True)
    with zipfile.ZipFile(archive) as project:
        if push is None:
            with zipfile.ZipFile(GALLERY / "cascade-godot.zip") as bundled:
                if project.namelist() != bundled.namelist() or any(
                        project.read(name) != bundled.read(name) for name in project.namelist()):
                    raise SystemExit("Rebuild the published Cascade project")
            if project.read("cascade.glb") != (GALLERY / "cascade.glb").read_bytes():
                raise SystemExit("Rebuild the Cascade clip")
        project.extractall(folder)
    subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, folder / "cascade.glb"], check=True)
    shutil.copyfile(HERE / "cascade.gd", folder / "proof.gd")
    engine = [godot, "--path", folder, "--fixed-fps", "120", "--script", "res://proof.gd"]
    if render:
        engine.extend(["--disable-vsync", "--audio-driver", "Dummy", "--", "--render"])
    else:
        engine.append("--headless")
    result = subprocess.run(engine, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=90)
    print(result.stdout)
    result.check_returncode()
    rows = re.findall(r"^live=(true|false) count=11 last_tick=(\d+) sample=([0-9.]+)$",
                      result.stdout, re.MULTILINE)
    if "ERROR:" in result.stdout or [row[0] for row in rows] != ["true", "false"]:
        raise SystemExit("Game did not complete both runs cleanly")
    if render:
        shutil.copyfile(folder / "cascade-game.png", "build/cascade-game.png")
    return [float(row[2]) for row in rows]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="Capture a frame on a real display or Xvfb")
    args = parser.parse_args()
    godot = os.environ.get("GODOT", "godot")
    version = subprocess.check_output([godot, "--version"], text=True).strip()
    if not version.startswith("4.7.2.stable"):
        raise SystemExit(f"Expected Godot 4.7.2 stable, found {version}")
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as temp:
        alternate = exercise(godot, Path(temp), 0.82, False)
        default = exercise(godot, Path(temp), None, args.render)
    if abs(default[0] - alternate[0]) > 0.001 or alternate[1] - default[1] < 0.01:
        raise SystemExit("The new impulse should change only the exported animation")
    print("Both projects passed. The baked impulse changed only clip playback.")


if __name__ == "__main__":
    main()
