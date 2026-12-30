"""Check the model and projector file independently, including PNG transfer functions."""
import base64
import json
from pathlib import Path
import subprocess
import tempfile

from export_animation import unpack
from png_reader import decode_png


def export(*args, expected=""):
    result = subprocess.run(["build/tests/examples/game/crest", "--allow-files", ".", "--allow-fork", "--",
                             "--at", "f0", *args], capture_output=True, text=True)
    if expected:
        assert result.returncode == 2 and expected in result.stderr, result
    else:
        assert result.returncode == 0, result
    return result.stdout


folder = Path("build/crest-check")
folder.mkdir(exist_ok=True)
model = folder / "shield.glb"
sidecar = model.with_suffix(".decals.json")
export("--export-decals", model)
data = json.loads(sidecar.read_text())
doc, binary = unpack(model)
assert (data["format"], data["version"], data["space"], data["transfer"]) == (
    "goose-shot.decals", 1, "instance-local", "linear")
receiver, = data["receivers"]
mesh = doc["nodes"][receiver["node"]]["mesh"]
assert receiver["instance"] == 0 and receiver["mesh"] == mesh
assert doc["meshes"][mesh]["primitives"][0]["material"] == receiver["material"]
assert not receiver["unsupported_godot"]
logo, finger = receiver["stack"]
assert (logo["order"], logo["id"], finger["order"], finger["id"]) == (0,11,1,23)
assert finger["paint"]["color_mix"] == 0 and finger["paint"]["roughness_mix"] == 1
assert {logo["paint"]["color_map"], logo["mask"], finger["mask"]} == {i["id"] for i in data["images"]}
for item in data["images"]:
    payload = base64.b64decode(item["png"], validate=True)
    assert b"sRGB" not in payload[:50]
    rows = decode_png(payload, 3)
    assert (len(rows[0]), len(rows)) == (3*item["width"], item["height"])
hit = json.loads(export("--pick", "400,352", "--lights", "--json"))
p, = hit["decals"]
assert p["id"] == finger["id"] and 0 < p["weight"] < 1
assert abs(hit["roughness"]-(0.54+(0.075-0.54)*p["weight"])) < 1e-6
assert hit["lights"]
original = (model.read_bytes(), sidecar.read_bytes())
export("--export", model, expected="decal::bake")
export("--export-decals", folder/"invalid.obj", expected="requires FILE.glb")
export("--export-decals", model, "--set", "print=0", "--set", "paint=0", expected="no live decals")
assert (model.read_bytes(), sidecar.read_bytes()) == original
with tempfile.TemporaryDirectory(dir=folder) as temp:
    blocked = Path(temp) / "guard.glb"
    blocked.write_bytes(b"previous model")
    blocked.with_suffix(".decals.json").mkdir()
    export("--export-decals", blocked, expected="regular files")
    assert blocked.read_bytes() == b"previous model"

# The small mirrored chart in decal_bake.goose carries nonwhite vertex
# tint, HDR emission, alpha, an independently packed ORM map and a bump.
doc, binary = unpack(Path("build/decal-charts.glb"))
surface = doc["meshes"][0]["primitives"][0]
assert {"TANGENT", "TEXCOORD_1", "COLOR_0"} <= surface["attributes"].keys()
mat = doc["materials"][surface["material"]]
pbr = mat["pbrMetallicRoughness"]
assert mat["extensions"]["KHR_materials_emissive_strength"]["emissiveStrength"] == 2.4
assert pbr["baseColorFactor"] == [1,1,1,0.8]


def center(slot, srgb):
    assert slot["texCoord"] == 1
    image = doc["textures"][slot["index"]]["source"]
    view = doc["bufferViews"][doc["images"][image]["bufferView"]]
    i = view["byteOffset"]
    png = binary[i:i+view["byteLength"]]
    assert (b"sRGB" in png[:50]) == srgb
    return decode_png(png, 3)[16][48:51]


def encode(c):
    return round(255*(1.055*c**(1/2.4)-0.055 if c > .0031308 else c*12.92))


color = center(pbr["baseColorTexture"], True)
expected = [encode(.48*a*b+.52*c) for a,b,c in zip([.5,.6,.7], [.65,.18,.6], [.94,.1,.2])]
assert list(color) == expected
assert center(mat["emissiveTexture"], True)[0] == encode((.4*.3+.6*2.4)/2.4)
assert center(mat["normalTexture"], False) != bytes([128,128,255])
red, green, blue = center(pbr["metallicRoughnessTexture"], False)
assert red == 255 and green == round(255*(.26*.65*.6+.74*.08)) and blue == round(255*.21)
print("validated editable shield, picks, tangent transfer, alpha, emission strength and PNG encodings")
