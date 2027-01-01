"""Rebuild Footfall's WebAssembly and compare the live rig with native GLBs.

Run python3 tests/footfall_web.py after setup. Only Node and the pinned
compiler toolchain are needed. All cases share one browser solver instance.
"""
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess as sp
import sys
import tempfile
import zipfile

from export_animation import unpack
from normal_bake_export import add, rotate

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.probe import GOOSE


WASM = Path("docs/site/footfall.wasm")
ANIMALS = ("dog", "cat", "horse")
DEFAULT = dict(animal=0, gait=0, lead_left=0, strength=1, brace=0.4, impact=0, hit_time=1.5)
FULL = range(241)
HIT = [0, 89, 90, 91, 93, 99, 123, 240]
CUSTOM = {
    "walk": dict(DEFAULT, gait=1, strength=0.55, impact=0.8),
    "trot": dict(DEFAULT, animal=1, gait=2, strength=0.85, brace=0.7, impact=-1),
    "left": dict(DEFAULT, animal=2, gait=3, lead_left=1, strength=1.55, impact=0.8),
}


def rebuild(tmp):
    fresh = tmp / WASM.name
    compiler = os.environ.get("GOOSEW") or GOOSE / "goosew"
    sp.run([compiler, "bench/footfall_web.goose", "--target", "wasm-direct",
            "--wasm-max-pages", "128", "--wasm-fixed-regions", "-O2", "-o", fresh],
           check=True, env=dict(os.environ, GOOSEW_DAEMON="0"))
    assert fresh.read_bytes() == WASM.read_bytes(), f"Rebuild {WASM} from bench/footfall_web.goose"
    print(WASM, hashlib.sha256(fresh.read_bytes()).hexdigest())


def native(path, params, frames):
    args = [opt for key, value in params.items() for opt in ("--set", f"{key}={value}")]
    if frames != FULL:
        args += ["--at", ",".join(f"f{f}" for f in frames)]
    sp.run(["./goose-shot", "rig/footfall", "--set", "stage=0", *args, "--export-animation", path],
           check=True, stdout=sp.DEVNULL)


def feedback(frame, row, params, parents):
    """Use forward kinematics through each leg to verify the contact callback."""
    travel, speed, cycle, angle, mass, capacity, impulse, limited = row["effort"]
    animal = params["animal"]
    height = (0.55, 0.25, 1.4)[animal]
    sole = [height * s for s in ((0.042, 0.075), (0.08, 0.08), (0.085, 0.085))[animal]]
    expected_mass = (120, 200, 160)[animal] * height**3
    assert math.isclose(mass, expected_mass, rel_tol=1e-6)
    torque = 0.16 * mass * 9.81 * height * params["strength"] * (1 + 0.35 * params["brace"])
    assert math.isclose(capacity, torque, rel_tol=1e-6)
    push = 0.11 * mass * math.sqrt(9.81 * height) * params["impact"]
    assert math.isclose(impulse, push, rel_tol=1e-6)
    assert travel >= 0 and speed > 0 and cycle >= 0 and limited in (0, 1)
    if params["gait"]:
        assert math.isclose(travel, speed * frame / 60, rel_tol=1e-6)
    if not impulse or frame / 60 < params["hit_time"]:
        assert angle == row["activation"] == 0
    elif frame / 60 == params["hit_time"] + 0.05:
        assert angle * impulse > 0 and row["activation"] > 0
    for leg, (planted, load, x, y, z, residual) in enumerate(row["contacts"]):
        assert planted in (0, 1) and 0 <= load <= int(planted)
        assert y == 0 and 0 <= residual <= 0.00001 * height
        toe = 0.0
        if animal == 2 and params["gait"] == 3:
            toe = height * (0.05730 if leg < 2 else 0.05168)
        point = (0, -sole[leg // 2], toe)
        joint = 12 + leg * 4
        while joint is not None:
            local = row["bones"][joint]
            point = add(local[:3], rotate(local[3:], point))
            joint = parents.get(joint)
        assert math.dist((point[0], point[2]), (x, z)) < 1e-5 and point[1] >= -1e-5, (leg, frame, point)
        if planted:
            assert abs(point[1]) < 1e-5, (leg, frame, point)


def compare(path, params, frames, rows):
    doc, data = unpack(path)
    clip, = doc["animations"]
    nodes = doc["nodes"]
    names = [node["name"] for node in nodes]
    joints = doc["skins"][0]["joints"]
    assert [names[i] for i in joints] == ["Skin_0_" + n for n in names[:25]]
    assert names[12:25:4] == ["ForeL", "ForeR", "HindL", "HindR"]
    parents = {child: i for i, node in enumerate(nodes[:25]) for child in node.get("children", [])}

    def values(index):
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        fmt = {"SCALAR": "<f", "VEC3": "<3f", "VEC4": "<4f"}[acc["type"]]
        assert acc["componentType"] == 5126 and acc["count"] == len(frames)
        offset = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, data, offset + i * stride) for i in range(len(frames))]

    channels = {}
    for channel in clip["channels"]:
        target = channel["target"]
        sampler = clip["samplers"][channel["sampler"]]
        for (t,), f in zip(values(sampler["input"]), frames):
            assert abs(t - f / 60) < 2e-7, (path, f, t)
        channels[target["node"], target["path"]] = values(sampler["output"])

    maximum = 0
    for k, frame in enumerate(frames):
        row = next(rows)
        feedback(frame, row, params, parents)
        live = {}
        for i, local in enumerate(row["bones"]):
            for node in (i, joints[i]):
                live[node, "translation"] = local[:3]
                live[node, "rotation"] = local[3:]
                live[node, "scale"] = (1, 1, 1)
        attachments = ("EarL", "EarR", "Forelock", "ManePoll", "Mane", "ManeWithers")
        for name, turn in zip(attachments, row["sockets"]):
            live[names.index(name), "rotation"] = turn
        for key, value in live.items():
            node, field = key
            expected = channels[key][k] if key in channels else nodes[node][field]
            distance = math.dist(value, expected)
            if field == "rotation":
                distance = min(distance, math.dist(value, [-x for x in expected]))
            assert distance < 1e-5, (path, frame, names[node], field, value, expected)
            maximum = max(maximum, distance)
    print(f"{path.name}  {len(frames)} keys  maximum local TRS error {maximum:.3g}")


def main(tmp):
    rebuild(tmp)
    takes = []
    with zipfile.ZipFile("docs/gallery/footfall-godot.zip") as game:
        for i, name in enumerate(ANIMALS):
            model = tmp / f"{name}.glb"
            model.write_bytes(game.read(model.name))
            takes.append((model, dict(DEFAULT, animal=i), FULL))
            takes.append((tmp / f"{name}-gallop.glb", dict(DEFAULT, animal=i, gait=3), FULL))
    takes += [(tmp / f"{name}.glb", params, HIT) for name, params in CUSTOM.items()]
    requests = [[f / 60, *params.values()] for _, params, frames in takes for f in frames]
    raw = sp.check_output(["node", "tests/footfall_web.cjs"], input=json.dumps(requests).encode())
    rows = iter(json.loads(raw))
    for path, params, frames in takes:
        if params["gait"]:
            native(path, params, frames)
        compare(path, params, frames, rows)
    assert next(rows, None) is None
    print("Footfall WebAssembly parity, contacts, effort, rejected controls and 8 MiB limit passed")


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        main(Path(directory))
