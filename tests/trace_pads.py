"""Reproduce the distal toe-pad observations in cat9-legs.csv using local LaSOT JPEGs.

python3 trace_pads.py tests/fixtures/cat9-legs.csv /path/to/cat-9/img > rebuilt.csv
This measurement step needs Pillow. The regression test itself is offline and stdlib only.
"""
import argparse
import csv
import math
from pathlib import Path
import statistics
import sys

from PIL import Image


def measure(image, x, y, threshold):
    """Scan 3–5 and 9–11 px behind the forward paw edge, averaging the white fur midpoint."""
    def value(i, j):
        return min(image.getpixel((i, j)))

    # Find the far edge of the bright island containing the marked toe.
    # A horizontal hand pick can sit several pixels inside a fuzzy tip.
    tips = []
    for row in range(y-3, y+4):
        if value(x, row) < threshold:
            continue
        i = x
        while value(i+1, row) >= threshold:
            i += 1
        tips.append(i + (value(i, row)-threshold)/(value(i, row)-value(i+1, row)))
    edge = max(tips)
    if edge > x+6:
        raise ValueError(f"unresolved toe at ({x}, {y})")

    def midpoint(dx):
        i = int(edge-dx)
        u = edge-dx-i

        def white(j):
            return value(i, j)*(1-u) + value(i+1, j)*u

        def crossing(direction):
            j = y
            while white(j+direction) >= threshold:
                j += direction
            return j + direction*(white(j)-threshold)/(white(j)-white(j+direction))

        if white(y) < threshold:
            raise ValueError(f"unresolved paw at ({x}, {y})")
        hi, lo = crossing(-1), crossing(1)
        if lo-hi > 16:
            raise ValueError(f"shaft overlap at ({x}, {y})")
        return (hi+lo)/2, lo-hi

    front = [midpoint(i) for i in (3, 4, 5)]
    rear = [midpoint(i) for i in (9, 10, 11)]
    return (statistics.mean(y for y, _ in front), statistics.mean(y for y, _ in rear),
            statistics.mean(span for _, span in rear))


def rebuild(source, root):
    rows = list(csv.DictReader(source))
    columns = list(rows[0])
    for key in ("pad_front_y", "pad_rear_y", "pad_rear_span_px"):
        if key not in columns:
            columns.append(key)
    out = csv.DictWriter(sys.stdout, fieldnames=columns, lineterminator="\n")
    out.writeheader()
    for r in rows:
        number = int(r["image"])
        fore = r["leg"] == "ForeL" and r["stage"] == "support"
        hind = r["leg"] == "HindR" and r["stage"] == "land"
        if fore or hind:
            if fore:
                # These are clear footprints without a resolved wrist. Keep
                # only the visible endpoint and the outline of the foot.
                r["visibility"] = "pad_only"
                for name in ("shaft_x", "shaft_y", "ankle_x", "ankle_y"):
                    r[name] = ""
            x, y = int(r["toe_x"]), int(r["toe_y"])
            with Image.open(root/f"{number:08d}.jpg") as image:
                assert image.size == (480, 360)
                readings = [measure(image, x, y, t) for t in (105, 125, 145)]
            front, rear, span = readings[1]
            r["pad_front_y"], r["pad_rear_y"] = f"{front:.2f}", f"{rear:.2f}"
            r["pad_rear_span_px"] = f"{span:.2f}"
            pitch = [round(math.degrees(math.atan2(f-b, 6)), 1) for f, b, _ in readings]
            print(number, r["leg"], "pitch at thresholds 105, 125, 145", pitch, file=sys.stderr)
        out.writerow(r)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("fixture", type=argparse.FileType("r"))
    parser.add_argument("images", type=Path)
    args = parser.parse_args()
    rebuild(args.fixture, args.images)
