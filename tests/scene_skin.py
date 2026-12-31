"""Decode the mixed animation independently and compare posed previews."""

import json
import math
from pathlib import Path
import struct
import subprocess
import tempfile

from export_animation import unpack


def run(*args, error=None):
    cmd = ["build/tests/scene_skin", "--allow-files", ".", "--allow-fork", "--", *args]
    p = subprocess.run(cmd, capture_output=True, text=True)
    if error is not None:
        assert p.returncode == 2 and error in p.stderr, p
    else:
        assert p.returncode == 0, p
    return p.stdout


def verify(tmp, suffix):
    path = tmp / f"outfit.{suffix}"
    report = tmp / "cost.json"
    run("--export-animation", path, "--asset-report", report)
    sampled = tmp / f"sampled.{suffix}"
    run("--at", "f0,f2", "--animation-substeps", "2", "--export-animation", sampled)
    assert sampled.read_bytes() == path.read_bytes()
    doc, data = unpack(path)
    totals = json.loads(report.read_bytes())["totals"]
    assert totals["encoded_bytes"] == path.stat().st_size
    assert totals["geometry_bytes"] == sum(v["byteLength"] for v in doc["bufferViews"] if "target" in v)

    def values(index, fmt, kind):
        a = doc["accessors"][index]
        assert a["type"] == kind and a["componentType"] == (5123 if fmt.endswith("H") else 5126)
        view = doc["bufferViews"][a["bufferView"]]
        start = view["byteOffset"] + a.get("byteOffset", 0)
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, data, start + i * stride) for i in range(a["count"])]

    nodes = doc["nodes"]
    named = {v["name"]: i for i, v in enumerate(nodes) if "name" in v}
    assert [named[k] for k in ("Shoulder", "Elbow", "Sleeve", "Watch", "Trim")] == list(range(5))
    assert nodes[0]["children"] == [1] and nodes[1]["children"] == [3]
    assert len(doc["meshes"]) == 4 and len(nodes) == 9
    skin, = doc["skins"]
    assert skin["skeleton"] == named["Armature_0"] == 6
    assert skin["joints"] == [named["Skin_0_Shoulder"], named["Skin_0_Elbow"]] == [7, 8]
    binds = values(skin["inverseBindMatrices"], "<16f", "MAT4")
    assert len(binds) == 2
    for i, bind in enumerate(binds):
        assert math.dist(bind[12:], [-i, -1, 0.81, 1]) < 1e-6
    for i in (2, 3, 4, 5):
        node = nodes[i]
        primitive, = doc["meshes"][node["mesh"]]["primitives"]
        attrs = primitive["attributes"]
        assert "targets" not in primitive
        if i in (3, 5):
            assert "skin" not in node and "JOINTS_0" not in attrs and "WEIGHTS_0" not in attrs
            continue
        assert node["skin"] == 0 and "COLOR_0" in attrs
        positions = values(attrs["POSITION"], "<3f", "VEC3")
        joints = values(attrs["JOINTS_0"], "<4H", "VEC4")
        weights = values(attrs["WEIGHTS_0"], "<4f", "VEC4")
        assert len(positions) == len(joints) == len(weights)
        assert any(0 < w[0] < 1 for w in weights)
        for (x, _, _), ids, amounts in zip(positions, joints, weights):
            assert math.isclose(sum(amounts), 1, abs_tol=1e-6)
            assert all(j in (0, 1) for j in ids)
            t = sum(j * w for j, w in zip(ids, amounts))
            assert math.isclose(t, min(1, max(0, x - 0.5)), abs_tol=1e-6)

    clip, = doc["animations"]
    assert len(clip["samplers"]) == 2 and len(clip["channels"]) == 4
    channels = {c["target"]["node"]: c["sampler"] for c in clip["channels"]}
    assert channels[0] == channels[7] != channels[1] == channels[8]
    for s in clip["samplers"]:
        assert values(s["input"], "<f", "SCALAR") == [(0,), (0.5,), (1,)]
    for frame in ("f0", "f2"):
        live = tmp / f"live-{frame}.png"
        reload = tmp / "import.png"
        run("--at", frame, "--still", live)
        run("--input", path, "--clip", "0", "--at", frame, "--still", reload)
        assert live.read_bytes() == reload.read_bytes()
    assert (tmp / "live-f0.png").read_bytes() != (tmp / "live-f2.png").read_bytes()

    static = tmp / f"pose.{suffix}"
    run("--at", "f2", "--export", static)
    pose, _ = unpack(static)
    assert "animations" not in pose and "skins" not in pose
    run("--at", "f2", "--input", static, "--still", tmp / "pose.png")
    assert (tmp / "live-f2.png").read_bytes() == (tmp / "pose.png").read_bytes()


def check(tmp):
    for suffix in ("glb", "gltf"):
        verify(tmp, suffix)
    rows = [json.loads(line) for line in run("--at", "f0,f2", "--scout", "--json").splitlines()]
    first, last = (row for row in rows if row["object_name"] == "Sleeve")
    assert first["bounds"][0][1] > last["bounds"][0][1] + 30
    assert any(row["object_path"] == "/Shoulder/Elbow/Watch" for row in rows)
    keep = tmp / "keep.glb"
    keep.write_bytes(b"existing")
    for mode, error in enumerate(["skin binding", "skin binding", "mesh data", "after rig::attach",
                                  "after rig::attach", "scene hierarchy", "mesh data", "skin binding"], 1):
        run("--set", f"change={mode}", "--export-animation", keep, error=error)
        assert keep.read_bytes() == b"existing"


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory).resolve().relative_to(Path.cwd()))
    print("mixed scene skin CLI tests passed")
