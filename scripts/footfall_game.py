"""Pack the three Footfall clips and a standalone Godot 4 playback project."""
import argparse
from pathlib import Path
import shutil
import subprocess

from godot_zip import check_archive, play_command, write_project

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "examples/game/footfall"
TARGET = ROOT / "build/footfall-game"
MODELS = ("dog.glb", "cat.glb", "horse.glb")


def build(archive):
    film = ROOT / "build/engine/footfall"
    source = ROOT / "examples/rig/footfall.goose"
    inputs = [ASSETS / file for file in ("project.godot", "main.tscn", "game.gd",
                                         "controls.gd", "meadow.gd", "README.txt")]
    inputs.append(ROOT / "LICENSE")
    files = {path.name: TARGET / path.name for path in inputs}
    files.update({name: TARGET / name for name in MODELS})
    check_archive(archive, [source, *(ROOT / "studies").glob("footfall*.goose"),
                            *inputs, *files.values()], executable=film)
    TARGET.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", source, film], cwd=ROOT, check=True)
    for animal, name in enumerate(MODELS):
        subprocess.run([film, "--allow-files", ".", "--", "--set", "stage=0",
                        "--set", f"animal={animal}", "--export-animation", files[name]],
                       cwd=ROOT, check=True)
    for path in inputs:
        shutil.copyfile(path, files[path.name])
    if archive:
        write_project(archive, files)
    print("Play with", play_command(TARGET))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, metavar="PATH", help="write the standalone Godot project")
    build(parser.parse_args().zip)
