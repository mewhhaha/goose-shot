"""Assemble the playable Godot project from Goose source, with an optional ZIP."""
import argparse
from pathlib import Path
import shutil
import subprocess

from godot_zip import check_archive, play_command, write_project

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "examples/game/cascade"
TARGET = ROOT / "build/cascade-game"
SOURCE = [ASSETS / file for file in ("project.godot", "cascade.tscn", "cascade.gd", "controls.gd")]
SOURCE += [ROOT / "engine/godot/goose_bodies.gd", ROOT / "LICENSE"]


def build(push, archive):
    clip = TARGET / "cascade.glb"
    files = {file.name: TARGET / file.name for file in [*SOURCE, clip]}
    check_archive(archive, [ROOT / "examples/cascade.goose", *SOURCE, *files.values()],
                  executable=ROOT / "build/cascade")
    TARGET.mkdir(parents=True, exist_ok=True)
    command = ["./goose-shot", "cascade"]
    if push is not None:
        command.extend(["--set", f"push={push}"])
    subprocess.run([*command, "--export-animation", clip.relative_to(ROOT)], cwd=ROOT, check=True)
    for source in SOURCE:
        shutil.copyfile(source, TARGET / source.name)
    if archive:
        # Only the sources and the fresh GLB, never editor state or test files.
        write_project(archive, files)
    print("Play with", play_command(TARGET))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--push", type=float, help="Change the impulse in the baked clip")
    parser.add_argument("--zip", type=Path, help="Also write a standalone Godot project ZIP")
    args = parser.parse_args()
    build(args.push, args.zip)
