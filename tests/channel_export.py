"""Check actual encoded color, emission, ORM bytes and glTF factors."""
from pathlib import Path

from export_animation import unpack
from png_reader import decode_png


def srgb(value):
    x = 12.92*value if value <= .0031308 else 1.055*value**(1/2.4)-.055
    return round(x*255)


def compare(data, expected):
    assert len(data) == len(expected) and all(abs(a-b) <= 1 for a, b in zip(data, expected)), (data, expected)


def image(doc, blob, slot, color, channels=3, width=8, height=4):
    source = doc["textures"][slot["index"]]["source"]
    view = doc["bufferViews"][doc["images"][source]["bufferView"]]
    i = view["byteOffset"]
    png = blob[i:i+view["byteLength"]]
    assert (b"sRGB" in png) == color
    rows = decode_png(png, channels)
    assert len(rows) == height and len(rows[0]) == width*channels
    return rows


for ext in ["glb", "gltf"]:
    doc, blob = unpack(Path("build/chart." + ext))
    assert len(doc["images"]) == 3
    assert [m["primitives"][0]["material"] for m in doc["meshes"]] == [1, 0]
    source, baked = doc["materials"]
    assert source["name"] == baked["name"] == "Painted steel"
    assert "baseColorTexture" not in source["pbrMetallicRoughness"]
    pbr = baked["pbrMetallicRoughness"]
    assert pbr["baseColorFactor"] == [.4, .6, .94, 1]
    assert (pbr["roughnessFactor"], pbr["metallicFactor"]) == (.73, .81)
    assert baked["emissiveFactor"] == [1, .75, .45]
    assert baked["extensions"]["KHR_materials_emissive_strength"]["emissiveStrength"] == 2
    assert baked["occlusionTexture"] == dict(pbr["metallicRoughnessTexture"], strength=.82)
    colors = image(doc, blob, pbr["baseColorTexture"], True)
    emission = image(doc, blob, baked["emissiveTexture"], True)
    orm = image(doc, blob, pbr["metallicRoughnessTexture"], False)
    for y in range(4):
        for x in range(8):
            part = slice(3*x, 3*x+3)
            even = (x < 4) == (y < 2)
            rgb = [.01, .2, .75] if even else [.78, .5, .09]
            glow = [.25, .01, .7] if x < 4 else [0]*3
            packed = [.36, .125, .875] if even else [.9, .875, .125]
            compare(colors[y][part], list(map(srgb, rgb)))
            compare(emission[y][part], list(map(srgb, glow)))
            compare(orm[y][part], [round(c*255) for c in packed])
doc, blob = unpack(Path("build/chart-unlit.glb"))
primitive = doc["meshes"][0]["primitives"][0]
baked = doc["materials"][primitive["material"]]
assert baked["alphaMode"] == "MASK" and "KHR_materials_unlit" in baked["extensions"]
slot = baked["pbrMetallicRoughness"]["baseColorTexture"]
assert slot["texCoord"] == 1
rgba, = image(doc, blob, slot, True, 4, 2, 1)
compare(rgba, [128, 192, 64, 204, 64, 32, 255, 41])
print("decoded both glTF channel sets and unlit coverage with independent transfer curves and factors")
