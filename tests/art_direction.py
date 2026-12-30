"""Known display pixels, partial coverage, moving object masks and an intentional blink."""
from pathlib import Path
import subprocess
import tempfile

from png_reader import read_png
from visual_compare import ppm, rgba, run


def inspect(*args, expected=0):
    return run("direction", *args, expected=expected)["frames"][0]


def check_regions(tmp):
    source = tmp/"colors.ppm"
    red, blue, white, black = bytes.fromhex("ff0000"), bytes.fromhex("0000ff"), b"\xff"*3, bytes(3)
    ppm(source, 4, red+blue+white+black + white*4)
    full = inspect(source)
    assert not full["findings"] and full["measurements"]["area"] == 1
    selected = inspect(source, "--region", "0,0,2,1", "--area", "0.25:0.25", "--center-x", "0.25:0.25",
                       "--center-y", "0.25:0.25", "--color", "800080:1", "--luminance", "0.14:0.15")
    assert selected["measurements"]["mean_rgb"] == [127.5, 0, 127.5]
    assert selected["measurements"]["bounds"] == [0, 0, 2, 1]
    clipped = inspect(source, "--region", "2,0,2,1", "--shadows", "0.5:0.5", "--highlights", "0.5:0.5")
    assert clipped["measurements"]["luminance"] == 0.5
    off = inspect(source, "--area", "0:0.8", "--color", "ff0000:1", "--shadows", "0.9:1", expected=3)
    reasons = {i["metric"]: i["reason"] for i in off["findings"]}
    assert reasons == {"area": "above", "shadows": "below", "mean_rgb": "outside_tolerance"}
    for option in [("--alpha",), ("--mask-at", "1,1"), ("--luminance", "0.4:0.1"),
                   ("--area", "0:nan"), ("--color", "ff0000:256"), ("--region", "1,0,4,1")]:
        run("direction", source, *option, expected=2)


def check_masks(tmp):
    source, mask = tmp/"blend.png", tmp/"weight.ppm"
    rgba(source, 2, bytes([255, 0, 0, 128, 0, 0, 255, 64]))
    ppm(mask, 2, bytes([128]*3+[64]*3))
    values = inspect(source, "--alpha")["measurements"]
    assert values["area"] == 192/510 and values["coverage_px"] == 192/255
    assert values["mean_rgb"] == [170, 0, 85]
    assert inspect(source, "--mask", mask)["measurements"] == values
    ppm(mask, 2, bytes(6))
    empty = inspect(source, "--mask", mask, "--area", "0:0")
    assert empty["measurements"]["mean_rgb"] is None
    assert inspect(source, "--mask", mask, "--color", "000000:255",
                   expected=3)["findings"][0]["reason"] == "empty_selection"
    ppm(mask, 1, bytes(6))
    run("direction", source, "--mask", mask, expected=2)

    # The key is fixed from the first pose. The subject crosses the second mask.
    plates, masks, out = tmp/"plates", tmp/"masks", tmp/"inspection"
    for folder in (plates, masks):
        folder.mkdir()
    for i, row in [(1, b"onetwo"), (7, b"twoone")]:
        ppm(masks/f"f{i}.ppm", 2, row)
        ppm(plates/f"f{i:06d}.ppm", 2, row)
    args = ["direction", plates, "--mask", masks]
    selected = run(*args, "--mask-at", "0,0", "--center-x", "0:0.5", "--out", out, expected=3)
    first, second = selected["frames"]
    assert selected["failed_frames"] == 1 and selected["mask_rgb"] == b"one".hex()
    assert first["passed"] and first["frame"] == 1 and second["frame"] == 7
    assert second["findings"][0]["observed"] == 0.75
    assert second["measurements"]["mean_rgb"] == first["measurements"]["mean_rgb"] == list(b"one")
    assert read_png(out/first["review"], 3)[0][:3] == bytes.fromhex("52e49d")
    assert read_png(out/second["review"], 3)[0][:3] == bytes.fromhex("ff5b56")
    run(*args, expected=2)
    run(*args, "--mask-at", "2,0", expected=2)
    (masks/"f7.ppm").unlink()
    run(*args, "--mask-at", "0,0", expected=2)


def check_film(tmp):
    gems = tmp/"gems"
    subprocess.run(["./goose-shot", "game/pickup", "--quiet", "--at", "f0,f5",
                    "--transparent", "--stills", gems], check=True)
    result = run("direction", gems, "--alpha", "--area", "0.08:0.15", "--center-x", "0.4:0.6",
                 "--out", tmp/"review", expected=3)
    visible, blink = result["frames"]
    assert visible["passed"] and blink["frame"] == 5 and not blink["passed"]
    assert blink["measurements"]["area"] == 0 and blink["measurements"]["center_x"] is None
    assert [f["reason"] for f in blink["findings"]] == ["below", "empty_selection"]
    assert len(read_png(tmp/"review"/visible["review"], 3)) == 88
    assert inspect(gems/"f000005.png", "--alpha", "--area", "0:0")["passed"]


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        root = Path(directory)
        check_regions(root)
        check_masks(root)
        check_film(root)
    print("Art direction and scoped pixel checks passed")
