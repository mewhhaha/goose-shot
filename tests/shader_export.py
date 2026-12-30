"""Measure two instances of one surface program and a core glTF bake."""
from array import array
import json
from pathlib import Path
import subprocess
import sys

from export_animation import unpack

film = ["build/tests/examples/game/aegis", "--allow-files", ".", "--allow-fork", "--",
        "--size", "192x108", "--spp", "1"]
glb = Path("build/aegis.glb")


def run(frame, *args):
    return subprocess.check_output(film + ["--at", f"f{frame}", *args], text=True)


def values(frame, channel, *args):
    path = Path("build/aegis.pfm")
    run(frame, "--pass", channel, *args, "--still", path)
    magic, size, scale, raw = path.read_bytes().split(b"\n", 3)
    assert (magic, size, float(scale)) == (b"PF", b"192 108", -1)
    result = array("f", raw)
    if sys.byteorder != "little":
        result.byteswap()
    return result


run(12, "--set", "baked=1", "--export", glb)
doc, data = unpack(glb)
assert len(doc["images"]) == 4
for name in ["albedo", "metallic", "roughness"]:
    live, baked = values(12, name), values(12, name, "--input", glb)
    errors = [abs(a-b) for a, b in zip(live, baked)]
    print(name, "max", max(errors), "mean", sum(errors)/len(errors))
    assert max(errors) < (.006 if name == "albedo" else .0021), name
centers = []
for frame in [0, 24]:
    row = []
    edge = values(frame, "emission")
    for band in [0, 2]:
        lane = edge[band::3]
        center = sum((i % 192)*v for i, v in enumerate(lane))/sum(lane)
        print("edge", frame, band, center)
        row.append(center)
    centers.append(row)
assert all(left - right > 20 for left, right in zip(*centers)), centers
weak = values(12, "emission", "--set", "width=0.1")
wide = values(12, "emission", "--set", "width=0.9")
assert sum(wide) > 2 * sum(weak) > 0
assert values(12, "albedo", "--set", "width=0.9") == values(12, "albedo", "--set", "width=0.1")
for pos in ["62,54", "130,54"]:
    options = ["--pick", pos, "--json"]
    live, saved = [json.loads(run(12, *args, *options)) for args in ([], ["--input", glb])]
    assert live["object"] in (0, 4)
    for field in ("roughness", "metallic"):
        assert abs(live[field]-saved[field]) < .0021, field
