"""Measure live wear against the game version, including non-worn placements."""
from array import array
import json
from pathlib import Path
import subprocess
import sys

from export_animation import unpack

film = ["build/tests/examples/game/enamel", "--allow-files", ".", "--allow-fork", "--",
        "--at", "f0", "--spp", "1", "--size", "192x108"]
model = Path("build/enamel.glb")
source = ["--input", model]


def run(*args):
    return subprocess.check_output(film+list(args), text=True)


def values(channel, *args):
    path = Path("build/enamel.pfm")
    run(*args, "--pass", channel, "--still", path)
    magic, size, scale, raw = path.read_bytes().split(b"\n", 3)
    assert (magic, size, float(scale)) == (b"PF", b"192 108", -1)
    result = array("f", raw)
    if sys.byteorder != "little":
        result.byteswap()
    return result


run("--set", "baked=1", "--export", model)
doc, data = unpack(model)
assert len(doc["images"]) == 4  # base color and packed scalars on each mug
for name in ["albedo", "metallic", "roughness"]:
    live, baked = values(name), values(name, *source)
    errors = [abs(a-b) for a, b in zip(live, baked)]
    print(name, "max", max(errors), "mean", sum(errors)/len(errors))
    assert max(errors) < (.006 if name == "albedo" else .0021), name
for pos in ["62,54", "129,54"]:
    options = ["--pick", pos, "--json"]
    a, b = json.loads(run(*options)), json.loads(run(*source, *options))
    assert a["object"] == b["object"] and a["object"] in (0, 4)
    for field in ("roughness", "metallic", "clearcoat"):
        assert abs(a[field]-b[field]) < .0021, field
