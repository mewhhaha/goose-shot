"""Play the gallery's three Footfall animals and a shorter custom take in Godot 4."""
import argparse
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import tempfile
import zipfile

from check import HERE, VALIDATOR

ANIMALS = ("dog", "cat", "horse")


def check_clip(path, seconds):
    data = path.read_bytes()
    end = 20 + struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:end])
    binary = memoryview(data)[end + 8:]

    def values(index):
        accessor = doc["accessors"][index]
        view = doc["bufferViews"][accessor["bufferView"]]
        start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
        width = 4 * {"SCALAR": 1, "VEC3": 3, "VEC4": 4}[accessor["type"]]
        assert accessor["componentType"] == 5126 and view.get("byteStride", width) == width
        return binary[start:start + width * accessor["count"]]

    names = [node["name"] for node in doc["nodes"]]
    assert len(set(names)) == len(names)
    skin, = doc["skins"]
    joints = names[:25]
    assert [names[i] for i in skin["joints"]] == ["Skin_0_" + name for name in joints]
    coat, = [node for node in doc["nodes"] if "skin" in node]
    assert coat["name"] == "Coat" and coat["skin"] == 0
    surface, = doc["meshes"][coat["mesh"]]["primitives"]
    assert {"POSITION", "COLOR_0", "JOINTS_0", "WEIGHTS_0"} <= surface["attributes"].keys()
    clip, = doc["animations"]
    targets = {}
    for channel in clip["channels"]:
        sampler = clip["samplers"][channel["sampler"]]
        times = doc["accessors"][sampler["input"]]
        assert times["count"] == doc["accessors"][sampler["output"]]["count"] == 1 + seconds * 60
        assert times["min"] == [0] and times["max"] == [seconds]
        target = channel["target"]
        assert sampler.get("interpolation", "LINEAR") == "LINEAR"
        targets[names[target["node"]], target["path"]] = values(sampler["input"]), values(sampler["output"])
    assert all((name, "rotation") in targets for name in joints)
    assert ("Pelvis", "translation") in targets
    # Both hierarchies must play byte-identical times and values, including at
    # rotations where the engine's Euler round trip loses some precision.
    for (name, axis), track in targets.items():
        if name in joints:
            assert targets["Skin_0_" + name, axis] == track, (path, name, axis)
    return joints


def check(render):
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    film = base / "footfall"
    sp.run(["scripts/build", "examples/rig/footfall.goose", film], check=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        project = Path(folder)
        with zipfile.ZipFile("docs/gallery/footfall-godot.zip") as archive:
            archive.extractall(project)
        models = [project / (name + ".glb") for name in ANIMALS]
        custom = project / "dip.glb"
        sp.run([film, "--allow-files", ".", "--", "--set", "stage=0", "--set", "animal=0",
                "--set", "strength=0.4", "--set", "impact=0.8", "--range", "0:120",
                "--export-animation", custom], check=True)
        sp.run(["node", HERE / "validate.cjs", VALIDATOR, *models, custom], check=True)
        joints = check_clip(custom, 2)
        for path in models:
            assert check_clip(path, 4) == joints
        shutil.copyfile(HERE / "footfall.gd", project / "proof.gd")
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [os.environ.get("GODOT", "godot"), *mode, "--path", project,
                "--fixed-fps", "60", "--script", "res://proof.gd"]
        if render:
            args.extend(["--", "--render"])
        run = sp.run(args, text=True, stdout=sp.PIPE, stderr=sp.STDOUT, timeout=120)
        print(run.stdout, end="")
        run.check_returncode()
        if "ERROR:" in run.stdout or "Played Footfall and the custom take" not in run.stdout.splitlines():
            raise SystemExit("Godot did not finish Footfall cleanly")
        if render:
            for animal in ANIMALS:
                image = project / f"footfall-{animal}.png"
                shutil.copyfile(image, base / image.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="also check all three animals on a display")
    check(parser.parse_args().render)
