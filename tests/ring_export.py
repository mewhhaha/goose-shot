"""Reproject the authored pivot and check the circle without Goose code."""
import json
import math
from pathlib import Path

from png_reader import read_png


def dot(a, b):
    return sum(x*y for x, y in zip(a, b))


def check(name, n):
    path = Path("build", name + ".json")
    doc = json.loads(path.read_text())
    assert doc["kind"] == "ring" and doc["version"] == 1
    assert doc["lighting"] == ("fixed" if n == 1 else "albedo")
    assert doc["origin"] == "top-left" and doc["alpha"] == "straight"
    assert doc["pivot"] == [3, .25, -2] and math.dist(doc["up"], [0, 1, 0]) < 1e-5
    rows = read_png(path.parent / doc["image"])
    assert doc["size"] == [len(rows[0])//4, len(rows)]
    assert len(doc["views"]) == n and doc["step_degrees"] == 360/n
    masks = []
    for i, record in enumerate(doc["views"]):
        angle = 15 + i*360/n
        assert record["angle_degrees"] == angle
        assert record["range_degrees"] == [angle-180/n, angle+180/n]
        a = math.radians(angle)
        assert math.dist(record["direction"], [math.sin(a), 0, math.cos(a)]) < 1e-5
        assert math.dist(record["forward"], [-math.sin(a), 0, -math.cos(a)]) < 1e-5
        x, y, w, h = record["rect"]
        assert w == h == 96
        assert (x, y) == (2+100*(i%4), 2+100*(i//4))
        delta = [p-e for p, e in zip(doc["pivot"], record["eye"])]
        root = [w*(.5+dot(delta, record["right"])/doc["span"]),
                h*(.5-dot(delta, record["up"])/doc["span"])]
        assert math.dist(root, doc["pivot_px"]) < 1e-4
        mask = [row[4*x+3:4*(x+w):4] for row in rows[y:y+h]]
        assert not any(mask[0]+mask[-1]) and all(row[0] == row[-1] == 0 for row in mask)
        # The subject leans away from its pivot. The visible root itself
        # must nevertheless be located at the recorded anchor.
        cx, cy = map(round, root)
        assert any(max(row[cx-2:cx+2]) for row in mask[cy-2:cy+1])
        masks.append(b"".join(mask))
    assert len(set(masks)) == n
    return doc, masks


if __name__ == "__main__":
    card, single = check("card", 1)
    ring, views = check("ring", 8)
    assert card["span"] == ring["span"] and card["pivot_px"] == ring["pivot_px"]
    assert single[0] == views[0]
    print("single and rotating billboard export checks passed")
