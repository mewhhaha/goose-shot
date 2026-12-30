"""Small input checks for saved benchmark reports. No reference build needed."""

import hashlib
import json
import math
from pathlib import Path
from statistics import mean, median
import struct
import subprocess as sp
import sys
import tempfile
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bench"))
from check_denoise import metrics
from check_move import change_error, verify as verify_move
from check_speed import cases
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
    assert "1/1 launch pairs" in check(0, "--per-launch")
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
    assert "3/3 launch pairs" in check(0, "--per-launch")
    assert "1/3 launch pairs" in check(1, "--per-launch", "--first-frame")
    # Keep the pooled median unchanged while the middle launch falls below 10x.
    run["goose_shot"]["times_ms"][3:6] = [1, 2, 2]
    check(0)
    output = check(1, "--per-launch")
    assert "2/3 launch pairs" in output and "pair 2/3  5.0000x  BELOW" in output
    check(0, "--per-launch", "--minimum", "5")
    report["trials"] = 3.0
    check(2, "--per-launch")
    report["trials"] = 3
    run["launch_orders"][1] = order
    check(2, "--per-launch")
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


def check_motion():
    assert change_error(b"\0\1", b"\1\1", b"\0\2", b"\1\2") == 0
    assert change_error(b"\0", b"\xff", b"\xff", b"\0") == 510
    try:
        change_error(b"\0", b"\0", b"\1", b"")
    except ValueError:
        pass
    else:
        raise AssertionError("incomplete frame accepted")

    # Use distinct hashes in each mode. The check compares a mode with
    # itself across launches, and frame 57 with its own single render.
    fields = dict(workers=4, samples_per_pixel=4, bounces=5, goose_seed=191, shutter_degrees=0,
                  executables={}, sources={}, goose_denoise={}, preview_settings={})
    batch = dict(fields, frames=list(range(50, 58)), runs=[], trials=2)
    single = dict(fields, frame=57, runs=[], trials=1)
    engines = ["bloodshot", "goose_shot", "preview"]
    for i, size in enumerate(("640x360", "1920x1080")):
        row = dict(size=size, order=[engines[j:] + engines[:j] for j in (i, i+1)],
                   speedup=2, preview_speedup_vs_bloodshot=4, preview_speedup_vs_goose_shot=2)
        still = dict(row, order=row["order"][:1])
        for engine, t in zip(engines, [8, 4, 2]):
            hashes = [hashlib.sha256(f"{engine}-{size}-{f}".encode()).hexdigest() for f in batch["frames"]]
            row[engine] = dict(png_sha256=[hashes, hashes.copy()], wall_s=[t-1, t+1],
                               median_s=t, seconds_per_frame=t/8, identical_repeats=True)
            still[engine] = dict(png_sha256=[hashes[-1]], wall_s=[t], median_s=t, identical_repeats=True)
        batch["runs"].append(row)
        single["runs"].append(still)
    verify_move(batch, single)
    for obj, key, wrong in ((row, "speedup", 3), (row["preview"], "wall_s", [1]),
                            (still["bloodshot"], "png_sha256", ["0"*64]),
                            (still["preview"], "wall_s", [7]),
                            (still["preview"], "identical_repeats", False),
                            (still, "order", [engines]), (single, "trials", 2),
                            (still, "preview_speedup_vs_bloodshot", 8),
                            (row["goose_shot"], "seconds_per_frame", 12),
                            (row["goose_shot"]["png_sha256"][0], 1, "wrong")):
        saved = obj[key]
        obj[key] = wrong
        try:
            verify_move(batch, single)
        except ValueError:
            pass
        else:
            raise AssertionError(f"accepted invalid timing or frame data for {key}")
        obj[key] = saved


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


def check_published(revision):
    """Verify the published evidence without timing the local machine."""
    def path(name):
        return Path("bench/results") / f"{name}-{revision}.json"

    def read(name):
        return json.loads(path(name).read_bytes())

    # Each interpolation comparison must describe the two timed buffers.
    for scene in ("pottery", "skyline"):
        default, exact, span = (read(scene + suffix) for suffix in ("", "-exact", "-span"))
        assert default["goose_interpolation"] and not exact["goose_interpolation"]
        assert default["mesh"] == exact["mesh"] and default["executables"] == exact["executables"]
        assert len(list(cases(default, "depth"))) == 2
        assert len(list(cases(default, "rgb"))) == len(list(cases(exact, "rgb"))) == 4
        assert len(span) == 4
        for report, mode in ((default, "default"), (exact, "exact")):
            for row in report["runs"]:
                if row["mode"] == "rgb":
                    key = f"goose_shot-rgb-{row['spp']}spp-{row['cores']}cpu.f32"
                    assert span[key][mode + "_sha256"] == row["goose_shot"]["buffer_sha256"], key

    move, still = read("celadon-move"), read("celadon")
    verify_move(move, still)
    quality, sequence = read("quality"), read("move-quality")
    assert quality["timing_report"] == identify(path("celadon"))
    assert sequence["sequence_sha256"] == identify(path("celadon-move"))["sha256"]
    assert [row["frame"] for row in sequence["frames"]] == move["frames"]
    last = next(r for r in still["runs"] if r["size"] == quality["size"])
    for name in ("reference", "goose_shot", "preview"):
        image = quality[name]
        assert identify(Path(image["path"]))["sha256"] == image["sha256"]
        if name != "reference":
            assert image["sha256"] == last[name]["png_sha256"][0]
            frames = [row[name] for row in sequence["frames"]]
            assert sequence["means"][name]["mae"] == mean(row["mae"] for row in frames)
            assert sequence["means"][name]["change_mae"] == mean(row["change_mae"] for row in frames[1:])

    cli, launch = read("cli"), read("launcher")
    assert cli["mesh"]["sha256"] == read("pottery")["mesh"]["sha256"]
    assert len(cli["speedup"]) == 6 and len(launch["runs"]) == 3
    for label, ratio in cli["speedup"].items():
        a, b = cli["bloodshot"][label], cli["goose_shot"][label]
        for run in (a, b):
            assert len(run["wall_s"]) == (1 if label == "cold build" else 3)
            assert median(run["wall_s"]) == run["median_s"]
        assert a["median_s"] / b["median_s"] == ratio
    for run in launch["runs"]:
        assert len(run["pairs_ms"]) == launch["pairs"]
        t = run["median_ms"]
        for mode in ("cached", "uncached"):
            assert median(p[mode] for p in run["pairs_ms"]) == t[mode]
        assert t["uncached"] / t["cached"] == run["speedup"]


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        check_pixels(Path(directory))
        check_speed(Path(directory))
        check_setup()
        check_stills(Path(directory))
        check_motion()
        check_inputs()
        check_denoise()
    check_published("78ef118")
    print("benchmark report tests passed")
