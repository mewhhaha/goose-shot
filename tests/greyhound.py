"""Compare a Footfall dog gallop with 16 tail positions in the greyhound recording."""
import argparse
import csv
import json
from pathlib import Path
import statistics
import struct

from run_export import REFERENCES, measure, require


def compare(report):
    require(report["animal"] == "dog" and not report["lead_left"],
            "expected the right-lead dog gallop")
    size, origin, period, _ = REFERENCES["dog"]
    require(report["period_frames"] == period and len(report["cycle"]) == period,
            "unexpected dog stride length")
    fixture = Path(__file__).with_name("fixtures") / "greyhound-tail.csv"
    with fixture.open(newline="") as src:
        samples = [{key: int(n) if n else None for key, n in row.items()}
                   for row in csv.DictReader(src)]
    require(len(samples) == len({s["image"] for s in samples}) == 16,
            "expected 16 distinct greyhound images")
    # One loaded forefoot gives the scale for this entire camera pass.
    h, = [s["ground_y"] - s["withers_y"] for s in samples if s["ground_y"] is not None]
    require(h == 306, "unexpected greyhound shoulder calibration")

    rows = []
    for s in samples:
        key = round((s["image"] - origin) % size * period / size) % period
        skin = report["cycle"][key]["tail_lift"]
        # Image Y points down, so a tip above the root gives a positive lift.
        target = (s["root_y"] - s["tip_y"]) / h
        rows.append(dict(image=s["image"], key=key, field="tail_lift",
                         source_h=round(target, 4), skin_h=skin, delta_h=round(skin-target, 4)))
    return rows


def summary(rows):
    errors = [abs(row["delta_h"]) for row in rows]
    yield "tail_lift", len(errors), statistics.mean(errors), max(errors)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glb", type=Path, help="Four-second right-lead dog gallop at 60 Hz")
    parser.add_argument("--json", action="store_true", help="List observations and matches as JSON")
    args = parser.parse_args()
    try:
        rows = compare(measure(args.glb, "dog"))
    except (AssertionError, KeyError, ValueError, IndexError, OSError, struct.error) as error:
        parser.exit(1, f"{args.glb} failed the run check. {str(error) or 'Invalid Footfall GLB'}\n")
    if args.json:
        print(json.dumps(rows, indent=2, allow_nan=False))
    else:
        print("image  key   source/H    skin/H       Δ/H")
        for r in rows:
            print(f"{r['image']:5d} {r['key']:4d} {r['source_h']:+10.4f}"
                  f" {r['skin_h']:+9.4f} {r['delta_h']:+9.4f}")
        for field, count, mean, largest in summary(rows):
            print(f"{field} at {count} images    mean |Δ| {mean:.4f} H    max |Δ| {largest:.4f} H")
