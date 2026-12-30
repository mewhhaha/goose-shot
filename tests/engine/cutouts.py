"""Check the material and texture as imported by Godot."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from check import HERE, VALIDATOR


def check_cutouts():
    godot = os.environ.get("GODOT", "godot")
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "tests/cutouts.goose", "build/engine/cutouts"], check=True)
    subprocess.run(["build/engine/cutouts", "--allow-files", ".", "--allow-fork", "--"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(directory)
        shutil.copyfile("build/cutouts.glb", tmp / "cutouts.glb")
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, tmp / "cutouts.glb",
                        "build/cutouts.gltf"], check=True)
        (tmp / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Cutouts"\n')
        shutil.copyfile(HERE / "cutouts.gd", tmp / "cutouts.gd")
        subprocess.run([godot, "--headless", "--path", tmp, "--script", "res://cutouts.gd"],
                       check=True, timeout=60)


if __name__ == "__main__":
    check_cutouts()
