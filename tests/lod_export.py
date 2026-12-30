"""Load every game LOD independently and compare covered pixel centers."""
from __future__ import annotations

import json
import math
from pathlib import Path
import struct
import subprocess

from cli import run
from export_animation import unpack
from normal_bake_export import cross, sub, unit
from png_reader import decode_png

ROOT = Path("build/tests")
VIEWS = ((0, 0, 1), (1, 0.3, 1), (1, 0, 0))
WIDTH, HEIGHT, SCALE = 432, 324, 96
MIN_IOU = 0.9975


def read(doc, blob, index):
    field = doc["accessors"][index]
    view = doc["bufferViews"][field["bufferView"]]
    start = view.get("byteOffset", 0) + field.get("byteOffset", 0)
    size = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[field["type"]]
    fmt = "<" + size*{5123: "H", 5125: "I", 5126: "f"}[field["componentType"]]
    stride = view.get("byteStride", struct.calcsize(fmt))
    end = start+(field["count"]-1)*stride+struct.calcsize(fmt)
    assert end <= view.get("byteOffset", 0) + view["byteLength"] <= len(blob)
    return [struct.unpack_from(fmt, blob, start+i*stride) for i in range(field["count"])]


def silhouette(points, faces, towards_eye, center):
    """Orthographic scan conversion with half-open edge and span rules."""
    back = unit(towards_eye)
    right = unit(cross((0, 1, 0), back))
    up = cross(back, right)
    ox, oy, oz = center
    a, b, c = right
    d, e, f = up
    verts = [(WIDTH/2-0.5+SCALE*(a*(x-ox)+b*(y-oy)+c*(z-oz)),
              HEIGHT/2-0.5-SCALE*(d*(x-ox)+e*(y-oy)+f*(z-oz))) for x, y, z in points]
    assert all(1 < x < WIDTH-2 and 1 < y < HEIGHT-2 for x, y in verts)
    rows = [0]*HEIGHT
    for i, j, k in faces:
        (x0, y0), (x1, y1), (x2, y2) = sorted((verts[i], verts[j], verts[k]), key=lambda p: p[1])
        if math.ceil(y0) == math.ceil(y2):
            continue
        long = (x2-x0)/(y2-y0)
        for u, v, s, t in ((x0, y0, x1, y1), (x1, y1, x2, y2)):
            if v == t:
                continue
            short = (s-u)/(t-v)
            for y in range(math.ceil(v), math.ceil(t)):
                x = math.ceil(x0+(y-y0)*long)
                other = math.ceil(u+(y-v)*short)
                rows[y] |= abs((1 << x)-(1 << other))
    assert any(rows)
    return rows


def compare(reference, candidate):
    overlap = sum((x & y).bit_count() for x, y in zip(reference, candidate))
    union = sum((x | y).bit_count() for x, y in zip(reference, candidate))
    iou = overlap/union
    assert iou >= MIN_IOU, iou
    # In both directions each covered pixel must be within one pixel
    # (Chebyshev distance) of the other mask, including around the tunnels.
    for a, b in ((reference, candidate), (candidate, reference)):
        for y in range(1, HEIGHT-1):
            nearby = a[y-1] | a[y] | a[y+1]
            assert b[y] & ~(nearby | (nearby << 1) | (nearby >> 1)) == 0
    return iou


def load_level(item, folded):
    doc, blob = unpack(ROOT/item["file"])
    report = json.loads((ROOT/item["report"]).read_bytes())
    totals = report["totals"]
    assert item["level"] == report["level"]
    assert item["vertices"] == totals["unique_vertices"]
    assert item["triangles"] == totals["unique_triangles"]
    assert item["reached"] == (item["triangles"] <= item["budget"]) and item["reason"]
    points, faces, seams = [], [], []
    assert len(doc["nodes"]) == len(doc["meshes"]) == (2 if folded else 1)
    if folded:
        image, = doc["images"]
        view = doc["bufferViews"][image["bufferView"]]
        start = view.get("byteOffset", 0)
        rows = decode_png(blob[start:start+view["byteLength"]], 3)
        assert list(b"".join(rows)) == [248, 30, 18, 33, 191, 113, 40, 83, 165, 216, 195, 46]
    for slot, node in enumerate(doc["nodes"]):
        assert node["translation"] == [0, 0, 0] and node["scale"] == [1, 1, 1]
        assert node["rotation"] == [0, 0, 0, 1]
        primitive, = doc["meshes"][node["mesh"]]["primitives"]
        assert primitive["material"] == slot
        attrs = {key: read(doc, blob, index) for key, index in primitive["attributes"].items()}
        local = attrs["POSITION"]
        ids = [x for x, in read(doc, blob, primitive["indices"])]
        assert len(ids) % 3 == 0 and min(ids) >= 0 and max(ids) < len(local)
        if folded:
            material = doc["materials"][slot]["pbrMetallicRoughness"]
            assert material["baseColorTexture"].get("texCoord", 0) == slot
            for i, p in enumerate(local):
                if p[0] == 0 or p[0] == -1 or p[1] == 1:
                    seams.append((slot, p, attrs["TEXCOORD_0"][i], attrs["TEXCOORD_1"][i],
                                  attrs["NORMAL"][i], attrs["COLOR_0"][i]))
        for i in range(0, len(ids), 3):
            a, b, c = ids[i:i+3]
            normal = cross(sub(local[b], local[a]), sub(local[c], local[a]))
            assert math.isfinite(math.hypot(*normal)) and math.hypot(*normal) > 0
            faces.append((len(points)+a, len(points)+b, len(points)+c))
        points.extend(local)
    assert len(points) == item["vertices"] and len(faces) == item["triangles"]
    if folded:
        assert {uv[0] for _, p, uv, *_ in seams if p[0] == 0} == {0, 1}
    else:
        darts = set()
        for x, y, z in faces:
            for a, b in ((x, y), (y, z), (z, x)):
                assert (a, b) not in darts
                darts.add((a, b))
        assert all((b, a) in darts for a, b in darts)
        # One closed component with two tunnels has Euler characteristic -2.
        assert len(points)-len(darts)//2+len(faces) == -2
    return points, faces, sorted(seams)


def check_asset(name, folded=False):
    doc = json.loads((ROOT/f"{name}.lod.json").read_bytes())
    assert doc["version"] == 1 and doc["space"] == "source-local"
    assert doc["source"] == ({"asset": 'folded "steel"', "mesh": 3} if folded else
                            {"asset": str(ROOT/"lod-source.glb"), "mesh": 0})
    assert doc["materials"] == ([0, 1] if folded else [0])
    assert len(doc["levels"]) == 3
    center = (0, 1, 0.8) if folded else (0, 1.25, 0)
    if folded:
        assert not doc["levels"][2]["reached"]
    else:
        assert [x["triangles"] for x in doc["levels"]] == [54592, 27296, 10918]
    for i, item in enumerate(doc["levels"]):
        assert item["level"] == f"LOD{i}" and item["file"] == f"{name}-LOD{i}.glb"
        points, faces, seams = load_level(item, folded)
        masks = [silhouette(points, faces, eye, center) for eye in VIEWS]
        if i == 0:
            baseline, splits = masks, seams
            continue
        assert splits == seams
        values = [compare(a, b) for a, b in zip(baseline, masks)]
        print(name, item["level"], "silhouette IoU", *[f"{100*x:.4f}%" for x in values])


def check():
    run("--at", "f38", "--export", ROOT/"lod-source.glb", film="estuary")
    subprocess.run(["scripts/build", "bench/lod.goose", ROOT/"lod-stone"], check=True)
    print(run(film="lod-stone"), end="")
    check_asset("stone")
    check_asset("fold", folded=True)


if __name__ == "__main__":
    check()
