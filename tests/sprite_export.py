"""Decode atlas cells against loose RGBA frames with no renderer helpers."""
import json
import math
from pathlib import Path
import tempfile

from cli import run
from png_reader import read_png


def check(tmp):
    film = "examples/game/pickup"
    tmp.mkdir(exist_ok=True)
    atlas = tmp / 'blue "shard".png'
    loose = tmp / "loose"
    loose.mkdir()
    selected = [0, 1, 3, 5, 7, 9, 11]
    selection = ("--at", ",".join(f"f{i}" for i in selected))
    args = ("--columns", "3", "--padding", "2", "--extrude", "2", "--pivot", "48,68")
    run(*selection, "--atlas", atlas, *args, film=film)
    run(*selection, "--transparent", "--stills", loose, film=film)
    doc = json.loads(atlas.with_suffix(".json").read_text())
    assert doc["version"] == 1 and doc["image"] == atlas.name
    assert doc["size"] == [312, 288] and doc["source_size"] == [96, 88]
    assert doc["alpha"] == "straight" and doc["color_space"] == "srgb"
    assert doc["origin"] == "top-left" and doc["pivot"] == [48, 68] and doc["fps"] == 12
    assert doc["padding"] == doc["extrude"] == 2 and doc["columns"] == doc["rows"] == 3
    assert [f["source"] for f in doc["frames"]] == selected
    assert [f["ticks"] for f in doc["frames"]] == [1, 2, 2, 2, 2, 2, 1]
    assert math.isclose(sum(f["seconds"] for f in doc["frames"]), 1)
    sheet = read_png(atlas)
    assert len(sheet) == 288 and len(sheet[0]) == 312*4
    for i, record in enumerate(doc["frames"]):
        x, y, w, h = record["rect"]
        assert (x, y, w, h) == (104*(i%3)+4, 96*(i//3)+4, 96, 88)
        frame = read_png(loose / f'f{record["source"]:06d}.png')
        assert [row[4*x:4*(x+w)] for row in sheet[y:y+h]] == frame
        assert (not any(b"".join(frame))) == (record["source"] == 5)
    assert not any(b"".join(row[104*4:] for row in sheet[192:]))

    # Integer range and post-crop coordinates use a shared, cropped pivot.
    run("--range", "1:3", "--crop", "13,12,65,41", "--atlas", atlas, "--columns", "1", film=film)
    cropped = json.loads(atlas.with_suffix(".json").read_text())
    assert cropped["source_size"] == [65, 41] and cropped["pivot"] == [32.5, 20.5]
    assert [f["source"] for f in cropped["frames"]] == [1, 2, 3]
    assert [f["ticks"] for f in cropped["frames"]] == [1, 1, 1]
    cells = read_png(atlas)
    assert [row[8:8+65*4] for row in cells[2:43]] == [
        row[13*4:78*4] for row in read_png(loose / "f000001.png")[12:53]]
    before = (atlas.read_bytes(), atlas.with_suffix(".json").read_bytes())
    for bad in [("--atlas-limit", "95"), ("--columns", "8192"), ("--columns", "0"),
                ("--pivot", "96.5,90"), ("--extrude", "-1"), ("--padding", "8192"),
                ("--still", tmp / "x.png"), ("--stills", loose), ("--resume",), ("--pipe",)]:
        run("--atlas", atlas, *bad, film=film, ok=False)
        assert before == (atlas.read_bytes(), atlas.with_suffix(".json").read_bytes())
    run("--atlas", tmp / "invalid.ppm", film=film, ok=False)
    run("--columns", "2", "--still", atlas, film=film, ok=False)
    run("--atlas", tmp / "untouched.png", "--size", "8192x1024", film=film, ok=False)
    assert not list(tmp.glob("untouched.*"))
    blocked = tmp / "blocked.png"
    blocked.write_bytes(before[0])
    blocked.with_suffix(".json").mkdir()
    assert not run("--atlas", blocked, "--at", "f0", film=film, ok=False)
    assert blocked.read_bytes() == before[0]


def edges():
    # Clamp-to-edge at the base mip. A bilinear tap at either UV boundary
    # spans the edge texel and its matching extrusion, never the next cell.
    path = Path("build/edge-atlas.png")
    rows = read_png(path)
    doc = json.loads(path.with_suffix(".json").read_text())
    assert doc["color_space"] == "linear"
    for record in doc["frames"]:
        x, y, w, h = record["rect"]
        for py in range(y-2, y+h+2):
            for px in range(x-2, x+w+2):
                u, v = min(x+w-1, max(x, px)), min(y+h-1, max(y, py))
                assert rows[py][4*px:4*px+4] == rows[v][4*u:4*u+4]


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory))
    edges()
    print("sprite atlas and sparse playback tests passed")
