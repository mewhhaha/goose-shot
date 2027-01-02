"""One image, three samplers. Check both the rendered pixels and exported state."""
from copy import deepcopy
import json
from pathlib import Path
import struct
import subprocess
import sys
import zlib

from export_animation import unpack
from png_reader import read_png

root = Path("build/samplers")
root.mkdir(parents=True, exist_ok=True)
source = root / "panels.gltf"
export = root / "panels.glb"
samplers = [
    dict(magFilter=9729, minFilter=9729, wrapS=10497, wrapT=10497),
    dict(magFilter=9729, minFilter=9987, wrapS=33071, wrapT=33071),
    dict(magFilter=9728, minFilter=9984, wrapS=33648, wrapT=33071),
]


def fixture():
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    pixels = bytes([0, 248, 86, 56, 22, 107, 160, 0, 255, 201, 49, 16, 158, 118])
    (root / "corners.png").write_bytes(
        b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 2, 2, 8, 2, 0, 0, 0)) +
        chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))
    corners = [(0, 0), (1, 0), (1, 1), (0, 0), (1, 1), (0, 1)]
    data = b"".join(struct.pack("<5f", 1.94*x - .97, 1.94*y - .97, 0, 3*x - 1, 2 - 3*y)
                    for x, y in corners)
    (root / "vertices.bin").write_bytes(data)
    return {
        "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0, 1, 2, 3]}],
        "nodes": [{"mesh": i, "translation": [2*i - 2, 0, 0]} for i in range(3)] +
                 [{"camera": 0, "translation": [0, 0, 2]}],
        "cameras": [{"type": "orthographic", "orthographic": dict(xmag=3, ymag=1, znear=.1, zfar=5)}],
        "buffers": [{"uri": "vertices.bin", "byteLength": len(data)}],
        "bufferViews": [{"buffer": 0, "byteLength": len(data), "byteStride": 20, "target": 34962}],
        "accessors": [{"bufferView": 0, "count": 6, "componentType": 5126, "type": "VEC3",
                       "min": [-.97, -.97, 0], "max": [.97, .97, 0]},
                      {"bufferView": 0, "byteOffset": 12, "count": 6, "componentType": 5126, "type": "VEC2"}],
        "images": [{"uri": "corners.png"}], "samplers": deepcopy(samplers),
        "textures": [{"source": 0, "sampler": i} for i in range(3)],
        "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": i}}} for i in range(3)],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "TEXCOORD_0": 1}, "material": i}]}
                   for i in range(3)],
    }


def run(*options, model=source, exe="build/tests/orbit", invalid=False):
    task = subprocess.run([exe, "--allow-files", ".", "--allow-fork", "--", "--input", model,
                           "--at", "f0", *options], text=True, capture_output=True)
    if invalid:
        assert task.returncode == 2 and "sampler" in task.stderr + task.stdout, task
    else:
        assert task.returncode == 0, task.stderr + task.stdout
        return task.stdout


def render(name, **kwargs):
    path = root / (name + ".png")
    run("--input-camera", "0", "--pass", "albedo", "--size", "600x200", "--spp", "4",
        "--still", path, "--jobs", "2", **kwargs)
    return path


def optional_filters(doc):
    # Omitted fields leave the filtering decision to the consumer. Keep
    # the explicit choices separate even if CPU magnification looks alike.
    cases = [
        [None, None, None],
        [None, {}, dict(magFilter=9729, minFilter=9729)],
        [dict(magFilter=9729), dict(minFilter=9729), dict(minFilter=9987)],
        [dict(name="fabric", extras={"weave": 2}), dict(wrapT=33648), dict(wrapS=33071, magFilter=9728)],
        [dict(extras=False), dict(name=""), dict(minFilter=9984, wrapS=33648, wrapT=33071)],
    ]
    for i, modes in enumerate(cases):
        model = deepcopy(doc)
        del model["samplers"]
        for texture, mode in zip(model["textures"], modes):
            del texture["sampler"]
            if mode is not None:
                options = model.setdefault("samplers", [])
                texture["sampler"] = len(options)
                options.append(mode)
        source.write_text(json.dumps(model))
        run("--lint")
        previous = source
        for ext in ("glb", "gltf"):
            output = root / f"optional-{i}.{ext}"
            run("--export", output, model=previous)
            saved, _ = unpack(output)
            assert len(saved["images"]) == 1
            assert len(saved["materials"]) == len(modes)
            if i == 0:
                assert "samplers" not in saved
            for material, expected in zip(saved["materials"], modes):
                slot = material["pbrMetallicRoughness"]["baseColorTexture"]
                tex = saved["textures"][slot["index"]]
                if expected is None:
                    assert "sampler" not in tex, tex
                got = saved["samplers"][tex["sampler"]] if "sampler" in tex else {}
                wrap = dict(wrapS=10497, wrapT=10497)
                assert {**wrap, **got} == {**wrap, **(expected or {})}, got
            previous = output


def verify():
    doc = fixture()
    source.write_text(json.dumps(doc))
    if "--before" in sys.argv:
        render("before", exe=sys.argv[sys.argv.index("--before") + 1])
    after = render("after")
    run("--export", export)
    saved, _ = unpack(export)
    assert len(saved["images"]) == 1
    assert len(saved["textures"]) == len(saved["samplers"]) == 3
    for i, material in enumerate(saved["materials"]):
        tex = saved["textures"][material["pbrMetallicRoughness"]["baseColorTexture"]["index"]]
        sampler = saved["samplers"][tex["sampler"]]
        assert tex["source"] == 0 and {**samplers[0], **sampler} == samplers[i], sampler

    # Compare an off-image sample in each panel. Repeating, clamping,
    # and mirroring U should all differ for this point.
    rows = read_png(after, 3)
    assert len(rows) == 200 and len(rows[0]) == 1800
    assert len({tuple(rows[36][3*x:3*x+3]) for x in [22, 222, 422]}) == 3
    for model in (source, export):
        run("--fit", "--pass", "albedo", "--size", "480x240", "--spp", "4", "--still",
            root / ("fit-" + model.suffix[1:] + ".png"), model=model)
    assert (root / "fit-gltf.png").read_bytes() == (root / "fit-glb.png").read_bytes()

    # Sampling the image as linear data needs a second decode because a
    # transfer curve is independent of the sampler. The three samplers
    # can still be shared across the two roles.
    roles = deepcopy(doc)
    for i, material in enumerate(roles["materials"]):
        material["occlusionTexture"] = {"index": i}
    source.write_text(json.dumps(roles))
    run("--export", root / "roles.glb")
    result, _ = unpack(root / "roles.glb")
    assert len(result["textures"]) == 6 and len(result["samplers"]) == 3 and len(result["images"]) == 2
    for m in result["materials"]:
        color = result["textures"][m["pbrMetallicRoughness"]["baseColorTexture"]["index"]]
        data = result["textures"][m["occlusionTexture"]["index"]]
        assert color["sampler"] == data["sampler"] and color["source"] != data["source"]
    # Replacing just green must preserve metallic even outside [0,1].
    packed = deepcopy(doc)
    for m in packed["materials"]:
        pbr = m["pbrMetallicRoughness"]
        pbr["metallicRoughnessTexture"] = pbr.pop("baseColorTexture")
    source.write_text(json.dumps(packed))
    (root / "half.ppm").write_bytes(b"P6\n1 1\n255\n" + bytes([127] * 3))
    override = ["--map", "1.roughness=build/samplers/half.ppm"]
    select = ["--size", "600x200", "--input-camera", "0", "--pick", "222,36", "--json"]
    old = json.loads(run(*select))
    new = json.loads(run(*select, *override))
    assert old["metallic"] == new["metallic"] and old["roughness"] != new["roughness"]
    run("--export", root / "repacked.glb", *override)
    repacked, _ = unpack(root / "repacked.glb")
    index = repacked["materials"][1]["pbrMetallicRoughness"]["metallicRoughnessTexture"]["index"]
    assert repacked["samplers"][repacked["textures"][index]["sampler"]] == samplers[1]

    for field, value in [("wrapS", -1), ("wrapT", 10496), ("magFilter", 9984),
                         ("magFilter", 4294967295), ("minFilter", -1), ("minFilter", 4294967295),
                         ("minFilter", 9988), ("magFilter", 9728.25), ("wrapS", "33071")]:
        bad = deepcopy(doc)
        bad["samplers"][1][field] = value
        source.write_text(json.dumps(bad))
        run("--lint", invalid=True)
    for value in [-1, 3, 0.1, "1"]:
        bad = deepcopy(doc)
        bad["textures"][1]["sampler"] = value
        source.write_text(json.dumps(bad))
        run("--lint", invalid=True)
    for value in [{}, [False]]:
        bad = deepcopy(doc)
        bad["samplers"] = value
        source.write_text(json.dumps(bad))
        run("--lint", invalid=True)
    optional_filters(doc)
    source.write_text(json.dumps(doc))
    print("Three texture samplers, one image, edge rendering, GLB state and invalid inputs passed")


if __name__ == "__main__":
    verify()
