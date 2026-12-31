"""Decode the signal film without Goose and check both render and CLI behavior."""
import base64
import copy
import json
import math
from pathlib import Path
import struct
import subprocess

from export_animation import unpack

film = ["build/tests/examples/game/signal", "--allow-files", ".", "--allow-fork", "--"]
trim = ["--at", "f6,f12,f18"]
select = ["--animate-material", "0.emission", "--animate-material", "0.base-color"]
ext = "KHR_animation_pointer"


def run(*args, error=None):
    task = subprocess.run(film + list(args), capture_output=True, text=True)
    if error is not None:
        assert task.returncode == 2 and error in task.stdout + task.stderr, task
    else:
        task.check_returncode()
        return task.stdout


def verify(path):
    report = Path("build/signal-cost.json")
    run(*trim, *select, "--export-animation", path, "--asset-report", report)
    assert json.loads(report.read_bytes())["totals"]["encoded_bytes"] == path.stat().st_size
    sampled = path.with_stem("sampled-signal")
    run("--at", "f6,f18", "--animation-substeps", "2", *select, "--export-animation", sampled,
        "--asset-report", report)
    assert sampled.read_bytes() == path.read_bytes()
    assert json.loads(report.read_bytes())["totals"]["encoded_bytes"] == sampled.stat().st_size
    doc, data = unpack(path)
    assert ext in doc["extensionsUsed"] and ext not in doc.get("extensionsRequired", [])
    clip, = doc["animations"]
    assert len(clip["channels"]) == len(clip["samplers"]) == 3
    assert len({s["input"] for s in clip["samplers"]}) == 1

    def values(index, width):
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        assert acc["count"] == 3 and acc["componentType"] == 5126
        assert acc["type"] == ("SCALAR" if width == 1 else f"VEC{width}")
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        return [struct.unpack_from(f"<{width}f", data, start + row * 4 * width) for row in range(3)]

    expected = {
        "/materials/0/emissiveFactor": ((0.5, 0.105, 0.01), (1, 0.21, 0.02)),
        "/materials/0/pbrMetallicRoughness/baseColorFactor": ((0.47, 0.121, 0.0165, 1), (0.81, 0.216, 0.029, 1)),
        "Switch": ((0, -0.312, 0.261), (0.384, -0.312, 0.261)),
    }
    for ch in clip["channels"]:
        target = ch["target"]
        if target["path"] == "pointer":
            assert "node" not in target
            name = target["extensions"][ext]["pointer"]
        else:
            assert target["path"] == "translation"
            name = doc["nodes"][target["node"]]["name"]
        start, peak = expected.pop(name)
        sampler = clip["samplers"][ch["sampler"]]
        assert sampler.get("interpolation", "LINEAR") == "LINEAR"
        assert values(sampler["input"], 1) == [(0,), (0.25,), (0.5,)]
        for actual, ref in zip(values(sampler["output"], len(start)), [start, peak, start]):
            assert math.dist(actual, ref) < 1e-6
    assert not expected
    amber = doc["materials"][0]
    assert amber["extensions"]["KHR_materials_emissive_strength"]["emissiveStrength"] == 4
    for frame, level in [(None, 0.5), (0, 0.5), (3, 0.75), (6, 1), (9, 0.75), (12, 0.5)]:
        options = ["--input", path, "--at", "f" + str(frame or 0)]
        if frame is not None:
            options += ["--clip", "0"]
        for material, point in enumerate(["110,90", "230,90"]):
            result = json.loads(run(*options, "--pick", point, "--json"))
            assert result["material"] == material
            base = [0.01, 0.32, 0.21] if material else [0.13+0.68*level, 0.026+0.19*level, 0.004+0.025*level]
            glow = [0.016, 0.85, 0.55] if material else [4*level, 0.84*level, 0.08*level]
            assert math.dist(result["albedo"], base) < 1e-6 and math.dist(result["emission"], glow) < 1e-6
    return doc


def shared_samplers(doc):
    """Reuse a VEC3 across lamps and a VEC4 across color and rotation."""
    path = Path("build/signal-shared.gltf")
    clip = doc["animations"][0]
    channels = clip["channels"]
    switch, emission, color = channels
    ready = copy.deepcopy(emission)
    ready["target"]["extensions"][ext]["pointer"] = "/materials/1/emissiveFactor"
    channels.append(ready)
    doc["materials"][1]["extensions"]["KHR_materials_emissive_strength"]["emissiveStrength"] = 2
    # Unit quaternion endpoints yield blue 0.5 under linear color mixing,
    # while the midpoint quaternion's Z component is sqrt(0.5).
    acc = doc["accessors"][clip["samplers"][color["sampler"]]["output"]]
    view = doc["bufferViews"][acc["bufferView"]]
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    buf = doc["buffers"][0]
    prefix, data = buf["uri"].split(",", 1)
    payload = bytearray(base64.b64decode(data))
    struct.pack_into("<12f", payload, start, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 1)
    buf["uri"] = prefix + "," + base64.b64encode(payload).decode()
    channels.append({"sampler": color["sampler"], "target": {"node": switch["target"]["node"], "path": "rotation"}})
    args = ["--input", path, "--clip", "0", "--at", "f3", "--pick"]
    for _ in range(2):
        path.write_text(json.dumps(doc))
        alarm = json.loads(run(*args, "110,90", "--json"))
        other = json.loads(run(*args, "230,90", "--json"))
        assert math.dist(alarm["albedo"], (0, 0, .5)) < 1e-6
        assert math.dist(alarm["emission"], (3, .63, .06)) < 1e-6
        assert math.dist(other["emission"], (1.5, .315, .03)) < 1e-6
        channels.reverse()
    color["sampler"] = emission["sampler"]
    path.write_text(json.dumps(doc))
    run(*args, "110,90", "--json", error="incompatible material sampler width")


def invalid(doc):
    path = Path("build/signal-invalid.gltf")
    channels = doc["animations"][0]["channels"]
    special = [ch for ch in channels if ch["target"]["path"] == "pointer"]
    glow = next(ch for ch in special if ch["target"]["extensions"][ext]["pointer"].endswith("emissiveFactor"))

    def reject(message):
        path.write_text(json.dumps(doc))
        run("--input", path, "--clip", "0", "--at", "f6", "--pick", "110,90", "--json", error=message)

    channels.append(copy.deepcopy(glow))
    reject("duplicate animation target")
    channels.pop()
    pointer = glow["target"]["extensions"][ext]
    pointer["pointer"] = "/materials/0/roughnessFactor"
    reject("unsupported KHR_animation_pointer material property /materials/0/roughnessFactor")
    pointer["pointer"] = "/materials/39/emissiveFactor"
    reject("material 39/emissiveFactor index out of range")
    pointer["pointer"] = "/materials/0/emissiveFactor"
    del doc["materials"][0]["emissiveFactor"]
    reject("material 0/emissiveFactor missing target property")


if __name__ == "__main__":
    glb = Path("build/signal.glb")
    verify(glb)
    doc = verify(Path("build/signal.gltf"))
    shared_samplers(copy.deepcopy(doc))
    invalid(doc)
    dark = Path("build/signal-dark.glb")
    run("--at", "f0,f12,f24", *select, "--export-animation", dark)
    for frame, value in [(0, 0), (12, 4), (24, 0)]:
        pick = json.loads(run("--input", dark, "--clip", "0", "--at", f"f{frame}", "--pick", "110,90", "--json"))
        assert pick["emission"][0] == value
    original = glb.read_bytes()
    for options, message in [([], "animation changed material or texture data"),
                             (select[:2], "animation changed material or texture data"),
                             (["--animate-material", "0.roughness"], "unsupported material property 0.roughness"),
                             (select * 2, "material 0/emissiveFactor duplicate"),
                             (["--animate-material", "19.emission"], "material 19/emissiveFactor index")]:
        run(*trim, *options, "--export-animation", glb, error=message)
        assert glb.read_bytes() == original
    print("verified shared clock, both pointer channels, static fallback, invalid targets and rollback")
