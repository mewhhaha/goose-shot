"""Reassemble the terrain seams from the emitted GLB bytes."""
import json
from pathlib import Path
import struct

from export_animation import unpack
from png_reader import decode_png, read_png


def check():
    folder = Path("build/tests/chunks-data")
    manifest = json.loads((folder / "chunks.json").read_text())
    cells = manifest["cells"]
    width = cells + 1
    points = {}
    for tile in manifest["tiles"]:
        tx, tz = tile["coord"]
        for lod in tile["lod"]:
            doc, blob = unpack(folder / lod["file"])
            primitive, = doc["meshes"][0]["primitives"]
            material = doc["materials"][primitive["material"]]
            pbr = material["pbrMetallicRoughness"]

            def attribute(name, fmt):
                acc = doc["accessors"][primitive["attributes"][name]]
                view = doc["bufferViews"][acc["bufferView"]]
                start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
                step = view.get("byteStride", struct.calcsize(fmt))
                return [struct.unpack_from(fmt, blob, start + step*i) for i in range(acc["count"])]

            maps = []
            for slot in [pbr["baseColorTexture"], material["normalTexture"], pbr["metallicRoughnessTexture"]]:
                image = doc["images"][doc["textures"][slot["index"]]["source"]]
                view = doc["bufferViews"][image["bufferView"]]
                start = view.get("byteOffset", 0)
                rows = decode_png(blob[start:start+view["byteLength"]], 3)
                assert len(rows) == width and len(rows[0]) == 3*width
                maps.append(rows)
            samples = set()
            positions = attribute("POSITION", "<3f")
            normals = attribute("NORMAL", "<3f")
            uvs = attribute("TEXCOORD_0", "<2f")
            assert len(positions) == len(normals) == len(uvs)
            for pos, normal, uv in zip(positions, normals, uvs):
                x, z = (round(t*width - .5) for t in uv)
                assert abs(uv[0]*width - x - .5) < 1e-5 and abs(uv[1]*width - z - .5) < 1e-5
                assert pos[0] == x*.75 and pos[2] == z*.75
                samples.add((x, z))
                point = tx*cells + x, tz*cells + z
                world = tuple(a+b for a, b in zip(tile["origin"], pos))
                value = world, normal, [rows[z][3*x:3*x+3] for rows in maps]
                assert points.setdefault(point, value) == value, (tile["coord"], point, lod["step"])
            for i in range(width):
                assert {(0, i), (cells, i), (i, 0), (i, cells)} <= samples
    assert len(points) == 81*33
    card = read_png(folder / "asset-21.png")
    alpha = b"".join(row[3::4] for row in card)
    assert min(alpha) == 0 and max(alpha) == 255 and any(0 < a < 255 for a in alpha)
    print("Terrain GLB positions, normals, biome maps and card coverage passed")


if __name__ == "__main__":
    check()
