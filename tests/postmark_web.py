"""Compare the shipped solver with the two gallery GLBs and native impact exports.

After ./scripts/setup, run python3 tests/postmark_web.py from the repository root.
Node runs the browser ABI without a browser or any external packages.
"""

import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zipfile

from export_animation import unpack

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.probe import GOOSE


WASM = Path("docs/site/postmark.wasm")
COMPILER = os.environ.get("GOOSEW") or GOOSE / "goosew"
FULL = range(181)
HIT = [0, 74, 75, 76, 77, 79, 82, 104, 121, 180]  # 1.25 s contact at f75
DEFAULT = dict(tall=0, strength=1, brace=0.4, load=0, impact=0, hit_time=1.28)
DOWN = dict(DEFAULT, impact=0.8, hit_time=1.25)
UP = dict(DEFAULT, tall=1, strength=0.85, brace=0.7, load=0.08, impact=-1, hit_time=1.25)


# The three interactive presets, plus a weak arm at maximum load and bracing.
BAKES = {
    "yield": dict(DEFAULT, strength=0.55, load=0.22, impact=0.72),
    "resist": dict(DEFAULT, strength=1.55, load=0.22, impact=0.72),
    "upward": dict(DEFAULT, tall=1, impact=-1, hit_time=1.25),
    "limit": dict(DEFAULT, tall=1, strength=0.2, brace=1, load=0.5, impact=1, hit_time=1.11),
}


def rebuild(tmp):
    fresh = tmp / "postmark.wasm"
    subprocess.run([COMPILER, "bench/postmark_web.goose", "--target", "wasm-direct",
                    "--wasm-max-pages", "128", "--wasm-fixed-regions", "-O2", "-o", fresh],
                   check=True, env=dict(os.environ, GOOSEW_DAEMON="0"))
    assert fresh.read_bytes() == WASM.read_bytes(), f"Rebuild {WASM} from bench/postmark_web.goose"
    print(WASM, hashlib.sha256(fresh.read_bytes()).hexdigest())


def tracks(path, doc, data, frames):
    clip, = doc["animations"]

    def read(index):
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
        for (t,), f in zip(read(sampler["input"]), frames):
            assert abs(t - f / 60) < 2e-7, (path, f, t)
        channels[target["node"], target["path"]] = read(sampler["output"])
    assert (3, "rotation") in channels  # The GLB keeps the dialogue.
    return channels


def error(field, value, expected):
    distance = math.dist(value, expected)
    if field == "rotation":  # q and -q represent the same rotation
        return min(distance, math.dist(value, [-x for x in expected]))
    return distance


def compare(path, frames, samples):
    doc, data = unpack(path)
    nodes = doc["nodes"]
    joints = doc["skins"][0]["joints"]
    names = [nodes[i]["name"] for i in range(len(joints))]
    assert [nodes[i]["name"] for i in joints] == ["Skin_0_" + n for n in names]
    assert len(names) == 28 and names[3] == "Jaw" and names[24] == "FlexorR"

    channels = tracks(path, doc, data, frames)
    maximum = 0
    for k, frame in enumerate(frames):
        bones = samples[frame]["bones"]
        assert len(bones) == len(names) and bones[3] is None, (path, frame)
        for i, local in enumerate(bones):
            if i == 3:
                continue
            assert local is not None, (path, frame, names[i])
            for node in (i, joints[i]):
                for field, value in (("translation", local[:3]), ("rotation", local[3:]), ("scale", [1, 1, 1])):
                    key = (node, field)
                    expected = channels[key][k] if key in channels else nodes[node][field]
                    distance = error(field, value, expected)
                    assert distance < 1e-5, (path, frame, nodes[node]["name"], field, value, expected)
                    maximum = max(maximum, distance)
    print(f"{path.name}  {len(frames)} keys  maximum local TRS error {maximum:.3g}")


def check_hit(samples, baseline, params):
    sign = 1 if params["impact"] > 0 else -1
    cap = params["strength"]
    assert samples[74] == baseline[74]
    # The impulse instantly changes effort. Arm angles move only after contact.
    assert samples[75]["bones"][14:17] == baseline[75]["bones"][14:17]
    assert math.dist(samples[75]["effort"], [sign * 3.2 * cap, sign * 1.25 * cap, 1, 0]) < 1e-5
    assert samples[75]["sleeve"] == 1
    assert abs(samples[75]["bones"][24][0] - 0.012) < 1e-6
    assert sign * (baseline[77]["bones"][15][5] - samples[77]["bones"][15][5]) > 0.1
    if sign < 0:
        assert samples[77]["effort"][3] > 0.35  # face guard
    for joint in (1, 14, 15, 24):
        assert math.dist(samples[121]["bones"][joint], baseline[121]["bones"][joint]) < 1e-4
    for frame in HIT[1:-1]:
        shoulder, elbow, activation, guard = samples[frame]["effort"]
        assert abs(activation - max(abs(shoulder) / 3.2, abs(elbow) / 1.25) / cap) < 1e-5
        assert abs(samples[frame]["sleeve"] - min(1, activation + 0.35 * params["brace"])) < 1e-5
        assert 0 <= activation <= 1 and 0 <= guard <= 0.85


def native(model, params, frames=None):
    flags = [opt for key, value in params.items() for opt in ("--set", f"{key}={value}")]
    if frames is not None:
        flags.extend(["--at", ",".join(f"f{f}" for f in frames)])
    subprocess.run(["./goose-shot", "rig/postmark", "--set", "stage=0", *flags,
                    "--export-animation", model], check=True,
                   stdout=subprocess.DEVNULL if frames is None else None)


def check_bake(tmp, name, params):
    source = tmp / ("tall.glb" if params["tall"] else "compact.glb")
    baked, fresh = tmp / f"{name}.glb", tmp / f"{name}-native.glb"
    native(fresh, params)
    base, binary = unpack(source)
    doc, data = unpack(baked)
    reference, original = unpack(fresh)
    clip, = doc["animations"]
    base["animations"][0].update(name="Postmark", extras={"gooseShot": {"film": "rig/postmark", **params}})
    assert doc == base, (name, "download changed model metadata or static transforms")

    # Only the solver's output accessors may change. The mirrors share those
    # accessors. Every other byte, including the jaw and face tracks, is copied.
    restored = bytearray(data)
    joints = doc["skins"][0]["joints"]
    outputs = {(c["target"]["node"], c["target"]["path"]): clip["samplers"][c["sampler"]]["output"]
               for c in clip["channels"]}
    for (node, field), index in outputs.items():
        if node >= len(joints) or node == 3:
            continue
        assert outputs[joints[node], field] == index
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        end = start + len(FULL) * (16 if field == "rotation" else 12)
        restored[start:end] = binary[start:end]
    assert restored == binary, (name, "unrelated buffer bytes changed")

    keys = tracks(baked, doc, data, FULL)
    expected = tracks(fresh, reference, original, FULL)
    assert keys.keys() == expected.keys(), name
    for target, values in keys.items():
        node, field = target
        assert doc["nodes"][node]["name"] == reference["nodes"][node]["name"]
        for frame, value in enumerate(values):
            distance = error(field, value, expected[target][frame])
            assert distance < 1e-5, (name, frame, target, distance)
            if field == "rotation":
                assert abs(math.hypot(*value) - 1) < 1e-5, (name, frame, node)
                if frame:
                    assert sum(a * b for a, b in zip(value, values[frame - 1])) >= 0, (name, frame, node)


def main(tmp):
    rebuild(tmp)
    takes = [
        ("compact", FULL, DEFAULT),
        ("tall", FULL, dict(DEFAULT, tall=1)),
        ("down", HIT, DOWN),
        ("up", HIT, UP),
        ("unhit", HIT, dict(UP, impact=0)),
    ]
    requests = [[f / 60, *params.values()] for _, frames, params in takes for f in frames]
    with zipfile.ZipFile("docs/gallery/postmark-godot.zip") as archive:
        for name in ("compact", "tall"):
            model = tmp / (name + ".glb")
            model.write_bytes(archive.read(model.name))
    raw = subprocess.check_output(["node", "tests/postmark_web.cjs", tmp],
                                  input=json.dumps({"requests": requests, "bakes": BAKES}).encode())
    rows = iter(json.loads(raw))
    samples = {name: {f: next(rows) for f in frames} for name, frames, _ in takes}
    for name in ("compact", "tall"):
        compare(tmp / (name + ".glb"), FULL, samples[name])
    for name, baseline, params in (("down", "compact", DOWN), ("up", "unhit", UP)):
        model = tmp / (name + ".glb")
        native(model, params, HIT)
        compare(model, HIT, samples[name])
        check_hit(samples[name], samples[baseline], params)
    for name, params in BAKES.items():
        check_bake(tmp, name, params)
    print("Postmark WebAssembly parity, effort, rejected controls and 8 MiB limit passed")


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        main(Path(directory))
