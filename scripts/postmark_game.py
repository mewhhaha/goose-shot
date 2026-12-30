"""Build the Postmark playback project from the Goose film and its dialogue cues."""
import argparse
from pathlib import Path
import shutil
import subprocess

from godot_zip import play_command, write_project

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "examples/game/postmark"
TARGET = ROOT / "build/postmark-game"


def build(archive):
    TARGET.mkdir(parents=True, exist_ok=True)
    film = ROOT / "build/engine/postmark"
    subprocess.run(["scripts/build", "examples/rig/postmark.goose", film], cwd=ROOT, check=True)
    files = {}
    for tall, name in enumerate(("compact.glb", "tall.glb")):
        files[name] = TARGET / name
        subprocess.run([film, "--allow-files", ".", "--", "--set", "stage=0", "--set", f"tall={tall}",
                        "--export-animation", files[name]], cwd=ROOT, check=True)
    for name in ("project.godot", "postmark.tscn", "replay.gd", "controls.gd", "README.txt", "LICENSE"):
        files[name] = TARGET / name
        shutil.copyfile((ROOT if name == "LICENSE" else ASSETS) / name, files[name])
    if archive:
        write_project(archive, files)
    print("Play with", play_command(TARGET))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, metavar="PATH", help="write the standalone Godot source project")
    build(parser.parse_args().zip)
