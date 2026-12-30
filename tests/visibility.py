"""Public coverage and motion checks against authored films and exact control geometry."""
import math
from pathlib import Path
import shutil
import subprocess
import tempfile

from png_reader import read_png
from visual_compare import run


def blocked(tmp):
    film = "tests/fixtures/blocked.goose"
    args = ("visibility", film, "--object", "Target")
    out = tmp/"panel"
    result = run(*args, "--range", "0:3", "--min-visible", "0.75", "--out", out, expected=3)
    assert result["failed_frames"] == 3 and result["spp"] == 4
    rows = result["frames"]
    assert [r["state"] for r in rows] == ["visible", "partial", "hidden", "unsampled"]
    assert [r["visible_pixels"] for r in rows] == [1200, 600, 0, 0]
    assert [r["isolated_pixels"] for r in rows] == [1200, 1200, 1200, 0]
    assert [r["visible_fraction"] for r in rows] == [1, 0.5, 0, None]
    assert rows[1]["findings"][0]["metric"] == "visible_fraction"
    assert rows[1]["center_px"] == [30, 25] and rows[2]["center_px"] is None
    assert rows[2]["blockers"] == [{"label": "/Shutter", "min_pixels": 1200, "max_pixels": 1200}]
    assert rows[3]["blockers"] == []
    # The fixture defaults to a grayscale depth pass. Review pictures must
    # still show the orange target and blue shutter in color.
    beauty = b"".join(read_png(out/rows[0]["images"]["beauty"], 3))
    assert beauty[0::3] != beauty[2::3]
    for row in rows:
        images = row["images"]
        assert all((out/path).is_file() for path in images.values())
        heat = b"".join(read_png(out/images["occlusion"], 3))
        assert sum(heat[1::3]) == row["visible_pixels"] * 255
        assert sum(heat[0::3]) == (row["isolated_pixels"]-row["visible_pixels"]) * 255
    run("direction", out/"beauty", "--mask", out/"masks"/"f000001.png", "--area", "0.15:0.15")
    run(*args, "--at", "f1", "--min-visible", "0.5", "--min-pixels", "600")
    fractional = run(*args, "--at", "f1", "--size", "81x51", "--spp", "7")["frames"][0]
    assert 0.48 < fractional["visible_fraction"] < 0.52
    assert fractional["visible_pixels"] % 1 != 0
    lost = fractional["isolated_pixels"] - fractional["visible_pixels"]
    assert math.isclose(fractional["blockers"][0]["min_pixels"], lost)
    paint = run("visibility", film, "--material", "Orange", "--range", "0:1")
    assert paint["frames"][1]["blockers"] == [{"label": "Blue", "min_pixels": 600, "max_pixels": 600}]
    for more in [("--material", "Orange"), ("--at", "f1,f0"), ("--range", "1:4"), ("--matte-pairs", "0"),
                 ("--min-visible", "nan"), ("--min-pixels", "0"), ("--min-rise-px", "4")]:
        run(*args, *more, expected=2)
    for extra in [("--matte-solo", "Target"), ("--layers", "material", "--matte-paths"),
                  ("--layers", "all", "--matte-solo", "Target")]:
        cmd = ["./goose-shot", film, "--still", tmp/"unused.exr", *extra]
        assert subprocess.run(cmd, capture_output=True).returncode == 2


def shield(tmp):
    args = ("visibility", "game/wayfinder", "--draft", "--object", "Enamel", "--min-pixels", "47000",
            "--min-visible", "0.9")
    front = run(*args)["frames"][0]
    assert front["label"] == "/Wayfinder/Enamel" and front["visible_pixels"] == 47343
    assert front["state"] == "partial" and front["visible_fraction"] > 0.9
    back = run(*args, "--set", "turn=3.14", "--out", tmp/"back", expected=3)["frames"][0]
    assert back["state"] == "hidden" and back["visible_pixels"] == 0 and back["isolated_pixels"] > 49000
    assert back["blockers"][0]["label"] == "/Wayfinder/Grip"
    assert sum(b["min_pixels"] for b in back["blockers"]) == back["isolated_pixels"]


def courier(tmp):
    args = ("visibility", "rig/postmark", "--draft", "--object", "PalmR", "--at", "f0,f60",
            "--min-rise-px", "100", "--min-move-px", "100")
    assert run(*args)["motion"]["rise_px"] > 130
    still = run(*args, "--set", "wave=0", expected=3)
    assert still["motion"]["move_px"] < 1 and still["motion"]["rise_px"] < 1
    assert still["frames"][1]["findings"][0]["from_frame"] == 0
    # A disabled wave keeps its framing even with effort controls set.
    loaded = run(*args, "--set", "wave=0", "--set", "load=0.5", "--set", "impact=-1",
                 "--out", tmp/"loaded", expected=3)
    for plain, heavy in zip(still["frames"], loaded["frames"]):
        assert plain["center_px"] == heavy["center_px"]
        assert plain["visible_pixels"] == heavy["visible_pixels"]
    out = Path(still["out"])
    assert out.parent == Path("build") and out.name.startswith("visibility-")
    assert all((out/r["images"]["beauty"]).exists() for r in still["frames"])
    shutil.rmtree(out)
    letter = ("visibility", "rig/postmark", "--draft", "--object", "Paper", "--at", "f30")
    assert run(*letter)["frames"][0]["visible_pixels"] > 0
    row = run(*letter, "--set", "mail=0", "--out", tmp/"mail", expected=3)["frames"][0]
    assert row["state"] == "missing" and row["label"] is None and not row["blockers"]


def paths():
    args = ("visibility", "tests/fixtures/subjects.goose", "--draft", "--at", "f0,f1")
    assert "ambiguous" in run(*args, "--object", "Pin", expected=2)["message"]
    report = run(*args, "--object", "/A~1B~0/Pin", "--min-move-px", "35")
    assert all(r["label"] == "/A~1B~0/Pin" for r in report["frames"])
    assert report["motion"]["move_px"] > 60


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        root = Path(directory)
        blocked(root)
        shield(root)
        courier(root)
        paths()
    print("Sampled coverage, occlusion evidence and centroid motion passed")
