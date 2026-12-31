"""Measure the near chest and forelimb of a left-lead running cat GLB.

cat9-fore.csv contains side-view measurements relative to the photographed
withers (+x forward, +y down). For front/back, station is y and the observed
value is x. For belly, breast and arm, station is x and the value is y.
Bridge is the amount of uncovered height in a white strip between the lower
neck and the reaching near forearm. All comparisons use the median loaded
withers height H, 87 pixels in this footage. The view and timing are estimates.
"""

import argparse
import csv
from functools import lru_cache
import json
from pathlib import Path
import statistics
import struct

from export_animation import unpack
from run_export import REFERENCES, component, decode, measure, require


H = 87


def surface(path):
    """Near half of the bind coat, retaining torso, neck, head and right forelimb."""
    doc, data = unpack(path)

    def values(index):
        a = doc["accessors"][index]
        view = doc["bufferViews"][a["bufferView"]]
        start = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        size = {"VEC3": 3, "VEC4": 4, "SCALAR": 1}[a["type"]]
        layout = struct.Struct(f"<{size}" + {5123: "H", 5125: "I", 5126: "f"}[a["componentType"]])
        stride = view.get("byteStride", layout.size)
        return (layout.unpack_from(data, start+i*stride) for i in range(a["count"]))

    coat = next(n for n in doc["nodes"] if n.get("name") == "Coat")
    piece, = doc["meshes"][coat["mesh"]]["primitives"]
    names = [doc["nodes"][i]["name"].removeprefix("Skin_0_") for i in doc["skins"][0]["joints"]]
    keep = {"Pelvis", "Spine", "Chest", "Neck", "Head", "ShoulderR", "ElbowR", "CarpusR", "ForeR"}
    vertices = []
    for p, js, ws in zip(*(values(piece["attributes"][k]) for k in ("POSITION", "JOINTS_0", "WEIGHTS_0"))):
        total = sum(ws)
        vertices.append((p, [(j, w/total) for j, w in zip(js, ws) if w]))
    indices = [i for i, in values(piece["indices"])]
    require(len(indices) % 3 == 0, "incomplete Coat triangles")
    faces = []
    for a in range(0, len(indices), 3):
        tri = indices[a:a+3]
        sums = {}
        for i in tri:
            for j, weight in vertices[i][1]:
                sums[j] = sums.get(j, 0) + weight
        # Skin weights alone can keep the opposite upper arm, where each
        # shoulder individually contributes less than Chest. In this bind
        # the near (right) side has negative X. Use the triangle centroid.
        if names[max(sums, key=sums.get)] in keep and sum(vertices[i][0][0] for i in tri) <= 0:
            faces.append(tri)
    return {i: vertices[i] for tri in faces for i in tri}, faces


def section(points, faces, axis, station):
    """Union triangle cuts. Preserve gaps, including narrow ones between neck and arm."""
    cuts = []
    for i, j, k in faces:
        p, q, r = points[i], points[j], points[k]
        if (p[axis] <= station) == (q[axis] <= station) == (r[axis] <= station):
            continue
        hits = [a[1-axis] + (station-a[axis]) * (b[1-axis]-a[1-axis]) / (b[axis]-a[axis])
                for a, b in ((p, q), (q, r), (r, p)) if (a[axis] <= station) != (b[axis] <= station)]
        cuts.append(sorted(hits))
    spans = []
    for lo, hi in sorted(cuts):
        if spans and lo <= spans[-1][1]+1e-6:
            spans[-1][1] = max(spans[-1][1], hi)
        elif hi > lo:
            spans.append([lo, hi])
    return spans


def readout(spans, field, elbow_x):
    if field == "bridge":
        return 25 - sum(max(0, min(hi, 50)-max(lo, 25)) for lo, hi in spans)
    if not spans:
        return None  # The coat falls short of this station.
    if field == "arm":
        return spans[-1][1]  # beneath the chin
    # Ignore detached patches such as a muzzle ahead of the chest.
    center = elbow_x if field == "back" else 0
    lo, hi = min(spans, key=lambda span: max(0, span[0]-center, center-span[1]))
    return lo if field == "back" else hi


def compare(path, report=None):
    if report is None:
        report = measure(path, "cat", lead_left=True)
    source_period, origin, period, _ = REFERENCES["cat"]
    require(report["animal"] == "cat" and report["lead_left"] and report["period_frames"] == period,
            "expected the default left-lead cat run")
    scale = H / float(report["withers_m"])
    height, _, dorsal, poses = decode(path)
    require(abs(height-.25) < 1e-5, "expected the default-size cat")
    cycle = [next(poses) for _ in range(period+1)]
    vertices, faces = surface(path)

    @lru_cache(None)
    def project(phase):
        # Linear interpolation of baked surface positions, evaluated by
        # blending the affine palettes before applying the vertex weights.
        index, u = divmod(phase, 1)
        (a, ja), (b, jb) = cycle[int(index):int(index)+2]
        palette = [[x+(y-x)*u for x, y in zip(l, r)] for l, r in zip(a, b)]

        def z(joint):
            return ja[joint][2]*(1-u) + jb[joint][2]*u

        def coord(vertex, offset):
            p, ws = vertex
            return sum(w*component(palette[j], p, offset) for j, w in ws)

        origin_z = z("Chest")
        top = max(coord(v, 4) for v in dorsal if abs(coord(v, 8)-origin_z) <= .0225*height)
        points = {i: ((coord(v, 8)-origin_z)*scale, (top-coord(v, 4))*scale) for i, v in vertices.items()}
        return points, (z("ElbowR")-origin_z)*scale

    rows = []
    with Path(__file__).with_name("fixtures").joinpath("cat9-fore.csv").open(newline="") as src:
        for record in csv.DictReader(src):
            image = int(record["image"])
            phase = (image-origin) % source_period * period / source_period
            points, elbow_x = project(phase)
            field = record["field"]
            station = int(record["station_px"])
            axis = 1 if field in ("front", "back") else 0
            observed = int(record["observed_px"])
            actual = readout(section(points, faces, axis, station), field, elbow_x)
            rows.append(dict(image=image, key=round(phase, 3), stage=record["stage"], field=field,
                             station_h=round(station/H, 4), source_h=round(observed/H, 4),
                             skin_h=None if actual is None else round(actual/H, 4),
                             delta_h=None if actual is None else round((actual-observed)/H, 4)))
    return rows


def summary(rows):
    for stage, field in sorted({(r["stage"], r["field"]) for r in rows}):
        group = [r for r in rows if (r["stage"], r["field"]) == (stage, field)]
        errors = [abs(r["delta_h"]) for r in group if r["delta_h"] is not None]
        if errors:
            yield stage, field, len(errors), statistics.mean(errors), max(errors)
        else:
            yield stage, field, 0, None, None


def self_test():
    require(readout([], "arm", 0) is None, "missing edge must be explicit")
    require(readout([], "bridge", 0) == 25, "missing strip must report full gap")
    # The outer bounds stay put, but a missing chest-to-arm bridge must register.
    faces = [(0, 1, 2), (1, 2, 3), (4, 5, 6), (5, 6, 7)]
    for y, gap in ((32, 0), (35, 0), (48, 13)):
        points = [(x, v) for v in (0, 35, y, 60) for x in (0, 70)]
        spans = section(points, faces, 0, 30)
        require(readout(spans, "bridge", 0) == gap, "wrong gap inside chest profile")
        require(readout(spans, "arm", 0) == 60, "wrong arm edge")
        spans = section(points, faces, 1, 30)
        require(readout(spans, "front", 0) == 70 and readout(spans, "back", 0) == 0,
                "wrong front or back edge")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glb", type=Path, nargs="?", help="Four-second left-lead cat gallop at 60 Hz")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        if not args.glb:
            print(json.dumps({"passed": True}) if args.json else "Cat chest profile controls passed")
            parser.exit()
    if not args.glb:
        parser.error("supply a GLB or --self-test")
    rows = compare(args.glb)
    if args.json:
        print(json.dumps(rows, indent=2, allow_nan=False))
    else:
        print("stage     field      samples   mean |Δ| H    max |Δ| H")
        for stage, field, n, mean, largest in summary(rows):
            error = f"{mean:12.4f} {largest:12.4f}" if n else "  unavailable"
            print(f"{stage:10s}{field:10s}{n:7d} {error}")
        for row in rows:
            if row["skin_h"] is None:
                print(f"No coat at {row['field']} station {row['station_h']:.4f} H in image {row['image']}")
