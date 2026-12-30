"""Rebuild Postmark at two proportions and play the exported clips in Godot 4."""
import argparse
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import tempfile

from check import HERE, VALIDATOR


def hierarchy(path, control=False):
    data = path.read_bytes()
    doc = json.loads(data[20:20 + struct.unpack_from("<I", data, 12)[0]])
    nodes = doc["nodes"]
    names = [node["name"] for node in nodes]
    assert len(set(names)) == len(names)
    assert doc["scenes"][0]["nodes"] == [names.index("Pelvis")]
    assert "skins" not in doc
    clip, = doc["animations"]
    targets = set()
    for channel in clip["channels"]:
        sampler = clip["samplers"][channel["sampler"]]
        times = doc["accessors"][sampler["input"]]
        assert times["count"] == doc["accessors"][sampler["output"]]["count"] == 181
        assert times["min"] == [0] and times["max"] == [3]
        assert sampler.get("interpolation", "LINEAR") == "LINEAR"
        target = channel["target"]
        targets.add((names[target["node"]], target["path"]))
    assert {("Pelvis", "translation"), ("FootL", "rotation"), ("FootR", "rotation"),
            ("IrisR", "scale"), ("ElbowR", "rotation")} <= targets
    expressive = {("Jaw", "rotation"), ("Mouth", "scale"), ("Paw", "rotation")}
    if control:
        assert {("Mouth", "scale"), ("Tongue", "scale")}.isdisjoint(targets)
    else:
        assert expressive <= targets
    return [(node["name"], node.get("children", [])) for node in nodes]


def check(render=False):
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    film = base / "postmark"
    sp.run(["scripts/build", "examples/rig/postmark.goose", film], check=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder)
        compact, tall, control = [tmp / name for name in ("postmark.glb", "tall.glb", "control.glb")]

        def bake(path, *settings):
            args = [film, "--allow-files", ".", "--", "--set", "stage=0"]
            for value in settings:
                args.extend(["--set", value])
            sp.run([*args, "--export-animation", path], check=True)

        # Overwrite one asset, then restore its original controls at the same path.
        bake(compact)
        original = compact.read_bytes()
        bake(compact, "tall=1")
        compact.rename(tall)
        bake(compact, "tall=0")
        assert original == compact.read_bytes() != tall.read_bytes()
        bake(control, "wave=0", "talk=0")
        sp.run(["node", HERE / "validate.cjs", VALIDATOR, compact, tall, control], check=True)
        assert hierarchy(compact) == hierarchy(tall) == hierarchy(control, True)
        shutil.copyfile(HERE / "postmark.gd", tmp / "postmark.gd")
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Postmark"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [os.environ.get("GODOT", "godot"), *mode, "--path", tmp, "--script", "res://postmark.gd"]
        if render:
            args.extend(["--", "--render"])
        run = sp.run(args, text=True, stdout=sp.PIPE, stderr=sp.STDOUT, timeout=90)
        print(run.stdout)
        run.check_returncode()
        if "ERROR:" in run.stdout or "Replayed Postmark and verified both builds" not in run.stdout:
            raise SystemExit("Godot did not finish Postmark cleanly")
        if render:
            for build in ("short", "tall"):
                for frame in (0, 76, 158):
                    image = tmp / f"postmark-{build}-{frame}.png"
                    shutil.copyfile(image, base / image.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="also check silhouettes on a display")
    check(parser.parse_args().render)
