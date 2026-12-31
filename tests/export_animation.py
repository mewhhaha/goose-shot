"""Check authored Orbit keys independently of Goose Shot's glTF reader."""

import base64
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from cli import run


def unpack(path):
    raw = path.read_bytes()
    if path.suffix == ".glb":
        magic, version, size, n, tag = struct.unpack_from("<4sIII4s", raw)
        assert (magic, version, size, tag) == (b"glTF", 2, len(raw), b"JSON")
        doc = json.loads(raw[20:20+n])
        length, tag = struct.unpack_from("<I4s", raw, 20+n)
        data = raw[28+n:]
        assert n % 4 == length % 4 == 0 and length == len(data) and tag == b"BIN\0"
    else:
        doc = json.loads(raw)
        header, payload = doc["buffers"][0]["uri"].split(",", 1)
        assert header.startswith("data:") and header.endswith(";base64")
        data = base64.b64decode(payload, validate=True)
    assert doc["asset"]["version"] == "2.0"
    assert 0 <= len(data) - doc["buffers"][0]["byteLength"] <= 3
    return doc, data


def check_keys(path, frames):
    doc, data = unpack(path)
    assert doc["scenes"][doc["scene"]]["nodes"] == [0, 1, 2]
    assert len(doc["meshes"]) == len(doc["materials"]) == 3
    clip, = doc["animations"]
    channel, = clip["channels"]
    sampler, = clip["samplers"]
    assert channel["sampler"] == 0 and channel["target"] == {"node": 0, "path": "rotation"}
    assert sampler.get("interpolation", "LINEAR") == "LINEAR"

    def values(field, kind, fmt):
        acc = doc["accessors"][sampler[field]]
        assert (acc["type"], acc["componentType"], acc["count"]) == (kind, 5126, len(frames))
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        end = start + len(frames) * struct.calcsize(fmt)
        assert view["buffer"] == 0 and start % 4 == 0 and "byteStride" not in view
        assert end <= view.get("byteOffset", 0) + view["byteLength"] <= len(data)
        return list(struct.iter_unpack(fmt, data[start:end]))

    times = [t for t, in values("input", "SCALAR", "<f")]
    assert math.dist(times, [(f - frames[0]) / 24 for f in frames]) < 1e-6
    clock = doc["accessors"][sampler["input"]]
    assert clock["min"] == [0] and math.isclose(clock["max"][0], times[-1], abs_tol=1e-6)

    # Orbit spins 1.21 radians around a moving unit axis. q and -q
    # represent the same pose, but consecutive keys must share a hemisphere.
    keys = values("output", "VEC4", "<4f")
    scale = math.sin(1.21 / 2) / math.hypot(1, 0.45)
    for frame, q in zip(frames, keys):
        angle = math.pi * frame / 24
        expected = (scale * math.cos(angle), scale * 0.45, scale * math.sin(angle), math.cos(1.21 / 2))
        assert abs(math.hypot(*q) - 1) < 1e-6
        assert min(math.dist(q, expected), math.dist(q, [-v for v in expected])) < 2e-6
    assert all(sum(x*y for x, y in zip(a, b)) >= 0 for a, b in zip(keys, keys[1:]))


def hoop(frames, *args):
    # Orbit keeps its camera fixed. Check projected geometry at the keys.
    at = ",".join(f"f{f}" for f in frames)
    log = run(*args, "--at", at, "--size", "97x65", "--scout", "--json")
    rows = [r for r in map(json.loads, log.splitlines()) if r["object"] == 0]
    assert [r["frame"] for r in rows] == frames
    return [r["bounds"][0] + r["bounds"][1] + r["depth_range"] for r in rows]


def check_substeps(tmp):
    subprocess.run(["scripts/build", "tests/fixtures/animation_motion.goose",
                    "build/tests/animation-motion"], check=True)
    path, report = tmp / "clock.glb", tmp / "clock.json"
    save = ["--export-animation", path, "--asset-report", report]
    run(*save, "--at", "f2,f7", "--animation-substeps", "4", film="animation-motion")
    doc, data = unpack(path)
    sampler, = doc["animations"][0]["samplers"]
    acc = doc["accessors"][sampler["output"]]
    start = doc["bufferViews"][acc["bufferView"]].get("byteOffset", 0) + acc.get("byteOffset", 0)
    # Frame.time advances continuously and Frame.number rounds down.
    assert acc["count"] == 5
    for i, frame in enumerate([2, 3.25, 4.5, 5.75, 7]):
        assert struct.unpack_from("<3f", data, start + 12*i) == (frame/2, int(frame), 0)

    previous = path.read_bytes(), report.read_bytes()
    for selection, error in [
        ([], "512 MiB"),  # count would overflow before the size check
        (["--range", "0:200000"], "512 MiB"),  # only dense keys exceed the limit
        (["--range", "8388608:8388609"], "float precision"),
        (["--range", "0:1"], "sample 32 - animation changed mesh"),  # only the midpoint changes
    ]:
        result = subprocess.run(["build/tests/animation-motion", "--allow-files", ".", "--",
                                 *save, *selection, "--animation-substeps", "64"],
                                capture_output=True, text=True, timeout=15)
        assert result.returncode == 2 and error in result.stderr, result
        assert previous == (path.read_bytes(), report.read_bytes())


def check(tmp):
    for suffix, selection, frames in [
        ("glb", ("--range", "6:10"), [6, 7, 8, 9, 10]),
        ("gltf", ("--at", "f10,f15,f21"), [10, 15, 21]),
    ]:
        path = tmp / f"orbit clip.{suffix}"
        run(*selection, "--export-animation", path)
        digest = hashlib.sha256(path.read_bytes()).digest()
        check_keys(path, frames)
        relative = [f - frames[0] for f in frames]
        imported = hoop(relative, "--clip", "0", "--input", path)
        assert all(math.dist(a, b) < 1e-4 for a, b in zip(hoop(frames), imported))
        path.unlink()
        run("--export-animation", path, *selection)
        assert hashlib.sha256(path.read_bytes()).digest() == digest
        dense = tmp / f"sampled.{suffix}"
        run(*selection, "--animation-substeps", "1", "--export-animation", dense)
        assert path.read_bytes() == dense.read_bytes()
        # The intermediate rotations must follow the film's curved path.
        n = 3
        samples = [a + (b-a)*j/n for a, b in zip(frames, frames[1:]) for j in range(n)] + frames[-1:]
        log = run(*selection, "--animation-substeps", str(n), "--export-animation", dense)
        assert f"{len(samples)} keys" in log
        check_keys(dense, samples)

        # Rewriting the source under an alias would erase the animation.
        alias = tmp / ("alias." + suffix)
        os.link(path, alias)
        run("--input", path, "--clip", "0", "--export-animation", alias, ok=False)
        assert hashlib.sha256(path.read_bytes()).digest() == digest

    # Give the first animated root a parent, a mesh child and a socket.
    # A sampled re-export must keep the rotation on the empty hinge.
    source, _ = unpack(path)
    hinge = source["nodes"][0]
    door = {"mesh": hinge.pop("mesh"), "name": "Door", "translation": [0.5, 0, 0]}
    hinge.update(name="Hinge", children=[3])
    spawn = {"name": "PlayerSpawn", "extras": {"team": 2, "text": "Space & ☃"}}
    room = {"name": "Room", "children": [0, 4], "translation": [1, 0, 2]}
    source["nodes"].extend([door, spawn, room])
    source["scenes"][0]["nodes"][0] = 5
    level = tmp / "room.gltf"
    level.write_text(json.dumps(source))
    recut = tmp / "recut.glb"
    run("--input", level, "--clip", "0", "--at", "f0,f1,f2", "--export-animation", recut)
    result, _ = unpack(recut)
    tree = result["nodes"]
    named = {v["name"]: i for i, v in enumerate(tree) if "name" in v}
    assert tree[named["PlayerSpawn"]]["extras"] == spawn["extras"]
    assert tree[named["Room"]]["children"] == [named["Hinge"], named["PlayerSpawn"]]
    assert tree[named["Hinge"]]["children"] == [named["Door"]]
    channel, = result["animations"][0]["channels"]
    assert channel["target"] == {"node": named["Hinge"], "path": "rotation"}
    assert tree[named["Door"]]["translation"] == door["translation"]
    source["nodes"].append({"children": [6]})
    level.write_text(json.dumps(source))
    run("--input", level, "--at", "f0", "--lint", ok=False)

    # Select real action names, including numeric names, or indices. A
    # diagnostic for an ambiguous choice must give usable numeric options.
    actions = tmp / "named.gltf"
    doc = json.loads(Path("build/actions.gltf").read_text())
    doc["animations"][2]["name"] = "1"
    actions.write_text(json.dumps(doc))
    named = tmp / "named-output.gltf"
    for flag, value, x in [("--clip", "Walk", 0.4), ("--clip", "1", 0.4), ("--clip-name", "1", 0)]:
        run("--input", actions, flag, value, "--at", "f12", "--export", named)
        assert unpack(named)[0]["nodes"][0]["translation"] == [x, 0, 0]
    doc["animations"][2]["name"] = "Walk"
    actions.write_text(json.dumps(doc))
    for value, error in [("Walk", "ambiguous"), ("Missing", "missing")]:
        result = subprocess.run(["build/tests/orbit", "--allow-files", ".", "--", "--input", actions,
                                 "--clip", value, "--lint"], capture_output=True, text=True)
        assert result.returncode == 2 and error in result.stderr, result.stderr
        assert '0 "Idle", 1 "Walk", 2 "Walk"' in result.stderr

    # An embedded image follows the tangent and motion accessors. Recut
    # an animated input to exercise the shared image path on a later pass.
    normal = tmp / "normal.ppm"
    normal.write_bytes(b"P6\n2 1\n255\n" + bytes([128, 128, 255, 116, 128, 254]))
    source, recut = tmp / "normal.glb", tmp / "recut.glb"
    run("--map", f"0.normal={normal}", "--export-animation", source)
    check_keys(source, list(range(48)))
    doc, _ = unpack(source)
    assert "TANGENT" in doc["meshes"][0]["primitives"][0]["attributes"]
    assert doc["images"][0]["mimeType"] == "image/png"
    run("--input", source, "--clip", "0", "--range", "6:10", "--export-animation", recut)
    check_keys(recut, list(range(6, 11)))
    dense = tmp / "sampled.glb"
    run("--input", source, "--clip", "0", "--at", "f6,f8,f10", "--animation-substeps", "2",
        "--export-animation", dense)
    assert recut.read_bytes() == dense.read_bytes()
    run("--input", recut, "--clip", "0", "--range", "0:4", "--lint")

    run("--range", "0:1", "--animation-substeps", "64", "--export-animation", recut)
    check_keys(recut, [i/64 for i in range(65)])
    run("--animation-substeps", "1", "--lint", ok=False)
    run("--animation-substeps", "2", "--export-vat", tmp / "bad.gsvat", ok=False)
    path = tmp / "keep.glb"
    path.write_bytes(b"existing")
    for value in ("0", "-1", "2.5", "65"):
        run("--export-animation", path, "--animation-substeps", value, ok=False)
    for args in [("--at", "f6"), ("--at", "f7,f6"), ("--at", "f6,f6"),
                 ("--at", "f6,f7", "--pipe"), ("--at", "f6,f7", "--still", tmp / "bad.png"),
                 ("--at", "f6,f7", "--export", tmp / "bad.glb")]:
        run("--export-animation", path, *args, ok=False)
    for other in [("--shutter", "180"), ("--crop", "1,1,7,9"), ("--scout",),
                  ("--export-animation", tmp / "bad.glb"), ("--stills", tmp / "bad.frames")]:
        run("--export-animation", path, *other, ok=False)
    for name in ("celadon", "silk"):
        run("--range", "6:10", "--export-animation", path, film=name, ok=False)
    run("--range", "6:10", "--export-animation", tmp / "bad.obj", ok=False)
    assert path.read_bytes() == b"existing" and not list(tmp.glob("bad.*"))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as directory:
        tmp = Path(directory).resolve().relative_to(Path.cwd())
        check(tmp)
        check_substeps(tmp)
    print("animation export CLI tests passed")
