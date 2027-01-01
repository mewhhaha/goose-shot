"""Compare a left-lead cat GLB with the side view of Milla in Galloping cat.

Carlo Biancardi, https://www.youtube.com/watch?v=XAJW-fq5qQs (CC BY).
Zero-based images at 640 x 480. Blank pairs are hidden or out of frame.
"""
import csv
import math
from pathlib import Path
from statistics import mean

from run_export import FEET, component, decode, require, toe_tip


def track(path):
    """Project the same toe vertices and joints through one complete stride."""
    h, paws, _, poses = decode(path)
    toes = {foot: toe_tip(points, h) for foot, points in zip(FEET, paws.values())}
    cycle = []
    for _ in range(19):
        palette, joints = next(poses)
        row = {name: (p[2], p[1]) for name, p in joints.items()}
        for name, points in toes.items():
            row[name] = tuple(mean(sum(w*component(palette[j], p, i) for j, w in ws)
                                   for p, ws in points) for i in (8, 4))
        cycle.append(row)
    stride = cycle[-1]["Pelvis"][0] - cycle[0]["Pelvis"][0]
    for k, row in enumerate(cycle):
        yield {name: ((x-stride*k/18)/h, y/h) for name, (x, y) in row.items()}


def compare(path):
    cycle = list(track(path))
    with Path(__file__).with_name("fixtures").joinpath("milla.csv").open(newline="") as src:
        samples = list(csv.DictReader(src))
    require(len({s["image"] for s in samples}) == 26, "expected 26 exposures")
    rows = []
    for s in samples:
        image = int(s["image"])
        k, t = divmod((image-114) % 68 * 18/68, 1)
        a, b = cycle[int(k):int(k)+2]
        # One camera fit for all frames. The nearer (right) feet project
        # lower on the floor, which also slopes slightly across the image.
        center = 136 + (image-114)*5.75
        for name in (*FEET, "CarpusL", "CarpusR", "HockL", "HockR"):
            if not s[name+"_x"]:
                continue
            x, y = int(s[name+"_x"]), int(s[name+"_y"])
            floor = 295 + .014*x
            if name in ("ForeR", "CarpusR"):
                floor = 300 + .021*x
            if name in ("HindR", "HockR"):
                floor = 301 + .026*x
            u, v = (p+(q-p)*t for p, q in zip(a[name], b[name]))
            dx, dy = center+100*u-x, floor-100*v-y
            rows.append(dict(image=image, name=name, x=x, y=y, dx=dx, dy=dy, distance=math.hypot(dx, dy)))
    return rows


def angles(rows):
    """Measure direction only when both the toe and its wrist or hock are visible."""
    points = {(r["image"], r["name"]): r for r in rows}
    for foot, joint in zip(FEET, ("CarpusL", "CarpusR", "HockL", "HockR")):
        errors = []
        for (frame, name), toe in points.items():
            if name != foot or (frame, joint) not in points:
                continue
            root = points[frame, joint]
            x, y = toe["x"]-root["x"], toe["y"]-root["y"]
            model = math.atan2(y+toe["dy"]-root["dy"], x+toe["dx"]-root["dx"])
            errors.append(abs(math.degrees(math.remainder(model-math.atan2(y, x), math.tau))))
        yield foot, len(errors), mean(errors), max(errors)


def verify(path):
    rows = compare(path)
    require(len(rows) == 189, "expected 189 visible toe, wrist and hock marks")
    error = mean(r["distance"] for r in rows)
    print(f"Milla, {len(rows)} marks on 26 frames, mean error {error:.2f} px")
    require(error < 9, f"cat stride differs from the film by {error:.2f} px")
    for foot, count, avg, peak in angles(rows):
        limit = 19 if foot.startswith("Fore") else 8
        require(count >= 18 and avg < limit, f"{foot} direction off by {avg:.2f} degrees")
    for joint in sorted({r["name"] for r in rows}):
        samples = [r for r in rows if r["name"] == joint]
        worst = max(samples, key=lambda r: r["distance"])
        require(worst["distance"] < 35, f"cat limb off course at {worst}")
        require(mean(r["distance"] for r in samples) < 12, f"{joint} drifts from Milla")


if __name__ == "__main__":
    import sys
    for path in sys.argv[1:]:
        data = compare(Path(path))
        print(path, len(data), mean(r["distance"] for r in data))
        for foot, count, avg, peak in angles(data):
            print(f"{foot} direction, {count} observations, mean {avg:.2f}°, worst {peak:.2f}°")
        for joint in sorted({r["name"] for r in data}):
            group = [r for r in data if r["name"] == joint]
            print(joint, len(group), *(round(mean(r[k] for r in group), 2) for k in ("distance", "dx", "dy")),
                  "worst", max(group, key=lambda r: r["distance"])["image"],
                  round(max(r["distance"] for r in group), 2))
