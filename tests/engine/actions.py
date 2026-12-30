"""Check action metadata and repeatable Godot root motion on a prop and a rig."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from check import HERE, VALIDATOR


def check_actions():
    godot = os.environ.get("GODOT", "godot")
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "tests/actions.goose", "build/engine/actions"], check=True)
    subprocess.run(["build/engine/actions", "--allow-files", ".", "--"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(directory)
        for name in ("actions.gltf", "actions.glb", "rig-actions.glb", "rig-idle.gltf"):
            shutil.copyfile(Path("build") / name, tmp / name)
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, tmp / "actions.glb",
                        tmp / "actions.gltf", tmp / "rig-actions.glb", tmp / "rig-idle.gltf"], check=True)
        stationary = json.loads((tmp / "rig-idle.gltf").read_text())
        clip, = stationary["animations"]
        channel, = clip["channels"]
        root = clip["extras"]["goose_motion"]["root"]
        assert stationary["nodes"][root]["name"] == "Hip"
        assert channel["target"] == {"node": root, "path": "translation"}
        doc = json.loads((tmp / "actions.gltf").read_text())
        idle, walk, extracted = [action["extras"]["goose_motion"] for action in doc["animations"]]
        assert idle["displacement"] == [0, 0, 0]
        assert walk == dict(root=0, version=1, loop=True, mode="baked", displacement=[1, 0, 0])
        assert extracted["mode"] == "extracted"
        assert extracted["samples"] == [[0, 0, 0, 0], [0.5, 0.4, 0, 0], [1, 1, 0, 0]]
        (tmp / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Actions"\n')
        shutil.copyfile(HERE / "actions.gd", tmp / "actions.gd")
        subprocess.run([godot, "--headless", "--path", tmp, "--script", "res://actions.gd"],
                       check=True, timeout=60)


if __name__ == "__main__":
    check_actions()
