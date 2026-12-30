"""Public visual review commands, known pixel differences and a real film fit."""
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

from png_reader import read_png


def run(*args, expected=0):
    result = subprocess.run(["./goose-shot", *args], capture_output=True, text=True)
    assert result.returncode == expected, (args, result)
    report = json.loads(result.stdout)
    assert report["version"] == 1 and report["command"] == args[0]
    assert report["status"] == {0: "pass", 2: "error", 3: "fail"}[expected]
    return report


def ppm(path, width, rgb):
    height, rem = divmod(len(rgb), width*3)
    assert rem == 0
    path.write_bytes(f"P6\n# test\n{width} {height}\n255\n".encode() + rgb)


def rgba(path, width, data):
    def chunk(name, body):
        return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))
    height = len(data) // (width*4)
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    rows = b"".join(b"\0"+data[i:i+4*width] for i in range(0, len(data), 4*width))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                     + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def check_pixels(tmp):
    left, right, out = tmp/"left.ppm", tmp/"right.ppm", tmp/"review"
    pixels = bytearray([10, 52, 23] * 8)
    ppm(left, 4, pixels)
    same = run("compare", left, left)["frames"][0]
    assert same["mae"] == 0 and same["changed_bounds"] is None
    pixels[20] += 12
    ppm(right, 4, pixels)
    result = run("compare", left, right, "--pad", "0", "--out", out, expected=3)["frames"][0]
    assert result["changed_pixels"] == 1 and result["changed_fraction"] == 0.125
    assert result["crop"] == result["changed_bounds"] == [2, 1, 1, 1]
    assert result["mae"] == 0.5 and result["max_error"] == 12
    assert result["worst_pixel"]["candidate"] == [10, 52, 35]
    assert result["hotspots"] == [{"region": [0, 0, 4, 2], "changed_pixels": 1}]
    assert read_png(out/"reference.png", 3) == [bytes([10, 52, 23])]
    assert read_png(out/"candidate.png", 3) == [bytes([10, 52, 35])]
    assert read_png(out/"diff.png")[1][8:12] == bytes([255, 48, 0, 255])
    run("compare", left, right, "--out", out, expected=2)
    run("compare", left, right, "--region", "0,0,4,1")
    run("compare", left, right, "--tolerance", "12")
    run("compare", left, right, "--tolerance", "11", "--max-fraction", "0.125")
    run("compare", left, right, "--max-fraction", "0.124", expected=3)
    for args in [("--region", "0,0,5,1"), ("--tolerance", "-1"), ("--max-fraction", "nan")]:
        run("compare", left, right, *args, expected=2)
    ppm(right, 2, pixels)
    assert "size mismatch" in run("compare", left, right, expected=2)["message"]
    right.write_bytes(b"P6\n1 1\n255\n")
    run("compare", left, right, expected=2)
    png = tmp/"alpha.png"
    rgba(png, 4, bytes([10, 52, 23, 254])*8)
    alpha = run("compare", left, png, expected=3)["frames"][0]
    assert alpha["channels"] == 4 and alpha["changed_pixels"] == 8 and alpha["mae"] == 0.25
    png.write_bytes(png.read_bytes()[:-1])
    run("compare", png, png, expected=2)


def check_sequence(tmp):
    left, right, out = tmp/"ref", tmp/"test", tmp/"changes"
    left.mkdir()
    right.mkdir()
    for i in (30, 2):
        ppm(left/f"f{i}.ppm", 1, b"abc")
        rgba(right/f"f{i:06d}.png", 1, b"abc\xff" if i == 2 else b"xyz\xff")
    result = run("compare", left, right, "--out", out, expected=3)
    assert result["failed_frames"] == 1 and [r["frame"] for r in result["frames"]] == [2, 30]
    assert sorted(p.name for p in out.iterdir()) == [
        "f000002-diff.png", "f000030-candidate.png", "f000030-diff.png", "f000030-reference.png"]
    ppm(right/"f2.ppm", 1, b"abc")
    run("compare", left, right, expected=2)
    (right/"f2.ppm").unlink()
    (right/"f000030.png").unlink()
    run("compare", left, right, expected=2)
    (right/"f000030.png").write_bytes(b"malformed")
    run("compare", left, right, "--out", tmp/"bad", expected=2)
    assert not (tmp/"bad").exists()


def check_match(tmp):
    source = Path("examples/celadon.goose")
    original = source.read_bytes()
    target, out = tmp/"key", tmp/"fit"
    subprocess.run(["./goose-shot", "celadon", "--quiet", "--draft", "--at", "f12,f30", "--size", "64x40",
                    "--set", "key_x=1", "--set", "glaze=0.25", "--stills", target], check=True)
    common = ["match", "celadon", target, "--draft", "--set", "glaze=0.25",
              "--vary", "key_x=-1:1:3", "--max-mae", "0"]
    first = run(*common, "--out", out)
    assert first["frames"] == [12, 30] and first["baseline"]["mae"] > 0
    assert first["best"]["settings"] == {"key_x": 1, "glaze": 0.25}
    assert first["best"]["frame_mae"] == [0, 0] and first["best"]["mae"] == 0
    assert len(first["trials"]) == 3 and run(*common)["trials"] == first["trials"]
    for pose in ("f000012.png", "f000030.png"):
        assert read_png(target/pose, 3) == read_png(out/("best-"+pose), 3)
        run("compare", target/pose, out/("before-"+pose), expected=3)
    run(*common, "--max-trials", "2", expected=2)
    run(*common, "--vary", "lift=0:500:12", expected=2)
    run(*common, "--vary", "glaze=0.1:0.2:2", expected=2)
    single = ["match", "celadon", target/"f000012.png", "--draft"]
    off = run(*single, "--vary", "key_x=-2:0:2", "--max-mae", "0", expected=3)
    assert off["frames"] == [12] and off["best"]["mae"] > 0
    for axis in ["key_x=1:0:3", "key_x=1:2:1", "key_x=0:10:2", "none=1:5:2", "lift=0:nan:2"]:
        run(*single, "--vary", axis, expected=2)
    assert source.read_bytes() == original


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        root = Path(directory)
        check_pixels(root)
        check_sequence(root)
        check_match(root)
    print("Visual comparisons and bounded reference matches passed")
