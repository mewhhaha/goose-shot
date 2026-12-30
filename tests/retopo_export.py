"""Follow boundary loops after chart splitting and both exported face poses."""
import math
from pathlib import Path
import struct

from export_animation import unpack
from normal_bake_export import cross, sub


def check():
    doc, blob = unpack(Path("build/tests/puppet.glb"))
    mesh, = doc["meshes"]
    primitive, = mesh["primitives"]
    assert mesh["extras"]["targetNames"] == ["Blink", "Open"]
    assert doc["materials"][0]["normalTexture"]["texCoord"] == 1

    def read(index):
        a = doc["accessors"][index]
        view = doc["bufferViews"][a["bufferView"]]
        start = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        code = {5123: "H", 5125: "I", 5126: "f"}[a["componentType"]]
        fmt = "<" + code*{"SCALAR": 1, "VEC3": 3}[a["type"]]
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, blob, start+i*stride) for i in range(a["count"])]

    indices = [i for i, in read(primitive["indices"])]
    points = read(primitive["attributes"]["POSITION"])
    blink, mouth = [read(t["POSITION"]) for t in primitive["targets"]]
    assert len(indices) == 5032*3 and len(blink) == len(mouth) == len(points)
    # Apply each target separately and at the combined key, retaining the
    # rest index buffer exactly as a game runtime would.
    def area(p, a, b, c):
        return cross(sub(p[b], p[a]), sub(p[c], p[a]))

    for eyes, jaw in ((1, 0), (0, 1), (1, 1)):
        posed = [tuple(x+eyes*a+jaw*b for x, a, b in zip(p, u, v))
                 for p, u, v in zip(points, blink, mouth)]
        for i in range(0, len(indices), 3):
            ids = indices[i:i+3]
            normal = area(points, *ids)
            moved = area(posed, *ids)
            assert sum(a*b for a, b in zip(normal, moved)) > 0, (eyes, jaw, ids)

    # All render copies of a logical corner must move together at seams.
    copies = {}
    mapped = []
    for i, point in enumerate(points):
        first = copies.setdefault(point, i)
        assert blink[first] == blink[i] and mouth[first] == mouth[i]
        mapped.append(first)
    assert len(copies) < len(points)
    darts = set()
    for i in range(0, len(indices), 3):
        a, b, c = [mapped[j] for j in indices[i:i+3]]
        for x, y in ((a, b), (b, c), (c, a)):
            assert x != y and (x, y) not in darts
            darts.add((x, y))
    boundary = [(a, b) for a, b in darts if (b, a) not in darts]
    edges = dict(boundary)
    assert len(boundary) == len(edges) == len(set(edges.values())) == 68
    loops = []
    while edges:
        seed = min(edges)
        ids = [seed]
        while edges[ids[-1]] != seed:
            ids.append(edges.pop(ids[-1]))
        edges.pop(ids[-1])
        loops.append(ids)
    assert sorted(map(len, loops)) == [20, 20, 28]

    clip, = doc["animations"]
    track, = clip["samplers"]
    assert clip["name"] == "Greeting" and clip["channels"][0]["target"]["path"] == "weights"
    values = [v for v, in read(track["output"])]
    assert values[4:6] == [1, 1]
    for ids in loops:
        eye = len(ids) == 20
        assert all(math.hypot(*(mouth if eye else blink)[i]) == 0 for i in ids)
        before = [points[i][1] for i in ids]
        after = [points[i][1]+blink[i][1]+mouth[i][1] for i in ids]
        extent = (max(after)-min(after))/(max(before)-min(before))
        assert (.1 < extent < .25) if eye else (1.7 < extent < 1.9)
    print("GLB preserves three boundary loops and independent eyelid and lip morphs")


if __name__ == "__main__":
    check()
