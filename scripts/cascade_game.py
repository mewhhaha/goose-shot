"""Assemble the playable Godot project from Goose source, with an optional ZIP."""
import argparse
from pathlib import Path
import shutil
import subprocess
import zipfile


ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "examples/game/cascade"
TARGET = ROOT / "build/cascade-game"
SOURCE = [ASSETS / file for file in ("project.godot", "cascade.tscn", "cascade.gd", "controls.gd")]
SOURCE += [ROOT / "engine/godot/goose_bodies.gd", ROOT / "LICENSE"]


def build(push, archive):
    TARGET.mkdir(parents=True, exist_ok=True)
    clip = TARGET / "cascade.glb"
    command = ["./goose-shot", "cascade"]
    if push is not None:
        command.extend(["--set", f"push={push}"])
    subprocess.run([*command, "--export-animation", clip.relative_to(ROOT)], cwd=ROOT, check=True)
    for source in SOURCE:
        shutil.copyfile(source, TARGET / source.name)
    if archive:
        # Only the sources and the fresh GLB, never editor state or test files.
        with zipfile.ZipFile(archive, "w") as bundle:
            for file in [*SOURCE, clip]:
                entry = zipfile.ZipInfo(file.name)
                entry.create_system = 3
                entry.external_attr = 0o100644 << 16
                bundle.writestr(entry, file.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
        print(f"Wrote {archive}")
    print(f"Run with godot --path {TARGET}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--push", type=float, help="Change the impulse in the baked clip")
    parser.add_argument("--zip", type=Path, help="Also write a standalone Godot project ZIP")
    args = parser.parse_args()
    build(args.push, args.zip)
