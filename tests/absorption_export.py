"""Use the public CLI with a required volume, UV1, a mapped thickness and a sampler."""
from copy import deepcopy
import json
import math
from pathlib import Path
import struct

from cli import run
from export_animation import unpack

extension = "KHR_materials_volume"
original = json.loads(Path("build/volume.gltf").read_bytes())
original["extensionsRequired"] = [extension]
params = original["materials"][0]["extensions"][extension]
info = params["thicknessTexture"]
assert info["texCoord"] == 1 and params["thicknessFactor"] == 2
assert params["attenuationDistance"] == 1 and params["attenuationColor"] == [1, .25, .0625]
# Move constant UV1 to the second texel. Its green byte is 96.
info["extensions"]["KHR_texture_transform"]["offset"] = [.75, 0]
original["samplers"] = [dict(magFilter=9728, minFilter=9728, wrapS=33071, wrapT=33071)]
source = Path("build/required-volume.gltf")
target = Path("build/required-volume.glb")


def pick(path):
    p = json.loads(run("--input", path, "--at", "f0", "--fit", "--size", "103x103",
                       "--pick", "51,51", "--json"))
    assert p["hit"] and p["thickness_factor"] == 2
    assert abs(p["thickness"] - 192/255) < 1e-6
    assert p["attenuation_color"] == [1, .25, .0625] and p["attenuation_distance"] == 1


def export(document, ok=True):
    source.write_text(json.dumps(document))
    run("--input", source, "--at", "f0", "--export", target, ok=ok)
    if ok:
        doc, _ = unpack(target)
        assert extension in doc["extensionsUsed"]
        return doc, doc["materials"][0]["extensions"][extension]


for settings in [{}, {"thicknessFactor": 2}]:
    default = deepcopy(original)
    default["materials"][0]["extensions"][extension] = settings
    _, saved = export(default)
    assert saved.get("thicknessFactor", 0) == settings.get("thicknessFactor", 0)
    assert saved.get("attenuationColor", [1, 1, 1]) == [1, 1, 1]
    assert "attenuationDistance" not in saved
doc, saved = export(original)
pick(source)
pick(target)
assert saved == params
texture = doc["textures"][saved["thicknessTexture"]["index"]]
assert doc["samplers"][texture["sampler"]] == original["samplers"][0]

# Failure must leave a previously saved pose intact.
good = target.read_bytes()
for bad in [
    1, [], {"thicknessFactor": -1}, {"thicknessFactor": "1"}, {"attenuationDistance": 0},
    {"attenuationDistance": -5}, {"attenuationDistance": "1"}, {"attenuationColor": [1, 0]},
    {"attenuationColor": [-.01, 1, 1]}, {"attenuationColor": [1, 1, 1.01]},
    {"thicknessTexture": {"index": 20}}, {"thicknessTexture": {"index": 0, "texCoord": 2}},
]:
    invalid = deepcopy(original)
    invalid["materials"][0]["extensions"][extension] = bad
    export(invalid, ok=False)
    assert target.read_bytes() == good
for excluded in ["KHR_materials_unlit", "KHR_materials_pbrSpecularGlossiness"]:
    invalid = deepcopy(original)
    invalid["extensionsUsed"].append(excluded)
    invalid["materials"][0]["extensions"][excluded] = {}
    export(invalid, ok=False)
    assert target.read_bytes() == good
source.write_text(json.dumps(original))
# A point source at the camera travels half an interval to the interior
# wall. The reflected light travels another half on the way back.
flags = ("--at", "f0", "--size", "33x33")
probe = json.loads(run(*flags, "--pick", "16,16", "--lights", "--json", film="absorption"))
lamp, = probe["lights"]
assert not probe["front"] and lamp["visible"] == 1
plate = Path("build/inside.pfm")
run(*flags, "--bounces", "1", "--spp", "1", "--exact", "--still", plate, film="absorption")
data = plate.read_bytes().split(b"\n", 3)[-1]
pixel = struct.unpack_from("<3f", data, 12 * (16 * 33 + 16))
for value in [pixel, lamp["rgb"], lamp["unoccluded_rgb"]]:
    assert math.dist(value, [1, .25, .0625]) < 1e-5
print("required material volume, green channel, omitted distance and invalid input rollback passed")
