"""Decode the three atlases and reconstruct every hit on a known prop."""
import json
import math
from pathlib import Path

from png_reader import read_png


# Center and half extent in coordinates relative to the authored pivot.
BOXES = {
    (255, 255, 255): ((0, 0, 0), (.5, .5, .5)),
    (255, 0, 0): ((.81, 0, 0), (.31, .125, .125)),
    (0, 255, 0): ((0, .74, 0), (.15, .24, .15)),
    (0, 0, 255): ((0, 0, .65), (.175, .175, .15)),
    (255, 255, 0): ((0, -.60, 0), (.10, .10, .10)),
}


def check(name, hemi):
    root = Path("build")
    doc = json.loads((root / (name + ".json")).read_text())
    assert doc["kind"] == "octahedral" and doc["version"] == 1
    assert doc["hemisphere"] == hemi and doc["grid"] == 5
    assert doc["normal_encoding"] == "object-xyz-unorm8" and doc["depth_encoding"] == "axial-rg16be"
    assert doc["depth_units"] == "scene" and doc["lighting"] == "albedo"
    assert doc["up"] == [0, 1, 0] and doc["pivot"] == [2, -1, 3]
    assert math.dist(doc["bounds"], [-0.70,0.98,math.hypot(1.12,0.125)]) < 1e-5
    assert doc["size"] == [345, 345] and doc["texture_bytes"] == 345*345*12
    images = [read_png(root / doc[channel]) for channel in ("image", "normal", "depth")]
    assert all(len(rows) == 345 and len(rows[0]) == 345*4 for rows in images)
    assert all([r[3::4] for r in rows] == [r[3::4] for r in images[0]] for rows in images)
    assert doc["pivot_px"] == [32.5, 32.5]
    assert len(doc["views"]) == 25
    low, high = doc["depth_min"], doc["depth_max"]
    error = 0
    hits = 0
    seen = set()
    for i, view in enumerate(doc["views"]):
        x0, y0, w, h = view["rect"]
        assert [x0, y0, w, h] == [2+(i%5)*69, 2+(i//5)*69, 65, 65]
        a, b = (i%5)/2-1, (i//5)/2-1
        if hemi:
            x, z = (a-b)/2, (a+b)/2
            direction = x, 1-abs(x)-abs(z), z
        else:
            y = 1-abs(a)-abs(b)
            direction = (math.copysign(1-abs(b), a), y, math.copysign(1-abs(a), b)) if y < 0 else (a, y, b)
        assert math.dist(view["direction"], [v / math.hypot(*direction) for v in direction]) < 1e-5
        if abs(direction[1]) == 1:
            assert math.dist(view["right"], [1, 0, 0]) < 1e-5
        for y in range(h):
            for x in range(w):
                j = 4*(x0+x)
                color, normal, depth = [rows[y0+y][j:j+4] for rows in images]
                if not color[3]:
                    assert color == normal == depth == bytes(4)
                    continue
                assert color[3] == 255 and depth[2] == 0
                assert 0 < x < w-1 and 0 < y < h-1
                hits += 1
                rgb = tuple(color[:3])
                seen.add(rgb)
                center, half = BOXES[rgb]
                axial = low + (depth[0]*256+depth[1])*(high-low)/65535
                u, v = ((x+.5)/w-.5)*doc["span"], (.5-(y+.5)/h)*doc["span"]
                p = [view["eye"][k] + u*view["right"][k] + v*view["up"][k] + axial*view["forward"][k]
                     - doc["pivot"][k] - center[k] for k in range(3)]
                n = [q/127.5-1 for q in normal[:3]]
                axis = max(range(3), key=lambda k: abs(n[k]))
                expected = [0, 0, 0]
                expected[axis] = math.copysign(1, p[axis])
                assert math.dist(n, expected) < .006
                # A point belongs to its decoded face and lies inside the
                # other two slabs. No Goose projection helper is used.
                error = max(error, abs(abs(p[axis])-half[axis]), max(abs(q)-r for q, r in zip(p, half)))
    assert hits > 10000 and seen == set(BOXES)
    assert error < .00005, error
    print(f"{name} reconstructed {hits} samples, maximum face error {error:.8f}")


if __name__ == "__main__":
    check("oct", False)
    check("hemi", True)
