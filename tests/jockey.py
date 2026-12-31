"""Measure a 60 Hz Footfall horse gallop against the UVG Jockey annotations."""
import argparse
import csv
import json
import math
from pathlib import Path
import statistics
import struct

from run_export import FEET, component, decode, measure, require


def angles(path, lead_left):
    height, paws, _, poses = decode(path)
    require(abs(height-1.4) < 1e-5, "expected the default horse")
    # Use the centre of the skinned hoof wall below the coronet. The
    # pivot lies above the wall and gives a different projected angle.
    walls = [[(p, ws) for p, ws in points if p[1] < .064*height] for points in paws.values()]
    require(all(walls), "missing hoof walls")
    roles = ("fore1", "fore2", "hind1", "hind2")
    result = []
    for _ in range(28):
        palette, joints = next(poses)
        # Bind rotations of the trunk and head are identity. Rotate +Z
        # to follow pitch independently of the shape of the muzzle.
        head = palette[list(joints).index("Head")]
        row = {"head": math.degrees(math.atan2(-head[6], head[10]))}
        for slot, foot in enumerate(FEET):
            ankle = ("Carpus" if slot < 2 else "Hock") + foot[-1]
            _, y, z = joints[ankle]
            wall = walls[slot]
            hy, hz = (sum(w*component(palette[b], p, axis) for p, ws in wall for b, w in ws)
                      / len(wall) for axis in (4, 8))
            row[roles[slot ^ int(lead_left)]] = math.degrees(math.atan2(hz-z, y-hy))
        result.append(row)
    return result


def compare(path, lead_left=False):
    cycle = angles(path, lead_left)
    rows = []
    with Path(__file__).with_name("fixtures").joinpath("jockey.csv").open(newline="") as src:
        for s in csv.DictReader(src):
            image, start, end = (int(s[k]) for k in ("image", "start", "end"))
            role = s["role"]
            key = 27*(image-start)/(end-start)
            k = math.floor(key)
            a, b = cycle[k][role], cycle[k+1][role]
            rig = a+(key-k)*(b-a)
            # Camera looks at a leftward run. A positive angle points
            # forward for a hoof or downward for the muzzle.
            dx = int(s["x0"])-int(s["x1"])
            dy = int(s["y1"])-int(s["y0"])
            angle = math.atan2(dy, dx) if role == "head" else math.atan2(dx, dy)
            rows.append(dict(image=image, start=start, key=round(key, 3), role=role,
                             stage=s["stage"], source_deg=math.degrees(angle), rig_deg=rig))

    # Subtract each stride's mean to compare nods despite the fixed
    # offset between the facial ridge and the head joint's forward axis.
    for start in {r["start"] for r in rows if r["role"] == "head"}:
        group = [r for r in rows if r["start"] == start and r["role"] == "head"]
        for field in ("source_deg", "rig_deg"):
            center = statistics.mean(r[field] for r in group)
            for r in group:
                r[field] -= center
    for r in rows:
        r["delta_deg"] = round(r["rig_deg"]-r["source_deg"], 3)
        for field in ("source_deg", "rig_deg"):
            r[field] = round(r[field], 3)
    return rows


def summary(rows):
    for stage in ("fold", "unfold", "reach", "hock", "support", "nod"):
        errors = [abs(r["delta_deg"]) for r in rows if r["stage"] == stage]
        yield stage, len(errors), statistics.mean(errors), max(errors)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glb", type=Path)
    parser.add_argument("--lead-left", action="store_true", help="Use the left-lead take")
    parser.add_argument("--json", action="store_true", help="Print all source and model angles")
    args = parser.parse_args()
    try:
        measure(args.glb, "horse", lead_left=args.lead_left)
        observations = compare(args.glb, args.lead_left)
    except (AssertionError, KeyError, ValueError, IndexError, OSError, struct.error) as error:
        parser.exit(1, f"{args.glb} failed the Jockey comparison. {error}\n")
    if args.json:
        print(json.dumps(observations, indent=2, allow_nan=False))
    else:
        print("stage     samples   mean |Δ|°    max |Δ|°")
        for stage, count, mean, largest in summary(observations):
            print(f"{stage:9s}{count:7d}  {mean:10.2f}  {largest:10.2f}")
