"""Compare the exported left-lead cat to two historical side-view series.

Group by the visible order of motion rather than assigning a video frame
rate to a plate. The intervals are spans of hand picks on the coat, not
calibrated limits on bone motion. H is each sequence's own loaded withers.
"""

import argparse
import csv
import json
import math
from pathlib import Path
import statistics

from run_export import FEET, component, decode, measure, require


def pitch(down, forward):
    return round(math.degrees(math.atan2(down, forward)))


def observations():
    rows = []
    with Path(__file__).with_name("fixtures").joinpath("cat-hock.csv").open(newline="") as src:
        for s in csv.DictReader(src):
            h, floor, x, y = (int(s[n]) for n in ("withers_px", "floor_y", "hock_x", "hock_y"))
            row = dict(plate=int(s["plate"]), exposure=int(s["exposure"]), stage=s["stage"],
                       height_h=round((floor-y)/h, 2))
            if s["paw_base_x"]:
                dx, dy = int(s["paw_base_x"])-x, int(s["paw_base_y"])-y
                row.update(base_pitch=pitch(dy, dx), base_length_h=round(math.hypot(dx, dy)/h, 2))
            if s["toe_x"]:
                row["toe_pitch"] = pitch(int(s["toe_y"])-y, int(s["toe_x"])-x)
            rows.append(row)
    return rows


def compare(path, report=None):
    if report is None:
        report = measure(path, "cat", lead_left=True)
    require(report["animal"] == "cat" and report["lead_left"], "expected the left-lead cat")
    cycle = report["cycle"]
    on = ["HindR" in row["planted"] for row in cycle]
    starts = [k for k in range(len(on)) if on[k] and not on[k-1]]
    require(len(starts) == 1 and sum(on) >= 3, "expected one HindR support interval")
    h = report["withers_m"]
    nominal, paws, _, poses = decode(path)
    keys = [next(poses) for _ in cycle]
    foot = list(paws.values())[FEET.index("HindR")]
    tip = max(p[2] for p, _ in foot)
    toes = [(p, ws) for p, ws in foot if p[2] >= tip-.02*nominal]

    rows = []
    for i in range(-1, sum(on)):
        k = (starts[0]+i) % len(on)
        u = i/(sum(on)-1)
        stage = "approach" if i < 0 else "load" if u < .375 else "rise" if u <= .625 else "push"
        palette, joints = keys[k]
        _, y, z = joints["HockR"]
        _, base_y, base_z = joints["HindR"]

        def toe(axis):
            return statistics.mean(sum(w*component(palette[j], p, axis) for j, w in ws) for p, ws in toes)

        rows.append(dict(key=k, stage=stage, height_h=round(y/h, 2),
                         base_length_h=round(math.hypot(base_y-y, base_z-z)/h, 2),
                         base_pitch=pitch(y-base_y, base_z-z), toe_pitch=pitch(y-toe(4), toe(8)-z)))
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glb", type=Path, help="Four-second left-lead cat gallop at 60 Hz")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    source, model = observations(), compare(args.glb)
    if args.json:
        print(json.dumps(dict(source=source, glb=model), indent=2, allow_nan=False))
    else:
        print("stage     key    plate hock H   GLB hock H    to paw base°    to toe°")
        for r in model:
            heights = [s["height_h"] for s in source if s["stage"] == r["stage"]]
            print(f'{r["stage"]:10s}{r["key"]:3d}     {min(heights):.2f}–{max(heights):.2f}'
                  f'       {r["height_h"]:.2f} {r["base_pitch"]:15d} {r["toe_pitch"]:10d}')
