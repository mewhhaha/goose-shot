"""CLI previews, metadata round trips and malformed KHR_materials_variants examples."""
import copy
import json
from pathlib import Path
import struct
import subprocess

from png_reader import decode_png

out = Path("build/variants")
out.mkdir(parents=True, exist_ok=True)
glb = out / "shield.glb"
gltf = out / "shield.gltf"
ext = "KHR_materials_variants"


def run(*args, error=""):
    p = subprocess.run(["build/tests/examples/game/shield", "--allow-files", ".", "--allow-fork", "--",
                        "--at", "f0", *args], capture_output=True, text=True)
    if error:
        assert p.returncode and error in p.stdout+p.stderr, p
    else:
        assert p.returncode == 0, p
    return p.stdout


def check(doc):
    assert ext in doc["extensionsUsed"] and ext not in doc.get("extensionsRequired", [])
    assert [v["name"] for v in doc["extensions"][ext]["variants"]] == ["Ember", "Tide"]
    assert [m["name"] for m in doc["materials"]] == ["Jade", "Vermilion", "Ultramarine", "Brass"]
    assert len(doc["textures"]) == len(doc["images"]) == 1
    assert {m["pbrMetallicRoughness"]["baseColorTexture"]["index"] for m in doc["materials"][:3]} == {0}
    face, rim = (mesh["primitives"][0] for mesh in doc["meshes"])
    assert face["material"] == 0 and rim["material"] == 3
    assert ext not in rim.get("extensions", {})
    assert face["extensions"][ext]["mappings"] == [
        {"material": 1, "variants": [0]}, {"material": 2, "variants": [1]}]


run("--export", glb)
raw = glb.read_bytes()
size = struct.unpack_from("<I", raw, 12)[0]
model = json.loads(raw[20:20+size])
check(model)
# The sunburst's first two texels are about 238.63 and 249.65 before
# conversion. Preserve the same whole bytes in release and checked builds.
view = model["bufferViews"][model["images"][0]["bufferView"]]
start = 28 + size + view.get("byteOffset", 0)
grain = decode_png(raw[start:start+view["byteLength"]], channels=3)
assert grain[0][:6] == bytes([238]*3 + [249]*3)
run("--input", glb, "--variant", "Tide", "--export", gltf)
doc = json.loads(gltf.read_text())
check(doc)
for path in [glb, gltf]:
    for team, expected in [("", 0), ("Ember", 1), ("Tide", 2)]:
        options = ["--input", path] + (["--variant", team] if team else [])
        enamel = json.loads(run(*options, "--pick", "217,205", "--json"))
        assert enamel["material"] == expected, enamel
        rim = json.loads(run(*options, "--pick", "160,160", "--json"))
        assert rim["material"] == 3, rim
    run("--input", path, "--variant", "Missing", "--lint", error="unknown variant name Missing")

# A single chart can generate a tangent for the brushed default. A
# different chart on Ember needs an explicit common frame.
brush = copy.deepcopy(doc)
brush["extensionsUsed"].append("KHR_materials_anisotropy")
brush["materials"][0]["extensions"]["KHR_materials_anisotropy"] = {
    "anisotropyStrength": 0.8, "anisotropyTexture": {"index": 0}}
brush["materials"][1]["normalTexture"] = {"index": 0}
attrs = brush["meshes"][0]["primitives"][0]["attributes"]
attrs["TEXCOORD_1"] = attrs["TEXCOORD_0"]
source = out / "brush.gltf"
target = out / "shared-chart.gltf"
source.write_text(json.dumps(brush))
run("--input", source, "--export", target)
shared = json.loads(target.read_text())
assert "TANGENT" in shared["meshes"][0]["primitives"][0]["attributes"]
brush["materials"][1]["normalTexture"]["texCoord"] = 1
source.write_text(json.dumps(brush))
run("--input", source, "--variant", "Ember", "--export", target,
    error="anisotropy texture requires authored tangents")
assert json.loads(target.read_text()) == shared
shared["materials"][1]["normalTexture"]["texCoord"] = 1
source.write_text(json.dumps(shared))
run("--input", source, "--variant", "Ember", "--export", out / "authored.glb")

# A required extension should also load. Test mappings on a single mesh with
# two primitives and two placements, each overriding the first primitive only.
src = out / "group.gltf"
doc["extensionsRequired"] = [ext]
doc["meshes"][0]["primitives"].extend(doc["meshes"].pop()["primitives"])
doc["nodes"][1]["mesh"] = 0
doc["nodes"][1]["translation"] = [3, 0, 0]
src.write_text(json.dumps(doc))
pair = out / "pair.gltf"
run("--input", src, "--variant", "Ember", "--export", pair)
twice = json.loads(pair.read_text())
check(twice)
assert [n["mesh"] for n in twice["nodes"]] == [0, 1, 0, 1]

for field, value, error in [
        ("index", 2, "invalid glTF variant index"), ("index", -1, "invalid glTF variant index"),
        ("name", "Tide", "duplicate variant name"), ("name", "", "invalid variant name"),
        ("material", 4, "invalid glTF variant material"), ("indices", [], "empty glTF variant mapping"),
        ("indices", [0, 1], "duplicate primitive variant"), ("missing", None, "missing glTF variant names")]:
    broken = copy.deepcopy(doc)
    mapping = broken["meshes"][0]["primitives"][0]["extensions"][ext]["mappings"][0]
    if field == "index":
        mapping["variants"][0] = value
    elif field == "indices":
        mapping["variants"] = value
    elif field == "name":
        broken["extensions"][ext]["variants"][0]["name"] = value
    elif field == "missing":
        del broken["extensions"][ext]
    else:
        mapping[field] = value
    src.write_text(json.dumps(broken))
    run("--input", src, "--lint", error=error)
print("shield looks, shared texture and primitive bindings, fallback and bad mappings passed")

# Distinct overrides on otherwise identical placements keep the same accessors.
shared = json.loads(Path("build/variants-shared.gltf").read_bytes())
parts = [mesh["primitives"][0] for mesh in shared["meshes"]]
assert len(parts) == 3 and len({p["attributes"]["POSITION"] for p in parts}) == 1
assert len({p["indices"] for p in parts}) == 1 and all(p["material"] == 0 for p in parts)
assert ["TANGENT" in p["attributes"] for p in parts] == [True, False, False]
