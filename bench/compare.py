#!/usr/bin/env python3
"""Compare equal-CPU Goose Shot and Bloodshot renderer workloads on Linux."""

import argparse
import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import shutil
import statistics
import struct
import subprocess
import sys
import tempfile


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--renderer", type=Path, default=Path("build/render"), help="Goose binary (default %(default)s)")
    parser.add_argument("--reference", type=Path, default=Path("build/bloodshot/reference"),
                        help="Bloodshot binary (default %(default)s)")
    parser.add_argument("--mesh", type=Path, default=Path("build/bloodshot/pottery.mesh"),
                        help="shared binary mesh (default %(default)s)")
    parser.add_argument("--size", default="1920x1080", metavar="WIDTHxHEIGHT", help="image size (default %(default)s)")
    parser.add_argument("--trials", default=5, type=int, help="timed frames per process (default %(default)s)")
    parser.add_argument("--launches", default=1, type=int, help="fresh processes per engine per case (default 1)")
    parser.add_argument("--modes", nargs="+", choices=["depth", "rgb", "lambert"],
                        default=["depth", "rgb"], help="passes to compare (default depth rgb)")
    parser.add_argument("--spp", type=int, nargs="+", default=[1, 4], help="color samples per pixel (default 1 4)")
    parser.add_argument("--cores", type=int, nargs="+", help="logical CPU counts (default 1 and 4 when available)")
    parser.add_argument("--cpus", help="ordered CPU IDs, e.g. 0,2,4,6 (default current affinity)")
    parser.add_argument("--json", metavar="FILE", help="write JSON report, or - for stdout")
    parser.add_argument("--exact", action="store_true", help="disable smooth-span interpolation in Goose Shot")
    parser.add_argument("--save-images", type=Path, metavar="DIR", help="retain the final float32 buffers")
    parser.add_argument("--max-depth-mae", type=float, default=0.0001, help="allowed common-hit MAE (default %(default)s)")
    parser.add_argument("--max-miss-rate", type=float, default=0.00001, help="depth mask disagreement (default %(default)s)")
    parser.add_argument("--max-rgb-mae", type=float, default=0.003, help="linear RGB MAE (default %(default)s)")
    parser.add_argument("--min-psnr", type=float, default=38.0, help="required RGB PSNR in dB (default %(default)s)")
    a = parser.parse_args()
    if not hasattr(os, "sched_getaffinity"):
        parser.error("Linux CPU affinity support is required")
    available = sorted(os.sched_getaffinity(0))
    try:
        a.width, a.height = map(int, a.size.split("x"))
        a.cpus = available if a.cpus is None else list(map(int, a.cpus.split(",")))
    except ValueError:
        parser.error("expected --size WIDTHxHEIGHT and --cpus as comma-separated CPU IDs")
    if len(set(a.cpus)) != len(a.cpus) or not set(a.cpus).issubset(available):
        parser.error(f"select distinct CPU IDs from {available}")
    if a.cores is None:
        a.cores = [1, 4] if min(a.height, len(a.cpus)) >= 4 else [1]
    if not (1 <= a.width <= 32768 and 1 <= a.height <= 32768 and a.width*a.height <= 33554432):
        parser.error("invalid size, limit 32768 per side and 33554432 total pixels")
    if not all(1 <= n <= min(len(a.cpus), 32, a.height) for n in a.cores):
        parser.error("each core count must fit the selected CPU set, image height and 32-worker limit")
    if not (1 <= a.trials <= 1000 and all(1 <= n <= 1024 for n in a.spp)):
        parser.error("expected 1–1000 trials and 1–1024 spp")
    if not 1 <= a.launches <= 1000:
        parser.error("expected 1–1000 launches")
    if not all(math.isfinite(x) and x >= 0 for x in
               (a.max_depth_mae, a.max_miss_rate, a.max_rgb_mae, a.min_psnr)):
        parser.error("error limits must be finite and nonnegative")
    if a.json and Path(a.json).resolve() in [p.resolve() for p in (a.renderer, a.reference, a.mesh)]:
        parser.error("report must be separate from both programs and the mesh")
    return a


def identify(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b""):
            digest.update(chunk)
    return {"path": str(path), "sha256": digest.hexdigest()}


def host():
    cpu = platform.processor()
    info = Path("/proc/cpuinfo")
    if info.exists():
        for line in info.read_text().splitlines():
            if line.startswith("model name"):
                cpu = line.partition(":")[2].strip()
                break
    limit = Path("/sys/fs/cgroup/cpu.max")
    return {"cpu": cpu, "system": platform.system(), "kernel": platform.release(),
            "architecture": platform.machine(), "python": platform.python_version(),
            "available_cpus": sorted(os.sched_getaffinity(0)),
            "cpu_max": limit.read_text().strip() if limit.exists() else None}


def render(a, name, directory, cpus, expected):
    goose = name == "goose_shot"
    output = directory / (name + ".f32")
    output.unlink(missing_ok=True)
    command = [str((a.renderer if goose else a.reference).resolve())]
    if goose:
        command.extend(["--allow-fork", "--allow-files", ".", "--"])
    command.extend([expected["mode"], "input.mesh", output.name, str(a.width), str(a.height),
                    str(expected["spp"]), str(a.trials)])
    if goose:
        command.append(str(len(cpus)))
        if a.exact:
            command.append("--exact")
    env = {k: v for k, v in os.environ.items() if not k.startswith("BLOODSHOT_")}
    env["BLOODSHOT_TRACE"] = "cpu"

    # Both processes inherit the same mask. Bloodshot reads its worker
    # count from sched_getaffinity. wtime receives the count explicitly.
    old = os.sched_getaffinity(0)
    try:
        os.sched_setaffinity(0, cpus)
        if os.sched_getaffinity(0) != set(cpus):
            raise RuntimeError(f"unable to pin the requested CPUs {cpus}")
        result = subprocess.run(command, cwd=directory, env=env, text=True, capture_output=True)
    finally:
        os.sched_setaffinity(0, old)
    if result.returncode:
        reason = result.stderr.strip() or result.stdout.strip()
        raise RuntimeError(f"{name} exited with code {result.returncode} ({reason})")
    record = json.loads(result.stdout)
    if not isinstance(record, dict):
        raise ValueError(f"{name} must print one JSON object")
    for key, value in expected.items():
        if record.get(key) != value:
            raise ValueError(f"{name} reported {key}={record.get(key)}, expected {value}")
    samples = record["times_ms"]
    if not isinstance(samples, list) or len(samples) != a.trials or not all(math.isfinite(t) and t > 0 for t in samples):
        raise ValueError(f"{name} reported invalid frame timings")
    if not all(math.isfinite(record[k]) and record[k] >= 0 for k in ("setup_ms", "warmup_ms")):
        raise ValueError(f"{name} reported invalid initialization timings")
    record["median_ms"] = statistics.median(samples)
    record["first_frame_ms"] = record["setup_ms"] + record["warmup_ms"]
    if record["first_frame_ms"] <= 0:
        raise ValueError(f"{name} reported no first-frame time")
    return record


def compare_pixels(directory, pixels, depth):
    # Stream bounded blocks of little-endian floats. File I/O, hashing and
    # the Python pixel loop all happen after both timed executables exit.
    pixel = struct.Struct("<f" if depth else "<fff")
    paths = [directory / "bloodshot.f32", directory / "goose_shot.f32"]
    for path in paths:
        if path.stat().st_size != pixels * pixel.size:
            raise ValueError(f"wrong buffer size for {path.name}")
    left_hash, right_hash = hashlib.sha256(), hashlib.sha256()
    absolute = squares = maximum = foreground = 0.0
    count_left = count_right = different = union = 0
    with paths[0].open("rb") as left, paths[1].open("rb") as right:
        for _ in range(0, pixels, 65536):
            x = left.read(65536 * pixel.size)
            y = right.read(65536 * pixel.size)
            left_hash.update(x)
            right_hash.update(y)
            for ref, test in zip(pixel.iter_unpack(x), pixel.iter_unpack(y)):
                if depth:
                    if ref[0] < 0 or test[0] < 0:
                        raise ValueError("negative depth in a renderer output")
                    a, b = ref[0] > 0, test[0] > 0
                    error = abs(test[0] - ref[0])
                    squares += error * error
                    maximum = max(maximum, error)
                else:
                    a, b = max(ref) > 1e-4, max(test) > 1e-4
                    r, g, blue = abs(test[0] - ref[0]), abs(test[1] - ref[1]), abs(test[2] - ref[2])
                    error = r + g + blue
                    squares += r*r + g*g + blue*blue
                    maximum = max(maximum, r, g, blue)
                absolute += error
                count_left += a
                count_right += b
                different += a != b
                if a or b:
                    union += 1
                    if not depth or (a and b):
                        foreground += error
    if not math.isfinite(squares):
        raise ValueError("nonfinite channel in a renderer output")
    channels = 1 if depth else 3
    rmse = math.sqrt(squares / (pixels * channels))
    metrics = {"mae": absolute / (pixels * channels), "rmse": rmse, "max_abs": maximum,
               "mask": "positive_depth" if depth else "rgb_peak_above_0.0001",
               "bloodshot_pixels": count_left, "goose_shot_pixels": count_right,
               "mask_differences": different, "mask_difference_rate": different / pixels}
    if depth:
        common = union - different
        metrics["common_hit_mae"] = foreground / common if common else None
    else:
        metrics["foreground_mae"] = foreground / (3*union) if union else None
        metrics["psnr_db"] = -20*math.log10(rmse) if rmse else None
    return metrics, left_hash.hexdigest(), right_hash.hexdigest()


def failures(a, metrics):
    if not metrics["bloodshot_pixels"] or not metrics["goose_shot_pixels"]:
        yield "empty output"
    if "common_hit_mae" in metrics:
        if metrics["common_hit_mae"] is None or metrics["common_hit_mae"] > a.max_depth_mae:
            yield "depth error exceeds tolerance"
        if metrics["mask_difference_rate"] > a.max_miss_rate:
            yield "depth hit/miss disagreement exceeds tolerance"
    else:
        if metrics["mae"] > a.max_rgb_mae:
            yield "linear RGB error exceeds tolerance"
        if metrics["psnr_db"] is not None and metrics["psnr_db"] < a.min_psnr:
            yield "PSNR below threshold"


def paired_runs(a, directory, cpus, expected, order):
    """Alternate process order and check each launch before recycling its output file."""
    if a.launches == 1:
        return {name: render(a, name, directory, cpus, expected) for name in order}
    pairs = {name: [] for name in order}
    for i in range(a.launches):
        for name in (order if i % 2 == 0 else order[::-1]):
            record = render(a, name, directory, cpus, expected)
            digest = identify(directory / (name + ".f32"))["sha256"]
            if pairs[name] and digest != pairs[name][0]["buffer_sha256"]:
                raise ValueError(f"{name} produced different pixels on launch {i+1}")
            record["buffer_sha256"] = digest
            pairs[name].append(record)
    result = {}
    for name, records in pairs.items():
        timings = ("setup_ms", "warmup_ms", "times_ms", "first_frame_ms", "median_ms")
        settings = {k: v for k, v in records[0].items() if k not in timings}
        if any(any(row.get(k) != v for k, v in settings.items()) for row in records):
            raise ValueError(f"{name} changed settings between launches")
        result[name] = {**settings,
                        "starts": [{k: row[k] for k in ("setup_ms", "warmup_ms", "buffer_sha256")}
                                   for row in records],
                        "times_ms": [t for row in records for t in row["times_ms"]],
                        "first_frame_ms": statistics.median(row["first_frame_ms"] for row in records)}
        result[name]["median_ms"] = statistics.median(result[name]["times_ms"])
    return result


def benchmark(a, directory):
    shutil.copyfile(a.mesh, directory / "input.mesh")
    with a.mesh.open("rb") as stream:
        vertices, indices = struct.unpack("<II", stream.read(8))
    if not vertices or not indices or indices % 3 or a.mesh.stat().st_size != 8 + 32*vertices + 4*indices:
        raise ValueError("invalid input mesh header or length")
    geometry = {"vertices": vertices, "triangles": indices // 3}
    report = {
        "format_version": 1,
        "timestamp_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "host": host(), "command": sys.argv,
        "mesh": {**identify(a.mesh), **geometry},
        "executables": {"bloodshot": identify(a.reference), "goose_shot": identify(a.renderer)},
        "trials": a.trials, "goose_interpolation": not a.exact, "thresholds": {
            "max_depth_mae": a.max_depth_mae, "max_miss_rate": a.max_miss_rate,
            "max_rgb_mae": a.max_rgb_mae, "min_psnr_db": a.min_psnr,
        },
        "runs": [], "passed": True,
    }
    if a.launches > 1:
        report.update(format_version=2, launches=a.launches)
    log = sys.stderr if a.json == "-" else sys.stdout
    print(f"{vertices:,} vertices, {indices//3:,} triangles, {a.size}, "
          f"{a.launches} launches × {a.trials} timed frames per case", file=log)
    print(" CPU  pass     spp  Bloodshot ms   Goose ms  speedup        MAE    max abs  PSNR dB  mask diff", file=log)
    names = ["bloodshot", "goose_shot"]
    first = {}
    cases = [(mode, spp) for mode in a.modes for spp in ([1] if mode == "depth" else a.spp)]
    for group, n in enumerate(a.cores):
        cpus = a.cpus[:n]
        for j, (mode, spp) in enumerate(cases):
            expected = {"mode": mode, "spp": spp, "width": a.width, "height": a.height, **geometry}
            order = names if (j + group) % 2 == 0 else names[::-1]
            run = {"mode": mode, "spp": spp, "cores": n, "cpus": cpus, "order": order}
            run.update(paired_runs(a, directory, cpus, expected, order))
            if a.launches > 1:
                run["launch_orders"] = [order if i % 2 == 0 else order[::-1] for i in range(a.launches)]
            metrics, left, right = compare_pixels(directory, a.width*a.height, mode == "depth")
            for name, digest in zip(names, (left, right)):
                run[name]["buffer_sha256"] = digest
                run[name]["matches_first_cpu_count"] = first.setdefault((mode, spp, name), digest) == digest
                if a.save_images:
                    a.save_images.mkdir(parents=True, exist_ok=True)
                    path = a.save_images / f"{name}-{mode}-{spp}spp-{n}cpu.f32"
                    shutil.copyfile(directory / (name + ".f32"), path)
            ref, test = run["bloodshot"], run["goose_shot"]
            run["speedup"] = ref["median_ms"] / test["median_ms"]
            run["first_frame_speedup"] = ref["first_frame_ms"] / test["first_frame_ms"]
            run["metrics"] = metrics
            run["failures"] = list(failures(a, metrics))
            if not test["matches_first_cpu_count"]:
                run["failures"].append("Goose Shot output differs across CPU counts")
            report["runs"].append(run)
            psnr = "-"
            if mode != "depth":
                psnr = "inf" if metrics["psnr_db"] is None else f"{metrics['psnr_db']:.2f}"
            print(f"{n:4}  {mode:<7} {spp:4} {ref['median_ms']:13.3f} {test['median_ms']:10.3f}"
                  f" {run['speedup']:7.2f}x {metrics['mae']:10.3g} {metrics['max_abs']:10.3g}"
                  f" {psnr:>8} {metrics['mask_differences']:10}", file=log, flush=True)
            if run["failures"]:
                report["passed"] = False
                print("      FAILED " + ", ".join(run["failures"]), file=log)
    return report


def main():
    a = arguments()
    try:
        with tempfile.TemporaryDirectory(prefix="goose-shot-") as tmp:
            report = benchmark(a, Path(tmp))
        if a.json:
            result = json.dumps(report, indent=2, allow_nan=False)
            if a.json == "-":
                print(result)
            else:
                path = Path(a.json)
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(result + "\n")
        return 0 if report["passed"] else 1
    except (OSError, ValueError, TypeError, KeyError, RuntimeError, struct.error) as error:
        print(f"Benchmark failed ({error})", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
