"""Small input checks for saved benchmark reports. No reference build needed."""

import hashlib
import json
import math
from pathlib import Path
import struct
import subprocess as sp
import sys
import tempfile
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bench"))
from check_denoise import metrics
from compare import identify
from replay import replay
from time_celadon import png_files
from time_inputs import FRAME_BYTES, FRAMES, HEADER, check_stream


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


def check_replay(record):
    # Exercise exact shading, file sizes and mismatches without a compiler.
    src = record["runs"][0]["goose_shot"]
    payload = bytes(12 * src["width"] * src["height"])
    src["buffer_sha256"] = hashlib.sha256(payload).hexdigest()
    record.update(goose_interpolation=False, mesh=identify(Path(__file__)))
    program = Path("build/renderer")
    args = [program, "--allow-files", ".", "--allow-fork", "--", "rgb", "input.mesh",
            "image.f32", "32", "32", "1", "1", "1", "--exact"]

    def fake(cmd, cwd, **kwargs):
        assert cmd == args and (cwd / "input.mesh").read_bytes() == Path(__file__).read_bytes()
        (cwd / "image.f32").write_bytes(data)
        return sp.CompletedProcess(cmd, 0, stdout=json.dumps(dict(src, jobs_requested=1)))

    with patch("replay.subprocess.run", side_effect=fake):
        data = payload
        (label, digest, expected), = replay(program, record)
        assert label.startswith("32x32") and digest == expected
        data = payload[:-1] + b"\1"
        assert next(replay(program, record))[1] != expected
        data = payload[:-1]
        for message in ("output size", "mesh differs"):
            try:
                list(replay(program, record))
            except ValueError as err:
                assert message in str(err)
            else:
                raise AssertionError(f"missed {message}")
            record["mesh"]["sha256"] = "changed"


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

    check_replay(json.loads(json.dumps(report)))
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
    report.update(passed=True, format_version=2, launches=3)
    order = ["bloodshot", "goose_shot"]
    run.update(order=order, launch_orders=[order, order[::-1], order])
    for engine in order:
        row = run[engine]
        setup, warmup = row.pop("setup_ms"), row.pop("warmup_ms")
        row["buffer_sha256"] = engine
        # Median of sums differs from the sum of the two medians.
        row["starts"] = [dict(setup_ms=x, warmup_ms=y, buffer_sha256=engine)
                         for x, y in [(setup, warmup), (0, warmup / 2), (setup + warmup, warmup / 2)]]
        row["times_ms"] *= 3
    check(0)
    check(0, "--first-frame", "--minimum", "6")
    check(1, "--first-frame")
    run["launch_orders"][1] = order
    check(2)
    run["launch_orders"][1] = order[::-1]
    starts = run["goose_shot"]["starts"]
    starts[0]["buffer_sha256"] = "changed"
    check(2)
    starts[0]["buffer_sha256"] = "goose_shot"
    starts[1]["setup_ms"] = -1
    check(2)
    starts.pop()
    check(2)


def check_setup():
    invoke("compare", 2, "--launches", "0")
    for value in ("0x200", "1280", "800x", "2x3x4", "32769x1", "8192x8192"):
        invoke("compare_setup", 2, "before", "after", "test.mesh", "--size", value)


def check_stills(root):
    folder = root / "sequence"
    folder.mkdir()
    first = folder / "f000050.png"
    last = folder / "f51.png"
    first.touch()
    last.touch()
    assert png_files(first, [50]) == [first]
    assert png_files(folder, [51, 50]) == [last, first]
    for extra, frames in [(None, [50, 52]), ("f50.png", [50, 51]), ("frame.png", [50, 51])]:
        if extra:
            (folder / extra).touch()
        try:
            png_files(folder, frames)
        except ValueError:
            pass
        else:
            raise AssertionError("invalid still sequence accepted")
        if extra:
            (folder / extra).unlink()


def check_inputs():
    invoke("time_inputs", 2, "before", "after", "--launches", "0")
    invoke("time_inputs", 2, "before", "after", "--models", "..")
    frame = HEADER + bytes(FRAME_BYTES - len(HEADER))
    data = frame * FRAMES
    digest = check_stream(data)
    assert check_stream(data[:-1] + b"\1") != digest
    for bad in (data[:-1], data + frame, data[:FRAME_BYTES] + b"?" + data[FRAME_BYTES+1:]):
        try:
            check_stream(bad)
        except ValueError:
            continue
        raise AssertionError("invalid PPM stream accepted")


def check_denoise():
    black = bytes(3)
    m = metrics(black, bytes([0, 3, 4]))
    assert m["mae"] == 7 / 3 and m["max_abs"] == 4
    assert math.isclose(m["rmse"], 5 / math.sqrt(3))
    assert math.isclose(m["psnr_db"], 20 * math.log10(255 * math.sqrt(3) / 5))
    assert metrics(black, black)["psnr_db"] is None
    for pair in [(black, bytes(6)), (b"", b""), (bytes(2), bytes(2))]:
        try:
            metrics(*pair)
        except ValueError:
            continue
        raise AssertionError("invalid RGB buffer accepted")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        check_pixels(Path(directory))
        check_speed(Path(directory))
        check_setup()
        check_stills(Path(directory))
        check_inputs()
        check_denoise()
    print("benchmark report tests passed")
