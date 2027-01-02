"""Measure the carved cat against its source and check both normal map importers."""

import json
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile

from check import HERE, VALIDATOR

sys.path.insert(0, str(HERE.parent))
from export_animation import unpack
from png_reader import decode_png


def run(*cmd):
    result = sp.run(cmd, check=True, stdout=sp.PIPE, text=True)
    return result.stdout.strip()


def consumers(tmp):
    path = tmp / "applied.glb"
    doc, data = unpack(path)
    texture = doc["materials"][0]["normalTexture"]["index"]
    image = doc["images"][doc["textures"][texture]["source"]]
    view = doc["bufferViews"][image["bufferView"]]
    start = view["byteOffset"]
    pixels = b"".join(decode_png(data[start:start+view["byteLength"]], 3))
    assert len(pixels) == 1024*1024*3
    for channel in (0, 1):
        assert min(pixels[channel::3]) < 80 and max(pixels[channel::3]) > 176
    assert min(pixels[2::3]) >= 128
    (tmp / "normals.rgb").write_bytes(pixels)
    (tmp / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Carve"\n')
    commands = {
        "Godot": [os.getenv("GODOT", "godot"), "--headless", "--path", tmp, "--script", HERE / "carve.gd"],
        "Blender": [os.getenv("BLENDER", "blender"), "-b", "--factory-startup", "-t", "1",
                    "--python-exit-code", "1", "--python", HERE / "carve_blender.py", "--", tmp],
    }
    for name, args in commands.items():
        result = sp.run(args, timeout=90, text=True, stdout=sp.PIPE, stderr=sp.STDOUT)
        print(result.stdout, end="")
        result.check_returncode()
        if "ERROR:" in result.stdout or f"Carve {name} passed" not in result.stdout.splitlines():
            raise RuntimeError(f"No clean carve result from {name}")


def check(tmp):
    cat, sheet = tmp / "cat.glb", tmp / "cat.png"
    normals, depth = tmp / "normal.png", tmp / "depth.png"
    run("./goose-shot", "rig/footfall", "--set", "animal=1", "--set", "gait=-1", "--set", "stage=0",
        "--at", "f0", "--export", cat)
    exe = tmp / "measure"
    run("scripts/build", "bench/carve.goose", exe)
    tool = [exe, "--allow-files", ".", "--"]
    run(*tool, "draw", cat, sheet, "0", "0", normals, depth)
    errors = {}
    for case, args in (("base", []), ("applied", ["--normals", normals]), ("scaled", ["--depth", depth])):
        model = tmp / (case + ".glb")
        report = json.loads(run("./goose-shot", "carve", sheet, "--out", model, *args))
        if args:
            info = report["relief"]
            assert info["status"] == "applied" and info["mapped"] > 0 and info["moved"] > 0, info
        score = json.loads(run(*tool, "score", cat, model, "cat-face"))
        errors[case] = sum(row["mean"] for row in score.values()) / 2
        print("Cat face", case, errors[case], "heights", flush=True)
    assert max(errors["applied"], errors["scaled"]) < errors["base"], errors
    run("node", HERE / "validate.cjs", VALIDATOR, tmp / "applied.glb", tmp / "scaled.glb")
    consumers(tmp.resolve())


if __name__ == "__main__":
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        check(Path(folder))
