"""Compare the left-lead 60 Hz cat gallop with side views in LaSOT cat-9.

Only the observed outlines are in fixtures/cat9-legs.csv. The point on
the proximal shaft, apparent carpus/hock and toe are original image pixels
(+x forward, +y down). A straight reach has no distinct joint corner.
Partial picks have a less certain endpoint. Hidden feet are omitted.
A few pixels of uncertainty can move a short segment by tens of degrees.
Pitch goes from forward (0°) through down (90°) to back (180°). Bend is
the included projected angle. A straight shaft has a 180° bend. Lengths
use the median loaded withers height of each sequence. These are outline
proxies for one recording, without camera calibration or bone markers.
"""

import argparse
import csv
from functools import lru_cache
import json
import math
from pathlib import Path
import statistics
import struct

from export_animation import unpack
from run_export import FEET, component, decode, measure, require


FIXTURES = Path(__file__).resolve().with_name("fixtures")


def surfaces(path):
    """Triangles touching the near lower legs, without the opposite leg behind."""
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
    attributes = [values(piece["attributes"][k]) for k in ("POSITION", "JOINTS_0", "WEIGHTS_0")]
    vertices, dominant = [], []
    for p, js, ws in zip(*attributes):
        total = sum(ws)
        vertices.append((p, [(j, w/total) for j, w in zip(js, ws) if w]))
        dominant.append(names[js[ws.index(max(ws))]])
    indices = [i for i, in values(piece["indices"])]
    require(len(indices) % 3 == 0, "incomplete Coat triangles")
    faces = [indices[i:i+3] for i in range(0, len(indices), 3)]
    result = {}
    for leg, chain in [("ForeR", {"ElbowR", "CarpusR", "ForeR"}),
                       ("HindR", {"StifleR", "HockR", "HindR"})]:
        patch = [tri for tri in faces if any(dominant[i] in chain for i in tri)]
        result[leg] = {i: vertices[i] for tri in patch for i in tri}, patch
    return result


def width(points, faces, a, b, offset):
    """Return thickness and signed centre along a perpendicular cross section."""
    length = math.dist(a, b)
    require(length > 1e-6, "collapsed leg segment")
    x, y = (t/length for t in (b[0]-a[0], b[1]-a[1]))
    coords = {}
    for i, (u, v) in points.items():
        u, v = u-a[0], v-a[1]
        coords[i] = u*x+v*y-offset, v*x-u*y
    segments = []
    for i, j, k in faces:
        p, q, r = coords[i], coords[j], coords[k]
        if (p[0] < 0) == (q[0] < 0) == (r[0] < 0):
            continue
        hits = [v-u*(t-v)/(s-u) for (u, v), (s, t) in ((p, q), (q, r), (r, p))
                if (u < 0) != (s < 0)]
        segments.append(sorted(hits))
    # A bent leg can cross the same line twice. The bone chord can
    # also lie outside a curved calf. Pick the nearest connected strip.
    spans = []
    for low, high in sorted(segments):
        if spans and low <= spans[-1][1]+1e-7:
            spans[-1][1] = max(spans[-1][1], high)
        else:
            spans.append([low, high])
    require(spans, "missing projected leg cross section")
    low, high = min(spans, key=lambda span: max(0, span[0], -span[1]))
    return high-low, (low+high)*.5


def pitch(a, b):
    require(math.dist(a, b) > 1e-6, "coincident leg landmarks")
    return math.degrees(math.atan2(b[1]-a[1], b[0]-a[0]))


def bend(a, b, c):
    return 180-abs(math.remainder(pitch(a, b)-pitch(b, c), 360))


def compare(path, report=None):
    """Optionally reuse the matching run_export.measure report for this GLB."""
    path = Path(path)
    if report is None:
        report = measure(path, "cat", lead_left=True)
    require(report["animal"] == "cat" and report["lead_left"], "expected a left-lead cat")
    unit = report["withers_m"]
    period = report["period_frames"]
    height, paws, dorsal, poses = decode(path)
    require(abs(height-.25) < 1e-5 and period == 18 and math.isfinite(unit) and unit > 0, "expected the default running cat")
    cycle = [next(poses) for _ in range(period+1)]
    # Follow the same bind vertices as run_export.sample, even as the paw turns over.
    toes = {}
    for foot, points in zip(FEET, paws.values()):
        end = max(p[2] for p, _ in points)
        toes[foot] = [(p, ws) for p, ws in points if p[2] >= end-.02*height]

    # Same dorsal windows as run_export.sample, over the chest or rump.
    @lru_cache(None)
    def top(index, anchor):
        palette, joints = cycle[index]
        z = joints[anchor][2]
        return max(sum(w*component(palette[b], p, 4) for b, w in ws) for p, ws in dorsal
                   if abs(z-sum(w*component(palette[b], p, 8) for b, w in ws)) <= .0225*height)

    skin = surfaces(path)
    with (FIXTURES / "cat9.csv").open(newline="") as src:
        body = {int(r["image"]): r for r in csv.DictReader(src)}
    pixels = statistics.median(int(r["loaded_height"]) for r in body.values() if r["loaded_height"])
    require(pixels == 87, "unexpected projected withers calibration")
    data = json.loads((FIXTURES.parents[1] / "docs/site/footfall-reference.json").read_text())
    cat = next(r for r in data if r["animal"] == "cat")
    other = cat["second"]
    with (FIXTURES / "cat9-legs.csv").open(newline="") as src:
        samples = list(csv.DictReader(src))
    require(len(samples) == len({(r["image"], r["leg"]) for r in samples}) == 44 and
            len({r["image"] for r in samples}) == 27,
            "expected 44 distinct cat leg observations")

    rows = []
    for s in samples:
        image, leg, stage = int(s["image"]), s["leg"], s["stage"]
        if image <= other["end"]:
            phase = (image-other["start"])/(other["end"]-other["start"]) + other["clock_phase"]
        else:
            phase = (image-cat["source_origin"])/cat["source_period"]
        key = phase % 1 * period
        k = math.floor(key)

        # Interpolate side-view positions, never wrapped angles. The extra
        # key retains root travel across the stride boundary.
        def mix(a, b):
            return (a+(key-k)*(b-a))/unit

        def joint(name):
            a, b = cycle[k][1][name], cycle[k+1][1][name]
            return mix(a[2], b[2]), -mix(a[1], b[1])

        def project(p, ws):
            return tuple(sign*sum(w*mix(component(cycle[k][0][j], p, axis),
                                        component(cycle[k+1][0][j], p, axis))
                                  for j, w in ws) for sign, axis in ((1, 8), (-1, 4)))

        def add(field, reference, model):
            delta = model-reference
            if field.endswith("_deg"):
                delta = math.remainder(delta, 360)
            require(math.isfinite(delta), f"nonfinite {field} at image {image}")
            rows.append(dict(image=image, key=round(key, 3), leg=leg, field=field, visibility=s["visibility"],
                             source=round(reference, 5), model=round(model, 5), delta=round(delta, 5)))

        fore = leg.startswith("Fore")
        limb = "fore" if fore else "hind"
        p, a, t = [(int(s[name+"_x"]), int(s[name+"_y"])) for name in ("shaft", "ankle", "toe")]
        shaft = joint(("Elbow" if fore else "Stifle")+leg[-1])
        ankle = joint(("Carpus" if fore else "Hock")+leg[-1])
        toe = tuple(map(statistics.mean, zip(*(project(*v) for v in toes[leg]))))
        add(f"{limb}_{stage}_deg", pitch(a, t), pitch(ankle, toe))
        if stage in ("support", "land"):
            add(limb+"_shaft_deg", pitch(p, a), pitch(shaft, ankle))
            add(limb+"_bend_deg", bend(p, a, t), bend(shaft, ankle, toe))
            add(limb+"_height_h", (int(s["ground_y"])-a[1])/pixels, -ankle[1])
        if stage == "push":
            add("hind_push_height_h", (int(s["ground_y"])-a[1])/pixels, -ankle[1])
        if stage in ("reach", "land") and body.get(image, {}).get("withers_x"):
            center = (int(body[image]["withers_x"])+int(body[image]["rump_x"]))/2
            model = (joint("TailBase")[0]+joint("Chest")[0])/2
            add(limb+"_lead_h", (t[0]-center)/pixels, toe[0]-model)
        if stage in ("reach", "swing") and body.get(image, {}).get("withers_y"):
            anchor, field = ("Chest", "withers_y") if fore else ("TailBase", "rump_y")
            drop = toe[1]+mix(top(k, anchor), top(k+1, anchor))
            add(limb+"_drop_h", (t[1]-int(body[image][field]))/pixels, drop)

        # Isolated bright sections only. The CSV gives the rounded width
        # and midpoint of the white interval nearest each station in
        # pixels (bilinear scan of min(R,G,B) >= 145 at 1/8 px spacing).
        # Fur, blur and threshold choice cost a few pixels of precision.
        if s["shaft_px"]:
            vertices, faces = skin[leg]
            projected = {i: project(*v) for i, v in vertices.items()}
            for field, a0, b0, offset in [("shaft", ankle, shaft, .14),
                                          ("bridge", ankle, toe, .105),
                                          ("paw", toe, ankle, .065)]:
                if s[field+"_px"]:
                    size, center = width(projected, faces, a0, b0, offset)
                    label = "fore_fold" if stage == "fold" else limb
                    add(f"{label}_{field}_h", int(s[field+"_px"])/pixels, size)
                    if field == "shaft":
                        # Offset is signed along the image-plane normal
                        # (-dy, dx) from the ankle-to-shaft chord.
                        add(label+"_offset_h", int(s["shaft_offset_px"])/pixels, center)
    return rows


def summary(rows):
    """Yield the sample count, mean absolute error and largest error per field."""
    for field in sorted({r["field"] for r in rows}):
        errors = [abs(r["delta"]) for r in rows if r["field"] == field]
        yield field, len(errors), statistics.mean(errors), max(errors)


def self_test():
    # A paw pointing backwards and an upright stick can have identical
    # height at the wrist but radically different pitch and bend.
    elbow, wrist, back, down = (0, -1), (0, 0), (-1, 0), (0, 1)
    require(pitch(wrist, back) == 180 and pitch(wrist, down) == 90, "reversed toe pitch")
    require(bend(elbow, wrist, back) == 90 and bend(elbow, wrist, down) == 180,
            "a straight foreleg passed as folded")
    # Two projected strips. Distinguish an over-thick shaft from a
    # second limb crossing the line further away.
    faces = [(0, 1, 2), (1, 2, 3), (4, 5, 6), (5, 6, 7)]
    for radius in (.025, .08):
        points = dict(enumerate((x, y) for y in (-radius, radius, .25, .4) for x in (0, 1)))
        seen, center = width(points, faces, wrist, (1, 0), .14)
        require(abs(seen-2*radius) < 1e-8, "wrong connected limb width")
        shifted, offset = width(points, faces, (0, -.1), (1, -.1), .14)
        require(abs(seen-shifted)+abs(center)+abs(offset-.1) < 1e-8, "misread offset leg surface")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glb", type=Path, nargs="?", help="Four-second left-lead cat gallop at 60 Hz")
    parser.add_argument("--json", action="store_true", help="Report every observation and matching key")
    parser.add_argument("--self-test", action="store_true", help="Exercise pitch, bend and width controls")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        if not args.glb:
            print(json.dumps({"passed": True}) if args.json else "Cat leg controls passed")
            parser.exit()
    if not args.glb:
        parser.error("supply a GLB or --self-test")
    try:
        rows = compare(args.glb)
    except (AssertionError, KeyError, ValueError, IndexError, OSError, struct.error, StopIteration) as error:
        parser.exit(1, f"{args.glb} failed the cat leg comparison. {error}\n")
    if args.json:
        print(json.dumps(rows, indent=2, allow_nan=False))
    else:
        print("field               samples     mean |Δ|       max |Δ|")
        for field, count, mean, largest in summary(rows):
            print(f"{field:20s}{count:7d} {mean:12.4f}  {largest:12.4f}")
