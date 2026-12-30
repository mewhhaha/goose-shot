"""Check packed colors independently of the Goose reader and exporter."""
import base64
import copy
import json
from pathlib import Path
import struct
import subprocess

out = Path("build/painted")
out.mkdir(parents=True, exist_ok=True)
kite = ["build/tests/examples/game/kite", "--allow-files", ".", "--allow-fork", "--",
        "--at", "f0", "--size", "65x65", "--input"]
probe = ["--pick", "32,32", "--json"]


def read(path):
    if path.suffix == ".gltf":
        doc = json.loads(path.read_bytes())
        return doc, base64.b64decode(doc["buffers"][0]["uri"].split(",")[1])
    raw = path.read_bytes()
    size, = struct.unpack_from("<I", raw, 12)
    return json.loads(raw[20:20+size]), raw[28+size:]


def close(a, b):
    assert len(a) == len(b) and all(abs(x-y) < 2e-6 for x, y in zip(a, b)), (a, b)


def color_stream(doc, data, index=0):
    attrs = doc["meshes"][index]["primitives"][0]["attributes"]
    if "COLOR_0" not in attrs:
        return [(1, 1, 1, 1)] * 3
    a = doc["accessors"][attrs["COLOR_0"]]
    assert (a["type"], a["componentType"], a["count"]) == ("VEC4", 5126, 3)
    v = doc["bufferViews"][a["bufferView"]]
    start = v["byteOffset"] + a.get("byteOffset", 0)
    return [struct.unpack_from("<4f", data, start + n*v.get("byteStride", 16)) for n in range(3)]


def write(doc, data):
    src = out / "input.gltf"
    doc["buffers"][0].update(byteLength=len(data), uri="data:application/octet-stream;base64," +
                             base64.b64encode(data).decode())
    src.write_text(json.dumps(doc))
    return src


def rejected(doc, data):
    p = subprocess.run(kite + [write(doc, data)] + probe, capture_output=True, text=True)
    assert p.returncode and "COLOR_0" in p.stderr + p.stdout, p


def pick(path):
    return json.loads(subprocess.check_output(kite + [path] + probe))


def export(doc, data, name):
    path = out / name
    subprocess.run(kite + [write(doc, data), "--export", path], stdout=subprocess.PIPE, check=True)
    return read(path)


path = Path("build/paint-alone.glb")
hit = pick(path)
close(hit["vertex_rgba"], [1/3, 1/3, 1/3, 0.5])
close(hit["albedo"], [0.2] * 3)
assert hit["alpha"] == 0.5
for limit, fmt, component, count in [(1, "f", 5126, 3), (1, "f", 5126, 4),
                                      (255, "B", 5121, 3), (255, "B", 5121, 4),
                                      (65535, "H", 5123, 3), (65535, "H", 5123, 4)]:
    doc, data = read(path)
    a = doc["accessors"][-1]
    a.update(componentType=component, type=f"VEC{count}", normalized=limit != 1)
    view = doc["bufferViews"][a["bufferView"]]
    view.update(byteStride=16)
    data = bytearray(data)
    expected = []
    for i, rgba in enumerate([(1, 0, 0.012, 0), (0.25, 1, 0, 0.41), (0, 0.039, 1, 1)]):
        packed = list(rgba[:count]) if limit == 1 else [round(x*limit) for x in rgba[:count]]
        expected.append([x/limit for x in packed] + [1]*(4-count))
        struct.pack_into("<" + fmt*count, data, view["byteOffset"] + 16*i, *packed)
    average = [sum(col)/3 for col in zip(*expected)]
    for ext in ["glb", "gltf"]:
        name = f"colors-{component}-{count}.{ext}"
        for original, stored in zip(expected, color_stream(*export(doc, data, name))):
            close(original, stored)
        close(pick(out / name)["vertex_rgba"], average)
    a["normalized"] = not a["normalized"]
    rejected(doc, data)
    a["normalized"] = not a["normalized"]
    if component == 5126:
        struct.pack_into("<f", data, view["byteOffset"], -0.5)
        rejected(doc, data)

doc, data = read(path)
del doc["meshes"][0]["primitives"][0]["attributes"]["COLOR_0"]
close(pick(write(doc, data))["vertex_rgba"], [1, 1, 1, 1])

# True emission stays independent of vertex RGB. For an imported unlit
# surface the renderer uses the emission pass to display its base color.
doc, data = read(path)
doc["materials"][0]["emissiveFactor"] = [0.75, 0.6, 0.3]
close(pick(write(doc, data))["emission"], [0.75, 0.6, 0.3])
doc["extensionsUsed"] = ["KHR_materials_unlit"]
doc["materials"][0]["extensions"] = {"KHR_materials_unlit": {}}
doc["materials"][0]["pbrMetallicRoughness"]["baseColorFactor"] = [0.75, 0.6, 0.3, 0.8]
doc["materials"][0].update(alphaMode="MASK", alphaCutoff=0.39)
for ext in ("glb", "gltf"):
    name = f"unlit.{ext}"
    stored, _ = export(doc, data, name)
    assert "KHR_materials_unlit" in stored["extensionsUsed"]
    assert stored["materials"][0]["extensions"] == {"KHR_materials_unlit": {}}
    for model in (out / "input.gltf", out / name):
        hit = pick(model)
        close(hit["emission"] + [hit["alpha"]], [0.25, 0.2, 0.1, 0.4])
        for channel in ("emission", "beauty"):
            target = out / "unlit.pfm"
            subprocess.run(kite + [model, "--pass", channel, "--spp", "1", "--still", target],
                           stdout=subprocess.PIPE, check=True)
            samples = target.read_bytes().split(b"\n", 3)[-1]
            close(struct.unpack_from("<fff", samples, 12 * (65 * 32 + 32)), [0.25, 0.2, 0.1])

doc, data = read(path)
doc["materials"][0].update(alphaMode="MASK", alphaCutoff=0.51)
assert not pick(write(doc, data))["hit"]
doc["materials"][0].update(alphaCutoff=0.49)
assert pick(write(doc, data))["hit"]
# Two draws share every index and attribute except COLOR_0.
doc["meshes"].append(copy.deepcopy(doc["meshes"][0]))
del doc["meshes"][1]["primitives"][0]["attributes"]["COLOR_0"]
doc["nodes"].append({"mesh": 1, "translation": [3, 0, 0]})
doc["scenes"][0]["nodes"].append(1)
mixed, raw = export(doc, data, "pair.glb")
assert len(mixed["meshes"]) == 2
assert color_stream(mixed, raw)[1] == (0, 1, 0, 0.5)
assert "COLOR_0" not in mixed["meshes"][1]["primitives"][0]["attributes"]
doc["accessors"][-1]["count"] = 2
rejected(doc, data)
cost = json.loads(Path("build/paint-cost.json").read_text())
views = read(Path("build/paint-cost.glb"))[0]["bufferViews"]
assert cost["totals"]["geometry_bytes"] == sum(v["byteLength"] for v in views if "target" in v)
print("packed and float color interchange, geometry budgets and mask picks passed")
