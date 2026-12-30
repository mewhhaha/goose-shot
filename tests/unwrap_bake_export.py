"""Check packed UVs and PNG bytes without using the Goose reader or sampler."""
from pathlib import Path
import struct

from export_animation import unpack
from png_reader import decode_png


def srgb(c):
    return round(255 * (12.92*c if c <= .0031308 else 1.055*c**(1/2.4)-.055))


def expected(x, y, side, i, j):
    # i,j are pixel offsets within a unit quad. UV0 folds at the seam.
    u, v = (i+.5)/16, (j+.5)/16
    world_x = 1 - 2*(side-1+u)
    if side:
        u = 1-u
    # Repeating bilinear 2x1 RGBA source, centered at u=.25 and .75.
    t = abs((2*u+.5) % 2 - 1)
    green = .2 + .6*t
    color = (srgb(.375+.125*world_x), srgb(green), srgb(1-green), round(51+102*t))
    # Emission samples UV1 at scale (4,2), while ORM samples UV0.
    glow = (.002, .25, .7) if (x % 16 < 8) == (y % 16 < 8) else (.6, .08, .03)
    orm = (.2, .375, .875) if (u < .5) == (v < .5) else (.9, .625, .125)
    return color + tuple(map(srgb, glow)) + tuple(round(255*c) for c in orm)


def check():
    doc, data = unpack(Path("build/unwrap-bake.glb"))
    mirror, sibling = doc["nodes"]
    assert mirror["scale"] == [-2, 3, 1] and mirror["translation"] == [1, 0, 0]
    assert sibling["scale"] == [1, 1, 1] and sibling["translation"] == [5, 0, 0]
    target, = doc["meshes"][mirror["mesh"]]["primitives"]
    other, = doc["meshes"][sibling["mesh"]]["primitives"]
    assert target["attributes"] == other["attributes"] and target["indices"] == other["indices"]
    assert target["material"] != other["material"]
    baked = doc["materials"][target["material"]]
    pbr = baked["pbrMetallicRoughness"]
    source = doc["materials"][other["material"]]["pbrMetallicRoughness"]
    assert source["baseColorTexture"].get("texCoord", 0) == 0
    assert "metallicRoughnessTexture" not in source
    assert pbr["baseColorFactor"] == source["baseColorFactor"] == [.4, .6, .8, 1]
    assert (pbr["roughnessFactor"], pbr["metallicFactor"]) == (.75, .8)
    assert baked["alphaMode"] == "MASK" and baked["emissiveFactor"] == [1, .5, .25]
    assert baked["extensions"]["KHR_materials_emissive_strength"]["emissiveStrength"] == 2
    assert baked["occlusionTexture"] == dict(pbr["metallicRoughnessTexture"], strength=.6)

    def pixels(slot, channels, color):
        assert slot["texCoord"] == 1
        image = doc["images"][doc["textures"][slot["index"]]["source"]]
        view = doc["bufferViews"][image["bufferView"]]
        start = view.get("byteOffset", 0)
        png = data[start:start+view["byteLength"]]
        assert image["mimeType"] == "image/png"
        chunks = []
        pos = 8
        while pos < len(png):
            length, kind = struct.unpack_from(">I4s", png, pos)
            chunks.append(kind)
            pos += 12+length
        assert chunks.count(b"sRGB") == int(color)
        rows = decode_png(png, channels)
        assert len(rows) == 32 and len(rows[0]) == 64*channels
        return rows

    rgba = pixels(pbr["baseColorTexture"], 4, True)
    glow = pixels(baked["emissiveTexture"], 3, True)
    orm = pixels(pbr["metallicRoughnessTexture"], 3, False)
    atlas = {(x, y): tuple(rgba[y][4*x:4*x+4] + glow[y][3*x:3*x+3] + orm[y][3*x:3*x+3])
             for y in range(32) for x in range(64)}

    def stream(index, fmt):
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        offset = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, data, offset+k*stride) for k in range(acc["count"])]

    # Follow the exported triangles, allowing either chart to turn in the atlas.
    uv_id = target["attributes"]["TEXCOORD_1"]
    assert doc["accessors"][uv_id]["componentType"] == 5126
    uv = stream(uv_id, "<ff")
    indices = target["indices"]
    code = {5123: "<H", 5125: "<I"}[doc["accessors"][indices]["componentType"]]
    corners = [(64*uv[k][0], 32*uv[k][1]) for k, in stream(indices, code)]
    assert len(uv) == 8 and len(corners) == 12
    covered = set()
    error = 0
    for side in range(2):
        quad = corners[6*side:6*side+6]
        a, b, c, d, e, f = quad
        assert b == e and c == d and f == (b[0]+c[0]-a[0], b[1]+c[1]-a[1])
        assert all(x.is_integer() and y.is_integer() and 2 <= x <= 62 and 2 <= y <= 30
                   for x, y in quad)
        # AB points along local X, AC along local Y, with image V pointing down.
        dx, dy = (b[0]-a[0])/16, (b[1]-a[1])/16
        assert abs(dx)+abs(dy) == 1 and dx*dy == 0
        assert c == (a[0]+16*dy, a[1]-16*dx)
        for j in range(16):
            for i in range(16):
                x = int(a[0]+(i+.5)*dx+(j+.5)*dy)
                y = int(a[1]+(i+.5)*dy-(j+.5)*dx)
                want = expected(x, y, side, i, 15-j)
                delta = max(abs(a-b) for a, b in zip(atlas[x, y], want))
                assert delta <= 1, (x, y, atlas[x, y], want)
                error = max(error, delta)
                covered.add((x, y))
    assert len(covered) == 512

    # A complete 10-byte pixel must come from one nearest donor. Allow ties
    # without duplicating the baker's queue order. The two padded regions must be disjoint.
    rings = set()
    for x, y in atlas.keys() - covered:
        for r in (1, 2):
            donors = {(x+i, y+j) for i in range(-r, r+1) for j in range(-r, r+1)} & covered
            if donors:
                assert any(atlas[x, y] == atlas[p] for p in donors), (x, y, r)
                rings.add((x, y))
                break
        else:
            assert atlas[x, y] == (0, 0, 0, 255, 0, 0, 0, 255, 255, 255), (x, y)
    assert len(rings) == 2*(20**2-16**2)
    print(f"{len(covered)} covered, {len(rings)} padded, {len(atlas)-len(covered)-len(rings)} clear,"
          f" maximum channel error {error} byte(s)")


if __name__ == "__main__":
    check()
