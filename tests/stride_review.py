"""Exercise the offline comparison without any reference media."""
import base64
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path("scripts").resolve()))
from review_gallop import alignment, document, source_images
from run_export import REFERENCES


def plans():
    records = json.loads(Path("docs/site/footfall-reference.json").read_text())
    for record in records:
        name = record["animal"]
        period, origin, length, _ = REFERENCES[name]
        plan = alignment(record)
        assert plan["length"] == length and plan["period"] == period
        assert plan["keys"][origin - plan["first"]] == 0
        for image, k in enumerate(plan["keys"], plan["first"]):
            # Compare in integer units. Images 131 and 165 of Milla are
            # exactly halfway between keys.
            offset = (image-origin)*length - k*period
            assert 2*abs(math.remainder(offset, length*period)) <= period
        if name != "horse":
            for pair in record["comparison"]:
                assert plan["keys"][pair["source_frame"] - plan["first"]] == pair["key"]
        else:
            assert plan["keys"][447 - plan["first"]] == 23
        other = alignment(record, True)
        # The second cat is from a different video, LaSOT cat-9.
        if name == "cat":
            assert plan["first"] == 114 and other["first"] == 1494
        else:
            assert other["last"] < plan["first"]
        assert other["keys"][0] == other["keys"][-1]
        assert other["lead"] == (name != "horse")
        if name == "dog":
            assert other["contacts"]["ForeL"] == plan["contacts"]["ForeR"]
            assert other["events"]["HindL"] == [33, None]
        if name == "cat":
            assert other["keys"][0] == 3 and other["events"]["HindL"] == [None, None]
        if name == "horse":
            assert other["keys"][:-1] == [(i+1)//2 % length for i in range(54)]
    return plan


def media(tmp, plan):
    images = tmp / "img"
    images.mkdir()
    for i in range(plan["first"], plan["last"]+1):
        (images / f"{i:08d}.jpg").write_bytes(f"test {i}".encode())
    seq = source_images(images, plan, 0, tmp)
    sheet = tmp / "stride.png"
    sheet.write_bytes(b"test sheet")
    meta = {"fps": 60, "origin": "top-left", "frames": [
        {"source": k, "rect": [640*k, 0, 640, 360]} for k in range(plan["length"])
    ]}
    sheet.with_suffix(".json").write_text(json.dumps(meta))
    html = document(plan, seq, sheet)
    raw = html.split('<script id="stride" type="application/json">')[1].split("</script>")[0]
    info = json.loads(raw)
    assert base64.b64decode(info["images"][0]) == b"test 402"
    assert base64.b64decode(info["images"][-1]) == b"test 455"
    assert info["keys"][45] == 23 and info["rects"][23][0] == 23*640
    assert "default-src 'none'" in html and str(tmp.resolve()) not in html
    seq[4].unlink()
    try:
        source_images(images, plan, 0, tmp)
        raise AssertionError("an absent frame must not shift the remaining frames")
    except ValueError as exc:
        assert "00000406.jpg" in str(exc)
    if not shutil.which("ffmpeg"):
        return
    # Compare every selected video frame to an extraction starting at zero.
    movie = tmp / "example.mkv"
    subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=64x64:r=5",
                    "-frames:v", "8", "-threads", "1", "-c:v", "ffv1", str(movie)], check=True)
    full = source_images(movie, dict(first=0, last=7), 0, tmp)
    subset = tmp / "subset"
    subset.mkdir()
    part = source_images(movie, dict(first=103, last=105), 100, subset)
    assert [p.read_bytes() for p in part] == [p.read_bytes() for p in full[3:6]]
    assert len({p.read_bytes() for p in part}) == 3
    short = tmp / "short"
    short.mkdir()
    try:
        source_images(movie, dict(first=103, last=110), 100, short)
        raise AssertionError("short inputs must not produce an aligned comparison")
    except ValueError as exc:
        assert "found 5" in str(exc)


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        media(Path(directory), plans())
    print("Checked six stride clocks, contact labels and offline review frames")
