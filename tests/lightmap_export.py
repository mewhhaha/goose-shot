"""Read the glTF attributes and embedded packed texture independently."""
import json
import math
from pathlib import Path
import struct
import subprocess
import zlib

from export_animation import unpack


def check(path):
    doc, blob = unpack(path)
    a, b = [m["primitives"][0]["attributes"] for m in doc["meshes"]]
    for name in ("POSITION", "NORMAL", "TEXCOORD_0", "TEXCOORD_1"):
        assert a[name] == b[name]
    assert a["TANGENT"] != b["TANGENT"]

    def stream(attributes, field, n):
        acc = doc["accessors"][attributes[field]]
        assert (acc["count"], acc["type"], acc["componentType"]) == (24, f"VEC{n}", 5126)
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        step = view.get("byteStride", 4*n)
        assert start + step*23 + 4*n <= view.get("byteOffset", 0) + view["byteLength"]
        return [struct.unpack_from(f"<{n}f", blob, start + step*i) for i in range(24)]

    positions = stream(a, "POSITION", 3)
    normals = stream(a, "NORMAL", 3)
    uv0 = stream(a, "TEXCOORD_0", 2)
    uv1 = stream(a, "TEXCOORD_1", 2)
    second = stream(a, "TANGENT", 4)
    first = stream(b, "TANGENT", 4)
    assert len(set(positions)) == 8 and len(set(normals)) == 6 and len(set(uv1)) == 24
    for i, p in enumerate(positions):
        face, corner = divmod(i, 4)
        x, y = corner % 2, 1 - corner // 2
        assert uv0[i] == (4*x, 4*y)
        expected = ((face%3 + .1 + .8*y)/3, (face//3 + .1 + .8*x)/2)
        assert math.dist(uv1[i], expected) < 1e-6
        assert sum(u*v for u, v in zip(p, normals[i])) == .5
        # The second set interchanges U and V. Check both bases against the
        # original face edges, including the handedness of each UV chart.
        base = 4*face
        u = [a-b for a, b in zip(positions[base+1], positions[base])]
        v = [a-b for a, b in zip(positions[base], positions[base+2])]
        assert math.dist(first[i], u + [-1]) < 1e-6
        assert math.dist(second[i], v + [1]) < 1e-6

    mat = doc["materials"][0]
    orm = mat["pbrMetallicRoughness"]["metallicRoughnessTexture"]
    assert orm.get("texCoord", 0) == 0
    assert mat["occlusionTexture"] == {"index": orm["index"], "texCoord": 1, "strength": .75}
    assert [m["normalTexture"].get("texCoord", 0) for m in doc["materials"]] == [1, 0]
    image = doc["images"][doc["textures"][orm["index"]]["source"]]
    view = doc["bufferViews"][image["bufferView"]]
    start = view.get("byteOffset", 0)
    png = blob[start:start+view["byteLength"]]
    assert png[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack_from(">IIBB", png, 16) == (2, 1, 8, 2)
    offset = 8
    compressed = bytearray()
    while offset < len(png):
        size, kind = struct.unpack_from(">I4s", png, offset)
        if kind == b"IDAT":
            compressed.extend(png[offset+8:offset+8+size])
        offset += 12 + size
    row = bytearray(zlib.decompress(compressed))
    assert row[0] in (0, 1, 2, 4)
    if row[0] in (1, 4):
        for i in range(4, 7):
            row[i] = (row[i] + row[i-3]) % 256
    assert row[1:] == bytes([51, 102, 153, 204, 153, 102])

    if path.suffix == ".gltf":
        invalid = path.with_name("missing-lightmap.gltf")
        for key in ("TEXCOORD_0", "TEXCOORD_1"):
            index = a.pop(key)
            invalid.write_text(json.dumps(doc))
            result = subprocess.run(["build/tests/orbit", "--allow-files", ".", "--", "--input", invalid,
                                     "--at", "f0", "--lint"], capture_output=True, text=True)
            assert result.returncode and f"material 0 primitive 0 missing {key}" in result.stdout + result.stderr, result
            a[key] = index


if __name__ == "__main__":
    for suffix in ("glb", "gltf"):
        check(Path("build/lightmap." + suffix))
    print("lightmap and packed occlusion export tests passed")
