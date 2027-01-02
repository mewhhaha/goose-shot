"""Use the public CLI and one RGBA image for both specular texture roles."""
from copy import deepcopy
import json
import math
from pathlib import Path

from cli import run
from export_animation import unpack

extension = "KHR_materials_specular"
original = json.loads(Path("build/specular.gltf").read_bytes())
original["extensionsRequired"] = [extension]
material = original["materials"][0]
params = material["extensions"][extension]
assert params["specularTexture"]["texCoord"] == 1
assert params["specularColorFactor"] == [2, .5, 1]
# Set both slots to the sRGB image and use nearest sampling. A color
# decoder must convert RGB and leave the separate alpha byte untouched.
params["specularTexture"]["index"] = params["specularColorTexture"]["index"]
original["samplers"] = [dict(magFilter=9728, minFilter=9728, wrapS=33071, wrapT=33071)]
source = Path("build/required-reflection.gltf")
target = Path("build/required-reflection.glb")
source.write_text(json.dumps(original))


def pick(path):
    p = json.loads(run("--input", path, "--at", "f0", "--fit", "--size", "103x103",
                       "--pick", "51,51", "--json"))
    assert p["hit"] and p["alpha"] == 1 and p["texture_uv"][0] > .5
    assert abs(p["specular"] - .75 * 192/255) < 1e-6
    linear = ((128/255 + .055)/1.055)**2.4
    assert math.dist(p["specular_color"], (2 * linear, .5, 0)) < 1e-6


pick(source)
run("--input", source, "--at", "f0", "--export", target)
pick(target)
doc, _ = unpack(target)
assert extension in doc["extensionsUsed"]
saved = doc["materials"][0]["extensions"][extension]
assert saved["specularColorFactor"] == [2, .5, 1] and saved["specularFactor"] == .75
for slot in ["specularTexture", "specularColorTexture"]:
    assert saved[slot].get("texCoord", 0) == params[slot].get("texCoord", 0)
    assert saved[slot]["extensions"] == params[slot]["extensions"]
    texture = doc["textures"][saved[slot]["index"]]
    assert doc["samplers"][texture["sampler"]] == original["samplers"][0]

# Malformed required inputs must leave a previously saved pose intact.
good = target.read_bytes()
for bad in [
    1, [], {"specularFactor": -0.01}, {"specularFactor": 1.01},
    {"specularColorFactor": [1, 0]}, {"specularColorFactor": [-1, 1, 1]},
    {"specularTexture": {"index": 20}}, {"specularColorTexture": {"index": 0, "texCoord": 2}},
]:
    invalid = deepcopy(original)
    invalid["materials"][0]["extensions"][extension] = bad
    source.write_text(json.dumps(invalid))
    run("--input", source, "--at", "f0", "--export", target, ok=False)
    assert target.read_bytes() == good
for excluded in ["KHR_materials_unlit", "KHR_materials_pbrSpecularGlossiness"]:
    invalid = deepcopy(original)
    invalid["extensionsUsed"].append(excluded)
    invalid["materials"][0]["extensions"][excluded] = {}
    source.write_text(json.dumps(invalid))
    run("--input", source, "--at", "f0", "--export", target, ok=False)
    assert target.read_bytes() == good
source.write_text(json.dumps(original))
print("required dielectric specular maps, pick, export and rollback passed")
