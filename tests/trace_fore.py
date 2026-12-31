"""Reproduce the numeric cat-9 measurements from a locally obtained LaSOT img/ folder.

Run python3 trace_fore.py /path/to/cat-9/img > fixtures/cat9-fore.csv
Only this optional measurement step needs Pillow. No image output.
"""
import argparse
import csv
from pathlib import Path
import statistics
import sys

from PIL import Image


# Hand-selected visible stations and seeds within the white coat. Relative
# to the withers in cat9.csv. A scan runs outwards to the first grass edge.
# The origin is a surface landmark, not an estimate of the shoulder joint.
REACH = [("front", 35, 29), ("front", 40, 29),
         ("bridge", 30, None), ("bridge", 36, None),
         ("arm", 36, 46), ("arm", 60, 51)]
LOAD = [("front", 40, 15), ("front", 45, 11), ("front", 50, 0),
        ("back", 50, -12), ("back", 55, -12), ("back", 60, -12)]
FOLD = [("front", 40, 7), ("front", 45, 7), ("front", 50, 7),
        ("breast", 0, 40), ("breast", 12, 40)]
STATIONS = {
    1649: ("reach", REACH + [("belly", -18, 46)]),
    1654: ("reach", REACH + [("belly", -18, 46)]),
    1660: ("reach", REACH),
    1597: ("load", LOAD + [("belly", -30, 37)]),
    1676: ("load", LOAD + [("belly", -30, 37)]),
    1625: ("fold", FOLD),
    1629: ("fold", FOLD),
}


def trace(photo, x, y, field, station, seed, threshold):
    def white(i):
        if field in ("front", "back"):
            return min(photo.getpixel((x+i, y+station)))
        return min(photo.getpixel((x+station, y+i)))

    if field == "bridge":
        # Restrict to a strip below the harness and above the arm edge.
        assert all(white(i) >= threshold for i in range(25, 51))
        return 0
    direction = -1 if field == "back" else 1
    assert white(seed) >= threshold, (field, station, seed, threshold, white(seed))
    i = seed
    while white(i+direction) >= threshold:
        i += direction
    return i + direction * (white(i)-threshold)/(white(i)-white(i+direction))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("images", type=Path)
    args = parser.parse_args()
    with Path(__file__).with_name("fixtures").joinpath("cat9.csv").open() as f:
        marks = {int(r["image"]): r for r in csv.DictReader(f)}
    assert statistics.median(int(r["loaded_height"]) for r in marks.values() if r["loaded_height"]) == 87
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(("image", "stage", "field", "station_px", "observed_px"))
    changes = []
    for image, (stage, picks) in STATIONS.items():
        mark = marks[image]
        x, y = int(mark["withers_x"]), int(mark["withers_y"])
        with Image.open(args.images / f"{image:08d}.jpg") as photo:
            assert photo.size == (480, 360)
            for field, station, seed in picks:
                low, middle, high = [trace(photo, x, y, field, station, seed, t) for t in (105, 125, 145)]
                changes.append(abs(low-high))
                out.writerow((image, stage, field, station, round(middle)))
    print(f"Maximum threshold sensitivity (105 to 145) {max(changes):.2f} px", file=sys.stderr)


if __name__ == "__main__":
    main()
