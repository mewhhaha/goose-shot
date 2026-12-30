"""Reconstruct the exported world normal at every projected bevel texel."""
from math import dist, hypot, prod
from pathlib import Path
import struct

from export_animation import unpack
from png_reader import decode_png


def add(a, b):
    return tuple(x+y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def scale(a, k):
    return tuple(x*k for x in a)


def unit(a):
    return scale(a, 1/hypot(*a))


def cross(a, b):
    x, y, z = a
    u, v, w = b
    return y*w-z*v, z*u-x*w, x*v-y*u


def rotate(q, v):
    x, y, z, w = unit(q)
    a = (x, y, z)
    b = scale(cross(a, v), 2)
    return add(v, add(scale(b, w), cross(a, b)))


def bary(p, a, b, c):
    """The test target and source share a frame. Rays follow local Z."""
    x, y = p[0]-a[0], p[1]-a[1]
    u, v = b[0]-a[0], b[1]-a[1]
    r, s = c[0]-a[0], c[1]-a[1]
    k = u*s-r*v
    b1 = (x*s-y*r)/k
    b2 = (u*y-v*x)/k
    return 1-b1-b2, b1, b2


def check():
    doc, data = unpack(Path("build/tests/normal-bake.glb"))
    source, target = doc["nodes"]
    assert all(source[k] == target[k] for k in ("scale", "rotation", "translation"))
    factors = target["scale"]
    assert prod(factors) < 0

    def attribute(primitive, key):
        index = primitive["indices"] if key == "indices" else primitive["attributes"][key]
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        code = {5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
        size = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
        fmt = "<" + code*size
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, data, start + stride*i) for i in range(acc["count"])]

    def faces(primitive):
        ids = [i for i, in attribute(primitive, "indices")]
        return list(zip(ids[::3], ids[1::3], ids[2::3]))

    def direction(v, normal=False):
        local = tuple((x/k if normal else x*k) for x, k in zip(v, factors))
        return unit(rotate(target["rotation"], local))

    hi, = doc["meshes"][source["mesh"]]["primitives"]
    lo, = doc["meshes"][target["mesh"]]["primitives"]
    high = attribute(hi, "POSITION")
    low = attribute(lo, "POSITION")
    uv = attribute(lo, "TEXCOORD_1")
    normals = attribute(lo, "NORMAL")
    tangents = attribute(lo, "TANGENT")
    slot = doc["materials"][lo["material"]]["normalTexture"]
    assert slot["texCoord"] == 1 and slot["scale"] == 1
    image = doc["images"][doc["textures"][slot["index"]]["source"]]
    view = doc["bufferViews"][image["bufferView"]]
    start = view.get("byteOffset", 0)
    rows = decode_png(data[start:start+view["byteLength"]], 3)
    assert len(rows) == 128 and all(len(row) == 384 for row in rows)
    # Derive source normals from positions alone, even at hard creases.
    planes = []
    for i, j, k in faces(hi):
        a, b, c = high[i], high[j], high[k]
        planes.append((a, b, c, direction(cross(sub(b, a), sub(c, a)), True)))

    signs = set()
    seen = set()
    bevel = 0
    worst = 0
    for face in faces(lo):
        i, j, k = face
        assert normals[i] == normals[j] == normals[k] == (0, 0, 1)
        assert tangents[i] == tangents[j] == tangents[k]
        n = direction(normals[i], True)
        t = direction(tangents[i][:3])
        sign = tangents[i][3]
        signs.add(sign)
        # Reflected node transform reverses the local tangent sign.
        bitangent = scale(cross(n, t), -sign)
        for y in range(128):
            for x in range(128):
                coord = ((x+.5)/128, (y+.5)/128)
                weights = bary(coord, uv[i], uv[j], uv[k])
                if min(weights) < -1e-10 or (x, y) in seen:
                    continue
                seen.add((x, y))
                p = tuple(sum(low[q][axis]*w for q, w in zip(face, weights)) for axis in (0, 1))
                rgb = rows[y][3*x:3*x+3]
                r, g, b = [v/127.5-1 for v in rgb]
                actual = unit(add(add(scale(t, r), scale(bitangent, g)), scale(n, b)))
                # A center on a shared edge may use either incident face.
                expected = [v for a, b, c, v in planes if min(bary(p, a, b, c)) >= -1e-7]
                error = min(dist(actual, v) for v in expected)
                worst = max(worst, error)
                assert error < .008, (x, y, actual, expected, error)
                if dist(n, actual) > .05:
                    bevel += 1
                else:
                    assert max(abs(v-w) for v, w in zip(rgb, (128, 128, 255))) <= 1

    assert signs == {-1, 1} and len(seen) == 112**2 and 3500 < bevel < 4500
    print(f"Reconstructed {bevel} bevel texels on mirrored islands, maximum normal error {worst:.6f}")

    # The center lies on the shared diagonal. Read its tangent from the
    # exported local mesh and apply the two node transforms in order.
    doc, data = unpack(Path("build/tests/project-shear.glb"))
    high_node, parent, low_node = doc["nodes"]
    hi, = doc["meshes"][high_node["mesh"]]["primitives"]
    lo, = doc["meshes"][low_node["mesh"]]["primitives"]
    tangents = attribute(lo, "TANGENT")
    assert tangents[1] == tangents[2]
    t = rotate(low_node["rotation"], tangents[1][:3])
    t = unit(tuple(x*k for x, k in zip(t, parent["scale"])))
    n = (0, 0, 1)
    bitangent = scale(cross(n, t), tangents[1][3])
    slot = doc["materials"][lo["material"]]["normalTexture"]
    image = doc["images"][doc["textures"][slot["index"]]["source"]]
    view = doc["bufferViews"][image["bufferView"]]
    start = view.get("byteOffset", 0)
    row, = decode_png(data[start:start+view["byteLength"]], 3)
    r, g, b = [v/127.5-1 for v in row]
    actual = unit(add(add(scale(t, r), scale(bitangent, g)), scale(n, b)))
    error = dist(actual, attribute(hi, "NORMAL")[0])
    assert error < .008, error
    print(f"Reconstructed sheared hierarchy with normal error {error:.6f}")


if __name__ == "__main__":
    check()
