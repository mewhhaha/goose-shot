"""Independent validation of a Goose bind mesh and editable animation in Godot."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from check import HERE, VALIDATOR


def check_rig():
    godot = os.environ.get("GODOT", "godot")
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "tests/rig_export.goose", "build/engine/rig"], check=True)
    subprocess.run(["build/engine/rig", "--allow-files", ".", "--"], check=True)
    subprocess.run(["scripts/build", "tests/scene_skin.goose", "build/engine/scene_skin"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(directory)
        for name in ("rig.gltf", "rig.glb"):
            shutil.copyfile(Path("build") / name, tmp / name)
        for name in ("mixed.glb", "mixed.gltf"):
            subprocess.run(["build/engine/scene_skin", "--allow-files", ".", "--",
                            "--export-animation", tmp / name], check=True)
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, tmp / "rig.glb", tmp / "rig.gltf",
                        tmp / "mixed.glb", tmp / "mixed.gltf"],
                       check=True)
        # A skinned node's parent does not contribute to final positions.
        doc = json.loads((tmp / "rig.gltf").read_text())
        roots = doc["scenes"][0]["nodes"]
        mesh = next(i for i in roots if "skin" in doc["nodes"][i])
        roots[roots.index(mesh)] = len(doc["nodes"])
        doc["nodes"].append({"children": [mesh], "translation": [11, -7, 3]})
        (tmp / "translated.gltf").write_text(json.dumps(doc))
        (tmp / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Rig"\n')
        shutil.copyfile(HERE / "rig.gd", tmp / "rig.gd")
        subprocess.run([godot, "--headless", "--path", tmp, "--script", "res://rig.gd"],
                       check=True, timeout=60)


if __name__ == "__main__":
    check_rig()
