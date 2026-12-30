"""Optional camera and punctual light checks with Blender and Khronos."""
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from check import HERE, VALIDATOR


def read(path):
    blob = path.read_bytes()
    size, = struct.unpack_from("<I", blob, 12)
    return json.loads(blob[20:20+size])


def compare(a, b):
    if isinstance(a, dict):
        assert a.keys() == b.keys(), (a, b)
        for key in a:
            compare(a[key], b[key])
    elif isinstance(a, list):
        assert len(a) == len(b)
        for first, second in zip(a, b):
            compare(first, second)
    elif isinstance(a, (float, int)):
        assert math.isclose(a, b, rel_tol=1e-6, abs_tol=1e-6), (a, b)
    else:
        assert a == b


def check():
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    Path("build/tests").mkdir(parents=True, exist_ok=True)
    for name, source in [("orbit", "examples/orbit.goose"), ("cutscene", "tests/cutscene.goose")]:
        subprocess.run(["scripts/build", source, base/name], check=True)
    flags = ["--allow-files", ".", "--allow-fork", "--"]
    subprocess.run([base/"cutscene", *flags], check=True)
    script = HERE/"cutscene_blender.py"
    blender = [os.getenv("BLENDER", "blender"), "-b", "--factory-startup", "--python-exit-code", "1",
               "--python", script, "--"]
    with tempfile.TemporaryDirectory(dir=base) as folder:
        root = Path(folder)
        subprocess.run([*blender, "generate", root.resolve()], check=True)
        for label in ("camera", "light"):
            source, out = root/f"{label}.glb", root/f"{label}-out.glb"
            subprocess.run([base/"orbit", *flags, "--input", source, "--at", "f0", "--export", out], check=True)
            a, b = read(source), read(out)
            assert len(a["cameras"]) == 1
            compare(a["cameras"], b["cameras"])
            if label == "light":
                key = "KHR_lights_punctual"
                assert key in a["extensionsRequired"] and key in b["extensionsRequired"]
                compare(a["extensions"][key], b["extensions"][key])
        subprocess.run([base/"orbit", *flags, "--input", "build/tests/crane.glb", "--clip", "0",
                        "--at", "f0,f12,f24", "--export-animation", root/"crane-out.glb"], check=True)
        subprocess.run(["node", HERE/"validate.cjs", VALIDATOR, "build/tests/crane.glb",
                        *sorted(root.glob("*.glb"))], check=True)
        subprocess.run([*blender, "verify", root.resolve()], check=True)


if __name__ == "__main__":
    check()
