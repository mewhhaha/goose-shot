"""Compare the exported cat with the recorded side views in fixtures/cat9.csv."""
import argparse
import csv
import json
import math
from functools import lru_cache
from pathlib import Path
import statistics

from run_export import measure


# Separate footage from the primary Milla recording. In cat-9 the
# left hind paw touches down in image 1638 of a 79-image stride.
ORIGIN = 1638
PERIOD = 79


@lru_cache(None)
def earlier_stride():
    source = Path(__file__).resolve().parents[1] / "docs/site/footfall-reference.json"
    return next(r["second"] for r in json.loads(source.read_text()) if r["animal"] == "cat")


def limb_key(report, image, foot):
    """Compare anatomy at the same point in support or swing on two different cats."""
    other = earlier_stride()
    if image <= other["end"]:
        period = other["end"] - other["start"]
        start, end = other["feet"][foot]
    else:
        period = PERIOD
        start, end = {"ForeR": (1590, 1610), "ForeL": (1607, 1626), "HindR": (1649, 1669)}[foot]
    elapsed = (image-start) % period
    stance = end-start
    keys = report["period_frames"]
    land = report["feet"][foot]["land"]["key"]
    lift = report["feet"][foot]["lift"]["key"]
    if elapsed < stance:
        return land + (lift-land)*elapsed/stance
    return (lift + (keys+land-lift)*(elapsed-stance)/(period-stance)) % keys


def compare(report):
    with Path(__file__).with_name("fixtures").joinpath("cat9.csv").open(newline="") as src:
        samples = [{key: int(n) if n else None for key, n in row.items()} for row in csv.DictReader(src)]
    heights = [s["loaded_height"] for s in samples if s["loaded_height"]]
    h = statistics.median(heights)
    assert h == 87 and len(heights) == 11
    other = earlier_stride()
    rows = []
    for s in samples:
        image = s["image"]
        if image <= other["end"]:
            phase = (image - other["start"]) / (other["end"] - other["start"]) + other["clock_phase"]
        else:
            phase = (image - ORIGIN) / PERIOD
        keys = report["period_frames"]
        pose = report["cycle"][round(phase*keys) % keys]
        target = dict(tail_drop=(s["tip_y"]-s["rump_y"])/h, tail_reach=(s["rump_x"]-s["tip_x"])/h)
        if s["withers_x"] is not None:
            width = s["withers_x"] - s["rump_x"]
            length = math.hypot(width, s["withers_y"]-s["rump_y"])
            rise = .5*(s["withers_y"]+s["rump_y"]) - s["mid_y"]
            target.update(arch=rise*width/length/h, span=(s["toe_right"]-s["toe_left"])/h,
                          rump_rise=(s["withers_y"]-s["rump_y"])/h)
        for field, value in target.items():
            rows.append(dict(image=image, key=pose["key"], field=field, source_h=round(value, 4),
                             skin_h=pose[field], delta_h=round(pose[field]-value, 4)))
    return rows


def summary(rows):
    for field in ("tail_drop", "tail_reach", "arch", "span", "rump_rise"):
        errors = [abs(row["delta_h"]) for row in rows if row["field"] == field]
        yield field, len(errors), statistics.mean(errors), max(errors)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glb", type=Path, help="Four-second left-lead cat gallop at 60 Hz")
    parser.add_argument("--json", action="store_true", help="Report every observation and matching key")
    args = parser.parse_args()
    rows = compare(measure(args.glb, "cat", lead_left=True))
    if args.json:
        print(json.dumps(rows, indent=2))
    else:
        print("field       images    mean |Δ| H   max |Δ| H")
        for field, count, mean, largest in summary(rows):
            print(f"{field:12s}{count:5d}   {mean:10.4f}  {largest:10.4f}")
