"""Read authored glTF curves without using Goose's samplers."""
import bisect
import math
from pathlib import Path
import struct

from export_animation import unpack


def check(path):
    doc, blob = unpack(path)
    clip, = doc["animations"]
    assert clip["name"] == "Trigger"

    def read(index):
        accessor = doc["accessors"][index]
        view = doc["bufferViews"][accessor["bufferView"]]
        assert accessor["componentType"] == 5126 and "byteStride" not in view
        width = {"SCALAR": 1, "VEC3": 3, "VEC4": 4}[accessor["type"]]
        offset = view["byteOffset"] + accessor.get("byteOffset", 0)
        return [struct.unpack_from(f"<{width}f", blob, offset + i*4*width)
                for i in range(accessor["count"])]

    def channel(node, field, mode):
        record, = (c for c in clip["channels"] if c["target"] == {"node": node, "path": field})
        sampler = clip["samplers"][record["sampler"]]
        assert sampler["interpolation"] == mode
        return [v for v, in read(sampler["input"])], read(sampler["output"])

    times, switch = channel(0, "translation", "STEP")
    assert times == [0, 0.5, 1]
    for seconds, expected in [(0.25, 0), (0.499999, 0), (0.5, 1), (0.75, 1)]:
        assert switch[bisect.bisect_right(times, seconds)-1] == (expected, 0, 0)
    times, door = channel(1, "translation", "CUBICSPLINE")
    assert times == [0, 0.25, 1.25] and len(door) == 9
    # Distinct start and end slopes expose swapped incoming/outgoing arrays.
    assert [v[0] for v in door[::3]] == [0, 1, 0.25]
    assert [v[0] for v in door[2::3]] == [0.5, 1, 0]
    for t, expected in [(0, 0), (0.125, 0.109375), (0.25, 0.25), (0.75, 0.71875), (1.25, 1)]:
        i = min(bisect.bisect_right(times, t)-1, len(times)-2)
        dt = times[i+1]-times[i]
        u = (t-times[i])/dt
        # Convert Hermite slopes to Bezier control points, then use de Casteljau.
        p, outgoing, incoming, q = (v[0] for v in door[3*i+1:3*i+5])
        control = [p, p + outgoing*dt/3, q - incoming*dt/3, q]
        while len(control) > 1:
            control = [a*(1-u)+b*u for a, b in zip(control, control[1:])]
        assert math.isclose(control[0], expected, abs_tol=1e-6)
    times, rotation = channel(0, "rotation", "LINEAR")
    assert times == [0, 1] and rotation == [(0, 0, 0, 1), (0, 0, 1, 0)]


if __name__ == "__main__":
    for kind in ("glb", "gltf"):
        check(Path("build") / f"curves.{kind}")
    print("independent animation curve checks passed")
