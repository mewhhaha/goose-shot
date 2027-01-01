"""Measure Footfall's exported running cycle without the gait solver or 3D packages.

python3 tests/run_export.py dog dog.glb
python3 tests/run_export.py cat cat.glb --lead-left --json

Ground contact and silhouette measurements come from the baked skin.
See docs/run_measurements.md for the conventions and reference uncertainty.
"""

import argparse
import json
import math
import statistics
import struct
from functools import lru_cache
from pathlib import Path

from export_animation import unpack


FEET = ("ForeL", "ForeR", "HindL", "HindR")
# Source images in FEET order for a right lead. Each tuple gives the
# landing, release and their uncertainties. The cat was filmed on the
# opposite lead, so its two left/right pairs are already swapped here.
REFERENCES = {
    # animal: (source period, first hind index, output period at 60 Hz, feet)
    "dog": (79, 217, 18, [(176, 193, 2, 2), (187, 205, 2, 1),
                          (230, 249, 2, 2), (217, 238, 2, 1)]),
    # Galloping cat, zero-based images. The white paws and their
    # reflections separate at release. See fixtures/milla.csv.
    "cat": (68, 114, 18, [(148, 170, 2, 2), (159, 178, 2, 2),
                          (125, 146, 2, 2), (114, 140, 2, 2)]),
    # UVG Jockey. The final supported images are 431, 442, 416 and
    # 425 respectively. As for paws, release means the first clear image.
    "horse": (53, 402, 27, [(419, 432, 2, 2), (428, 443, 2, 2),
                            (402, 417, 2, 2), (412, 426, 2, 2)]),
}


# Particular side-view exposures, in projected withers heights. Their footage
# includes perspective, fur, occlusions and turns. Shape deltas provide
# context for the timing check, without presuming calibrated anatomy.
SHAPES = {
    "dog": [(161, "paw_drop", 98/306), (168, "paw_drop", 64/306),
            (168, "span", 2.96), (176, "arch", -.018), (209, "arch", .080),
            (209, "crossover", 1.12), (214, "crossover", .82),
            (209, "tail_lift", 102/306), (245, "tail_lift", -169/306)],
    # Side view at the gather and first forepaw landing. The median
    # floor-to-withers distance under forepaw support is 109 pixels.
    "cat": [(115, "span", 27/109), (115, "arch", 7/109),
            (115, "tail_drop", -35/109), (115, "rump_rise", -3/109),
            (148, "span", 281/109), (148, "arch", 2.98/109),
            (148, "tail_drop", -76/109), (148, "rump_rise", 12/109)],
    "horse": [(9, "span", 2.20), (0, "span", .56), (0, "clearance", .22)],
}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def local(t, q, scale):
    x, y, z, w = q
    require(abs(math.hypot(*q) - 1) < 1e-5 and tuple(scale) == (1, 1, 1), "expected rigid bones")
    return (1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w), t[0],
            2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w), t[1],
            2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y), t[2])


def compose(a, b):
    # Row-major affine transforms in metres, with Y up and Z forward.
    return tuple(a[i]*b[j] + a[i+1]*b[j+4] + a[i+2]*b[j+8]
                 + (a[i+3] if j == 3 else 0)
                 for i in (0, 4, 8) for j in range(4))


def position(m):
    return m[3], m[7], m[11]


def component(m, p, i):
    return m[i]*p[0] + m[i+1]*p[1] + m[i+2]*p[2] + m[i+3]


def decode(path, *, dog_tip=None):
    doc, data = unpack(path)

    @lru_cache(None)
    def values(index):
        a = doc["accessors"][index]
        view = doc["bufferViews"][a["bufferView"]]
        start = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        size = {"SCALAR": 1, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        layout = struct.Struct("<" + str(size) + {5123: "H", 5126: "f"}[a["componentType"]])
        stride = view.get("byteStride", layout.size)
        return [layout.unpack_from(data, start + i*stride) for i in range(a["count"])]

    nodes = doc["nodes"]
    named = {v["name"]: i for i, v in enumerate(nodes) if "name" in v}
    children = {j: i for i, n in enumerate(nodes) for j in n.get("children", [])}
    skin, = doc["skins"]
    joints = skin["joints"]
    names = [nodes[i]["name"].removeprefix("Skin_0_") for i in joints]
    require(len(names) == len(set(names)) == 25 and
            all(nodes[i]["name"] == "Skin_0_" + name for name, i in zip(names, joints)),
            "expected the 25 Footfall skin joints")
    bind = [tuple(m[4*c+r] for r in range(3) for c in range(4))
            for m in values(skin["inverseBindMatrices"])]
    require(len(bind) == len(joints), "incomplete inverse bind palette")
    # The bind has no roll or yaw. Translation of its inverse has the
    # opposite sign to the paw's X coordinate relative to the midline.
    center_x = bind[names.index("Pelvis")][3]
    for name in FEET:
        sign = 1 if name.endswith("L") else -1
        require((center_x - bind[names.index(name)][3]) * sign > 0,
                f"{name} on wrong side of glTF bind")
    coat = nodes[named["Coat"]]
    require(coat["skin"] == 0, "Coat must use the exported skin")
    primitive, = doc["meshes"][coat["mesh"]]["primitives"]
    pos, ids, weights = [values(primitive["attributes"][key])
                         for key in ("POSITION", "JOINTS_0", "WEIGHTS_0")]
    require(len(pos) == len(ids) == len(weights), "incomplete skin attributes")
    clip, = doc["animations"]
    tracks = {}
    frames = range(241)
    for channel in clip["channels"]:
        target = channel["target"]
        sampler = clip["samplers"][channel["sampler"]]
        times = values(sampler["input"])
        keys = values(sampler["output"])
        require(len(times) == len(keys) == len(frames)
                and all(abs(t[0] - i/60) < 3e-7 for i, t in enumerate(times))
                and sampler.get("interpolation", "LINEAR") == "LINEAR",
                "expected the full 241 sampled keys at 60 Hz")
        tracks[target["node"], target["path"]] = keys

    def pose(k):
        @lru_cache(None)
        def world(i):
            def get(field, default):
                key = (i, field)
                if key in tracks:
                    return tracks[key][k]
                return nodes[i].get(field, default)

            require("matrix" not in nodes[i], "expected TRS joint nodes")
            mat = local(get("translation", (0, 0, 0)), get("rotation", (0, 0, 0, 1)),
                        get("scale", (1, 1, 1)))
            return compose(world(children[i]), mat) if i in children else mat

        bones = [world(i) for i in joints]
        for name, m in zip(names, bones):
            require(math.dist(m, world(named[name])) < 2e-5, f"{name} socket drift at f{k}")
        points = dict(zip(names, map(position, bones)))
        # The tabby's terminal fur cap is centred on the last point of
        # the sweep in studies/footfall_cat.goose, in TailTip's local space.
        tip = bones[names.index("TailTip")]
        points["CatCap"] = tuple(component(tip, (0, .079*h, .15*h), i) for i in (0, 4, 8))
        return [compose(m, b) for m, b in zip(bones, bind)], points

    chest = bind[names.index("Chest")]
    require(chest[4:7] == (0, 1, 0), "expected an upright bind")
    h = -chest[7]
    paws = {names.index(key): [] for key in FEET}
    dorsal = []
    # The sighthound has a swept-back tail with a small white tip.
    # Follow the same bind vertices through a stride even as the legs
    # stretch past them. Include all contributing joints at the tip.
    end = min(p[2] for p in pos) + .017*h if dog_tip is not None else None
    for p, js, ws in zip(pos, ids, weights):
        total = sum(ws)
        require(min(ws) >= 0 and abs(total-1) < 2e-6 and max(js) < len(joints)
                and all(map(math.isfinite, p)), "invalid coat vertex or weights")
        pairs = [(j, w/total) for j, w in zip(js, ws) if w]
        dominant = max(pairs, key=lambda pair: pair[1])[0]
        if p[1] < 1e-6*h:
            require(dominant in paws and len(pairs) == 1, "unbound contact patch")
        if dominant in paws:
            paws[dominant].append((p, pairs))
        # A raised tail can pass directly above its root in projection.
        if (p[1] > .95*h and abs(p[2]) < .79*h and abs(p[0]) < .18*h
                and not names[dominant].startswith("Tail")):
            dorsal.append((p, pairs))
        if dog_tip is not None and p[2] < end:
            dog_tip.append((p, pairs))
    return h, paws, dorsal, map(pose, frames)


def toe_tip(points, height):
    """Choose one patch of fur per foot in the bind pose and follow those vertices."""
    end = max(p[2] for p, _ in points)
    return [(p, ws) for p, ws in points if p[2] >= end-.02*height]


def sample(path, animal=None, lead_left=False):
    dog_tip = [] if animal == "dog" else None
    h, paws, dorsal, poses = decode(path, dog_tip=dog_tip)
    # Only the flat soles must be rigid. Around the ankle and toe the
    # skin can blend into other bones, even near the floor.
    soles = [[p for p, _ in points if abs(p[1]) < 1e-6*h] for points in paws.values()]
    require(all(len(sole) >= 5 for sole in soles), "missing rigid sole vertices")
    # Keep one immutable toe landmark per foot, chosen in the bind pose.
    # Choosing the lowest vertex anew each frame could hide a sliding foot.
    for sole in soles:
        sole.sort(key=lambda p: -p[2])
    toes = [toe_tip(points, h) for points in paws.values()]
    # The horse’s shoulder joint is in front of the scapular ridge. A
    # vertical line through Chest hits the sloping neck. Track the upper
    # midline at the ridge centre in horse_barrel (bind Z = .254h).
    ridge = []
    if animal == "horse":
        ridge = [(p, ws) for p, ws in dorsal if abs(p[2]/h - .254) <= .0225 and abs(p[0]) < .04*h]
        require(ridge, "missing horse withers")
    previous = [None] * 4
    drift = 0
    frames = []
    for k, (palette, joints) in enumerate(poses):
        bottom, tips = [], []
        for i, (j, points) in enumerate(paws.items()):
            y = min(sum(w*component(palette[b], p, 4) for b, w in ws) for p, ws in points)
            bottom.append(y)
            z = sum(w*component(palette[b], p, 8) for p, ws in toes[i] for b, w in ws)
            tips.append(z/len(toes[i]))
            if abs(y) <= 1e-5*h:
                plate = [tuple(component(palette[j], p, r) for r in (0, 4, 8)) for p in soles[i]]
                flat = max(abs(p[1]) for p in plate) <= 2e-5*h
                if previous[i] is None:
                    require(flat, f"{FEET[i]} tilted at landing f{k}")
                    previous[i] = plate
                expected = previous[i]
                if not flat:
                    # Only the horse can raise its heel. Reconstruct the
                    # entire patch by rotating its landing pose about the
                    # original forward edge, never the current foot position.
                    pitch = math.atan2(-palette[j][6], palette[j][10])
                    require(animal == "horse" and 0 < pitch < math.pi/2
                            and abs(plate[0][1]) <= 1e-5*h, f"{FEET[i]} tilted sole at f{k}")
                    toe = expected[0][2]
                    sine, cosine = math.sin(pitch), math.cos(pitch)
                    expected = [(x, sine*(toe-z), toe+cosine*(z-toe)) for x, _, z in expected]
                drift = max(drift, max(map(math.dist, plate, expected)))
            else:
                previous[i] = None

        # Sample the orthographic upper outline within a narrow band
        # (±2.25% of bind height) above each reference plane. Exclude the
        # head and free tail by selecting trunk skin in the bind pose.
        a = joints["TailBase"][2]
        b = joints["Chest"][2]
        if ridge:
            b = sum(w*component(palette[j], p, 8) for p, ws in ridge for j, w in ws) / len(ridge)
        require(b > a, f"reversed torso at f{k}")
        top = [-math.inf] * 3
        for p, pairs in dorsal:
            z = sum(w*component(palette[j], p, 8) for j, w in pairs)
            t = (z - a) * 2/(b - a)
            index = round(t)
            if 0 <= index <= 2 and abs(t-index)*(b-a) <= .045*h:
                y = sum(w*component(palette[j], p, 4) for j, w in pairs)
                top[index] = max(top[index], y)
        require(all(map(math.isfinite, top)), f"missing dorsal samples at f{k}")
        arch = (top[1] - (top[0]+top[2])/2)*(b-a)/math.hypot(b-a, top[2]-top[0])
        frames.append(dict(feet=[abs(y) <= 1e-5*h for y in bottom],
                           withers=top[2], arch=arch, span=max(tips)-min(tips),
                           crossover=max(tips[2:])-min(tips[:2]), clearance=min(bottom),
                           travel=joints["Pelvis"][2], rump_rise=top[0]-top[2],
                           tail_drop=top[0]-joints["CatCap"][1], tail_reach=a-joints["CatCap"][2]))
        if dog_tip is not None:
            y = sum(w*component(palette[j], p, 4) for p, ws in dog_tip for j, w in ws)
            frames[-1]["tail_lift"] = y/len(dog_tip) - joints["TailBase"][1]
            # The leading forepaw lands second. Measure its visible toe
            # tip, even if the ball of the foot is already level.
            lead = int(not lead_left)
            toe = toes[lead]
            y = sum(w*component(palette[j], p, 4) for p, ws in toe for j, w in ws)
            frames[-1]["paw_drop"] = joints["Carpus" + FEET[lead][-1]][1] - y/len(toe)
    return h, drift, frames


def timing(frames, animal, lead_left):
    size, origin, period, events = REFERENCES[animal]
    result = {}
    for i, foot in enumerate(FEET):
        on, off, a, b = events[i ^ int(lead_left)]
        item = dict(source_duty=round((off-on)/size, 4))
        # Exclude clipped starts. A contact beginning at key zero also
        # appears in each following cycle, so no event has to be guessed.
        for plant, name, key, error in [(True, "land", on, a), (False, "lift", off, b)]:
            observed = [k for k in range(1, len(frames))
                        if frames[k]["feet"][i] == plant and frames[k-1]["feet"][i] != plant]
            require(observed, f"{foot} never {name}s")
            expected = range(observed[0] % period or period, len(frames), period)
            require(observed == list(expected), f"{foot} {name} must repeat every {period} keys")
            phase = (key-origin) % size / size
            # One rendered key of quantization plus the annotated uncertainty.
            delta = math.remainder(observed[0] - phase*period, period)
            tolerance = 1 + error*period/size
            require(abs(delta) <= tolerance,
                    f"{foot} {name} differs by {delta:+.2f} keys, expected within {tolerance:.2f}")
            item[name] = dict(source_frame=key, source_error=error, source_phase=round(phase, 4),
                              key=observed[0] % period,
                              delta_keys=round(delta, 3), tolerance_keys=round(tolerance, 3))
        item["duty"] = round((item["lift"]["key"] - item["land"]["key"]) % period / period, 4)
        result[foot] = item
    return result


def flights(cycle):
    """Count consecutive unsupported samples preceding each touchdown."""
    result = []
    for k, row in enumerate(cycle):
        if row["planted"] and not cycle[k-1]["planted"]:
            n = 1
            while not cycle[k-n-1]["planted"]:
                n += 1
            kind = "gathered" if row["planted"][0].startswith("Hind") else "extended"
            result.append(dict(kind=kind, first_key=(k-n) % len(cycle), keys=n))
    return result


def compare(animal, cycle):
    size, origin, period, _ = REFERENCES[animal]
    if animal == "horse":
        # The silhouette scan is a separate 15-image Muybridge sequence.
        size, origin = 15, 3
    result = []
    for source, field, target in SHAPES[animal]:
        k = round((source-origin) % size * period / size) % period
        actual = cycle[k][field]
        result.append(dict(source_frame=source, key=k, field=field, source_h=round(target, 4),
                           skin_h=actual, delta_h=round(actual-target, 4)))
    return result


def measure(path, animal, lead_left=False):
    height, drift, frames = sample(path, animal, lead_left)
    require(abs(height-{"cat": .25, "dog": .55, "horse": 1.4}[animal]) < 1e-5,
            f"unexpected bind height for {animal}")
    feet = timing(frames, animal, lead_left)
    period = REFERENCES[animal][2]
    h = statistics.median(f["withers"] for f in frames if any(f["feet"][:2]))
    floor = min(f["clearance"] for f in frames)
    require(floor >= -height*1e-5, f"feet below floor by {-floor:.6f} m")
    require(drift < height*4e-5, f"planted sole slipped {drift:.6f} m")
    require(all(f["withers"] > 0 for f in frames), "expected positive withers height")
    require(all(b["travel"] > a["travel"] for a, b in zip(frames, frames[1:])),
            "expected forward travel on +Z")

    # Median across complete cycles at each key. Align zero to the first hind
    # strike, even when comparing against clips starting at a fore strike.
    cycle = []
    for k in range(period):
        group = frames[k:len(frames)//period*period:period]
        row = dict(key=k, planted=[name for i, name in enumerate(FEET) if group[0]["feet"][i]])
        fields = ("span", "crossover", "arch", "clearance")
        if animal == "cat":
            fields += ("tail_drop", "tail_reach", "rump_rise")
        elif animal == "dog":
            fields += ("tail_lift", "paw_drop")
        for name in fields:
            row[name] = round(statistics.median(f[name] for f in group)/h, 4)
        cycle.append(row)
    reach = max(cycle, key=lambda r: r["span"])
    tuck = min(cycle, key=lambda r: r["span"])
    cross = max(cycle, key=lambda r: r["crossover"])
    arch = max(cycle, key=lambda r: r["arch"])
    flight = max(cycle, key=lambda r: r["clearance"])
    require(flight["clearance"] > 0 and not flight["planted"], "no flight above ground")
    return dict(animal=animal, lead_left=lead_left, key_count=len(frames),
                period_frames=period, period_s=period/60, withers_m=round(h, 6),
                min_ground_m=floor, max_slip_m=drift, feet=feet, cycle=cycle,
                flights=flights(cycle), comparison=compare(animal, cycle),
                reach=reach, tuck=tuck, max_crossover=cross, max_arch=arch, max_clearance=flight)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("animal", choices=REFERENCES)
    parser.add_argument("path", type=Path)
    parser.add_argument("--lead-left", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    try:
        audit = measure(args.path, args.animal, args.lead_left)
    except (AssertionError, KeyError, ValueError, IndexError, OSError, struct.error) as error:
        detail = str(error) or "Invalid Footfall GLB"
        parser.exit(1, f"{args.path} failed the run check. {detail}\n")
    if args.json:
        print(json.dumps(audit, indent=2, allow_nan=False))
    else:
        print(f"{args.animal}  {audit['key_count']} keys  {audit['period_frames']} keys/stride"
              f"  H {audit['withers_m']:.4f} m  slip {audit['max_slip_m']*1e6:.2f} µm")
        for foot, item in audit["feet"].items():
            print(f"{foot}  " + "  ".join(
                f"{name} f{item[name]['key']} ({item[name]['delta_keys']:+.2f} vs reference)"
                for name in ("land", "lift")) +
                f"  duty {item['duty']:.1%} vs {item['source_duty']:.1%}")
        for flight in audit["flights"]:
            unit = "key" if flight["keys"] == 1 else "keys"
            print(f"{flight['kind']} flight from f{flight['first_key']} for {flight['keys']} {unit}")
        for row in audit["comparison"]:
            print(f"source f{row['source_frame']} vs key {row['key']}  {row['field']}/H"
                  f"  {row['source_h']:.3f} vs {row['skin_h']:.3f}  Δ {row['delta_h']:+.3f}")
        print("key   span/H   cross/H   arch/H   clear/H   planted")
        for row in audit["cycle"]:
            print(f"{row['key']:3d} {row['span']:8.3f} {row['crossover']:9.3f}"
                  f" {row['arch']:8.3f} {row['clearance']:9.3f}   {' '.join(row['planted'])}")
