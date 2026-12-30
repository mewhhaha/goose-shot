"""Recompute the cost of the published files without calling the Goose cost code."""
import json
from pathlib import Path
import struct
import subprocess
import tempfile


def glb(path):
    raw = path.read_bytes()
    size, = struct.unpack_from("<I", raw, 12)
    return json.loads(raw[20:20+size])


for name, image_count in (("shared", 1), ("mixed", 2)):
    path = Path("build", name+".glb")
    doc = glb(path)
    report = json.loads(path.with_suffix(".json").read_bytes())
    totals = report["totals"]
    assert totals["encoded_bytes"] == path.stat().st_size
    assert totals["images"] == len(doc["images"]) == image_count
    assert totals["unique_triangles"] == 12 and totals["instance_triangles"] == 36
    assert totals["materials"] == totals["primitives"] == 2 and totals["instances"] == 3
    assert totals["geometry_bytes"] == sum(v["byteLength"] for v in doc["bufferViews"] if "target" in v)
    encoded = 0
    for i, image in enumerate(report["images"]):
        view = doc["images"][i]["bufferView"]
        assert image["encoded_bytes"] == doc["bufferViews"][view]["byteLength"]
        assert image["width"] == 2 and image["height"] == 1 and image["decoded_bytes"] == 8
        assert image["texture"] == 0 and image["srgb"] == (i == 0)
        encoded += image["encoded_bytes"]
    assert totals["encoded_texture_bytes"] == encoded
    assert totals["decoded_texture_bytes"] == 8*image_count
assert Path("build/shared.glb").read_bytes() == Path("build/shared-plain.glb").read_bytes()
assert json.loads(Path("build/mixed-text.json").read_bytes())["totals"]["encoded_bytes"] == Path("build/mixed.gltf").stat().st_size

doc = glb(Path("build/index-width.glb"))
edges = json.loads(Path("build/index-width.json").read_bytes())
for i, (vertices, stride, kind) in enumerate(((65535, 2, 5123), (65536, 4, 5125))):
    triangle = doc["meshes"][i]["primitives"][0]
    acc = doc["accessors"][triangle["indices"]]
    assert acc["componentType"] == kind
    assert edges["meshes"][i]["geometry_bytes"] == 32*vertices + stride*acc["count"]
assert edges["totals"]["geometry_bytes"] == sum(v["byteLength"] for v in doc["bufferViews"])


with tempfile.TemporaryDirectory(dir="build") as directory:
    tmp = Path(directory)
    source = tmp / "profiles.json"
    dest = tmp / "cascade.glb"
    report = tmp / "costs.json"
    profiles = {"desktop": {"instance_triangles": 12464}, "mobile": {"instance_triangles": 12463},
                "extras": {"instances": 23}}
    source.write_text(json.dumps({"version": 1, "profiles": profiles}))

    def export(*options, ok=True, animation=False):
        action = ["--export-animation", dest] if animation else ["--at", "f0", "--export", dest]
        cmd = ["build/tests/cascade", "--allow-files", ".", "--", *action, "--asset-report", report, *options]
        result = subprocess.run(cmd, capture_output=True, text=True)
        assert result.returncode == (0 if ok else 2), (cmd, result.stderr)
        return result.stderr

    profile = ["--budgets", source, "--profile"]
    export(*profile, "extras", "--budget-strict")
    assert json.loads(report.read_bytes())["limits"] == profiles["extras"]
    export(*profile, "desktop", "--budget-strict")
    data = json.loads(report.read_bytes())
    assert data["within_budget"] and not data["violations"]
    assert data["limits"] == profiles["desktop"]
    doc = glb(dest)
    indices = [p["indices"] for m in doc["meshes"] for p in m["primitives"]]
    t = data["totals"]
    assert len(indices) == t["primitives"] == t["materials"] == 23
    assert sum(doc["accessors"][i]["count"]//3 for i in set(indices)) == t["unique_triangles"] == 1224
    assert t["instance_triangles"] == 12464 and t["unique_vertices"] < t["instance_vertices"]
    # Every level has an independent report and uses the same profile.
    for level in ("LOD0", "LOD1", "LOD2"):
        dest.write_bytes(b"last good asset")
        stderr = export(*profile, "mobile", "--budget-strict", "--lod", level, ok=False)
        assert f"mobile {level} instance_triangles 12464 > 12463" in stderr
        assert dest.read_bytes() == b"last good asset"
        data = json.loads(report.read_bytes())
        assert data["level"] == level and data["strict"] and not data["within_budget"]
        violation, = data["violations"]
        assert violation["largest"] == {"kind": "mesh", "index": 0, "value": 6468}
    assert "12464 > 12463" in export(*profile, "mobile")
    assert glb(dest)["meshes"] and not json.loads(report.read_bytes())["strict"]
    export(*profile, "desktop", "--budget-strict", animation=True)
    assert glb(dest)["animations"]
    assert json.loads(report.read_bytes())["totals"]["encoded_bytes"] == dest.stat().st_size
    original = dest.read_bytes()
    export(*profile, "mobile", "--budget-strict", ok=False, animation=True)
    assert dest.read_bytes() == original
    export("--budget-strict", ok=False)
    export(*profile, "no-such-profile", ok=False)
    export("--budgets", source, "--profile", "mobile", "--asset-report", source, ok=False)
    assert json.loads(source.read_text())["profiles"] == profiles
    for fields in ('"unknown":1', '"materials":-1', '"instances":1.1', '"instances":true',
                   '"images":100,"images":0', ''):
        source.write_text('{"version":1,"profiles":{"mobile":{'+fields+'}}}')
        export(*profile, "mobile", ok=False)
    assert original == dest.read_bytes()
print("costs match GLB payloads, strict/advisory limits, LODs and animated exports passed")
