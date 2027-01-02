"""Carve the sample sheet through the public command and read the GLB back."""
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

from png_reader import read_png

ROOT = Path(__file__).resolve().parent.parent
SHEET = ROOT / "docs/gallery/carve-sheet.jpg"


def run(*args, expected=0):
    done = subprocess.run([ROOT / "goose-shot", "carve", *map(str, args)], cwd=ROOT, capture_output=True, text=True)
    assert done.returncode == expected, (args, done.returncode, done.stdout, done.stderr)
    return json.loads(done.stdout)


def glb(path):
    data = path.read_bytes()
    assert data[:4] == b"glTF"
    size = struct.unpack_from("<I", data, 12)[0]
    return json.loads(data[20:20 + size])


def prompts():
    text = run("--prompt", "a red fox")["prompt"]
    assert "a red fox" in text and "4 columns and 2 rows" in text and "8. turned" in text and "pure green" in text
    text = run("--prompt", "a green frog", "--views", "0,90,180,270", "--columns", "4")["prompt"]
    assert "4 columns and 1 rows" in text and "3. seen from behind" in text and "pure magenta" in text


def refusals(tmp):
    out = tmp / "model.glb"
    assert "drawing" in run(expected=2)["message"]
    assert "--out" in run(SHEET, expected=2)["message"]
    assert "1 sheet or 8" in run(SHEET, SHEET, "--out", out, expected=2)["message"]
    assert "not found" in run(tmp / "none.png", "--out", out, expected=2)["message"]
    assert "height" in run(SHEET, "--out", out, "--height", "nan", expected=2)["message"]
    assert "views" in run(SHEET, "--out", out, "--views", "0", expected=2)["message"]
    text = tmp / "text.png"
    text.write_text("not a picture")
    assert "PNG or JPEG" in run(text, "--out", out, expected=2)["message"]
    # A photo is decoded, whatever its name, and refused for its backdrop.
    photo = tmp / "photo.png"
    shutil.copyfile(ROOT / "docs/daylight.jpg", photo)
    for path in [ROOT / "docs/daylight.jpg", photo]:
        assert "flat backdrop" in run(path, "--out", out, expected=2)["message"]
    assert not out.exists() and not list(tmp.glob(".carve-*"))
    assert "not allowed" in run(SHEET, "--out", out, "--normals", photo,
                                "--depth", photo, expected=2)["message"]


def fallback(tmp):
    out, proof = tmp / "plain.glb", tmp / "plain.png"
    args = (SHEET, "--out", out, "--proof", proof, "--triangles", "2000",
            "--detail", "64", "--texture", "256", "--force")
    assert "relief" not in run(*args)
    original = out.read_bytes(), proof.read_bytes()
    wrong = tmp / "wrong.png"
    shutil.copyfile(proof, wrong)
    assert "relief and output" in run(*args, "--normals", proof, expected=2)["message"]
    broken = tmp / "truncated.png"
    broken.write_bytes(proof.read_bytes()[:20])
    # A previous proof is a valid PNG of the wrong dimensions.
    for kind, file in (("--normals", tmp / "absent.png"), ("--normals", broken), ("--depth", wrong)):
        info = run(*args, kind, file)["relief"]
        assert info["status"] == "ignored" and info["message"]
        assert info["mapped"] == info["moved"] == 0
        assert (out.read_bytes(), proof.read_bytes()) == original


def sample(tmp):
    out, proof = tmp / "cat.glb", tmp / "cat.png"
    report = run(SHEET, "--out", out, "--proof", proof, "--height", "0.38", "--triangles", "6000", "--detail", "112")
    assert report["status"] == "pass" and report["triangles"] == 6000 and report["unseen"] < 0.2
    assert [v["yaw"] for v in report["views"]] == [45 * i for i in range(8)]
    assert all(v["mismatch"] < 0.08 for v in report["views"]), report["views"]
    doc = glb(out)
    position = doc["accessors"][doc["meshes"][0]["primitives"][0]["attributes"]["POSITION"]]
    low, high = position["min"], position["max"]
    assert abs(high[1] - low[1] - 0.38) < 0.015 and abs(low[1]) < 0.01
    assert high[2] - low[2] > 2 * (high[0] - low[0])
    assert len(doc["images"]) == 1 and len(doc["materials"]) == 1
    rows = read_png(proof, 3)
    assert len(rows) == 512 and len(rows[0]) == 3 * 256 * 8
    # No backdrop green in the carved half.
    for row in rows[256:]:
        assert not any(g > 150 and r < 100 and b < 100 for r, g, b in zip(row[::3], row[1::3], row[2::3]))
    before = out.read_bytes()
    assert "already exists" in run(SHEET, "--out", out, expected=2)["message"]
    assert out.read_bytes() == before
    # Two views read in the wrong order disagree with the rest.
    wrong = run(SHEET, "--out", out, "--force", "--triangles", "2000", "--detail", "64",
                "--views", "0,315,90,135,180,225,270,45", expected=3)
    assert wrong["status"] == "fail" and "disagrees" in wrong["message"] and out.read_bytes() != before
    assert not list(tmp.glob(".carve-*"))


if __name__ == "__main__":
    prompts()
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as folder:
        refusals(Path(folder))
        fallback(Path(folder))
        sample(Path(folder))
    print("Carved the sample sheet, checked its size, colours and views, and refused bad input")
