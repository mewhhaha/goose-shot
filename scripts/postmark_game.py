"""Build the Postmark playback project from the Goose film and its dialogue cues."""
import argparse
from pathlib import Path
import shutil
import subprocess

from godot_zip import check_archive, play_command, write_project

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "examples/game/postmark"
TARGET = ROOT / "build/postmark-game"


def build(archive):
    film = ROOT / "build/engine/postmark"
    models = ("compact.glb", "tall.glb")
    sources = [ASSETS / name for name in ("project.godot", "postmark.tscn", "replay.gd", "controls.gd", "README.txt")]
    sources.append(ROOT / "LICENSE")
    files = {name: TARGET / name for name in (*models, *(p.name for p in sources))}
    check_archive(archive, [ROOT / "examples/rig/postmark.goose", ROOT / "examples/rig/postmark.cues",
                            *sources, *files.values()], executable=film)
    TARGET.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "examples/rig/postmark.goose", film], cwd=ROOT, check=True)
    for tall, name in enumerate(models):
        subprocess.run([film, "--allow-files", ".", "--", "--set", "stage=0", "--set", f"tall={tall}",
                        "--export-animation", files[name]], cwd=ROOT, check=True)
    for source in sources:
        shutil.copyfile(source, files[source.name])
    if archive:
        write_project(archive, files)
    print("Play with", play_command(TARGET))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, metavar="PATH", help="write the standalone Godot source project")
    build(parser.parse_args().zip)
