"""Small input checks for saved benchmark reports. No reference build needed."""

import json
from pathlib import Path
import struct
import subprocess as sp
import sys
import tempfile


def invoke(script, expected, *args):
    result = sp.run([sys.executable, f"bench/{script}.py", *args], capture_output=True, text=True)
    assert result.returncode == expected, (args, result.stderr, result.stdout)
    return result.stdout


def check_pixels(root):
    left, right = root / "default", root / "exact"
    name = "goose_shot-rgb-1spp-1cpu.f32"
    left.mkdir()
    right.mkdir()

    def compare(expected, *args):
        return invoke("check_interpolation", expected, left, right, *args)

    compare(2)
    (left / name).write_bytes(struct.pack("<fff", 0, 0, 0))
    compare(2)
    (right / name).write_bytes(struct.pack("<fff", 0, 0.5, 1))
    row = json.loads(compare(0))[name]
    assert row["max_abs"] == 1 and row["mae"] == 0.5
    assert row["pixels"] == 1 and row["mask_differences"] == 1
    compare(1, "--max-error", "0.99")
    compare(0, "--max-error", "1")
    compare(2, "--max-error", "nan")
    (right / name).write_bytes(b"partial")
    compare(2)
    (right / name).write_bytes(struct.pack("<fff", 0, float("nan"), 0))
    compare(2)
    (right / name).write_bytes((left / name).read_bytes())
    same = json.loads(compare(0, "--max-error", "0"))[name]
    assert same["default_sha256"] == same["exact_sha256"] and same["rmse"] == 0


def check_speed(root):
    def record(median, setup):
        return dict(width=32, height=32, mode="rgb", spp=1, vertices=3, triangles=1,
                    setup_ms=setup, warmup_ms=median, first_frame_ms=setup + median,
                    times_ms=[median, median * 2, median / 2], median_ms=median,
                    matches_first_cpu_count=True)

    run = dict(mode="rgb", cores=1, cpus=[3], spp=1, failures=[], bloodshot=record(10, 2),
               goose_shot=record(1, 1), speedup=10, first_frame_speedup=6)
    report = dict(format_version=1, trials=3, passed=True, runs=[run])
    path = root / "test.json"

    def check(expected, *args):
        path.write_text(json.dumps(report))
        return invoke("check_speed", expected, path, *args)

    assert "1/1" in check(0)
    check(1, "--minimum", "10.00001")
    check(1, "--first-frame")
    check(0, "--first-frame", "--minimum", "6")
    check(2, "--minimum", "nan")
    check(2, "--mode", "depth")
    run["speedup"] = 20
    check(2)
    run["speedup"] = 10
    run["goose_shot"]["times_ms"] = [3, 5, 7]
    check(2)
    run["goose_shot"] = record(1, 1)
    report["passed"] = False
    check(2)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        check_pixels(Path(directory))
        check_speed(Path(directory))
    print("benchmark report tests passed")
