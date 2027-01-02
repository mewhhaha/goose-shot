#!/usr/bin/env python3
"""Compare GPU and CPU using the same prebuilt film, settings and linear images."""
import argparse
import json
import math
from pathlib import Path
import statistics
import subprocess as sp
import tempfile
from time import perf_counter

from preview import distribution


def session(film, flags, renderer, out):
    command = ["./goose-shot", film, "--preview-json", "--" + renderer, *flags,
               "--stills", out, "--format", "pfm"]
    if renderer == "gpu":
        command.extend(["--backend", "wgpu"])
    start = perf_counter()
    run = sp.run(command, check=True, stdout=sp.PIPE)
    elapsed = (perf_counter() - start) * 1000
    setup, *frames = map(json.loads, run.stdout.splitlines())
    backend = setup["backend"]
    if renderer == "gpu":
        assert backend == "wgpu-hardware"
    else:
        assert backend == "cpu"
    for row in frames:
        assert row["event"] == "frame" and row["backend"] == backend
        del row["path"]
    return dict(setup=setup, wall_ms=elapsed, frames=frames)


def pixels(path):
    header, size, scale, data = path.read_bytes().split(b"\n", 3)
    assert header == b"PF" and float(scale) == -1
    assert len(data) == 12 * math.prod(map(int, size.split()))
    return size, memoryview(data).cast("f")


def compare(a, b):
    size, left = pixels(a)
    other, right = pixels(b)
    assert size == other
    total = peak = outliers = 0
    for i in range(0, len(left), 3):
        x = abs(left[i] - right[i])
        y = abs(left[i+1] - right[i+1])
        z = abs(left[i+2] - right[i+2])
        total += x + y + z
        peak = max(peak, x, y, z)
        outliers += max(x, y, z) > 1/255
    assert math.isfinite(total)
    return dict(mae=total/len(left), peak=peak, pixels=len(left)//3, above_1_over_255=outliers)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("film", nargs="?", default="orbit")
    parser.add_argument("--size", default="960x540")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--spp", type=int, default=4)
    parser.add_argument("--bounces", type=int, default=1)
    parser.add_argument("--frames", type=int, default=5)
    parser.add_argument("--first", type=int, default=10)
    parser.add_argument("--rounds", type=int, default=2)
    parser.add_argument("--set", action="append", default=[])
    args = parser.parse_args()
    if args.rounds < 1 or args.frames < 2:
        parser.error("Use at least one round and two frames so there is a warm sample.")
    flags = ["--size", args.size, "--jobs", str(args.jobs), "--spp", str(args.spp),
             "--bounces", str(args.bounces), "--seed", "191", "--exact",
             "--range", f"{args.first}:{args.first + args.frames - 1}"]
    for setting in args.set:
        flags.extend(["--set", setting])
    sp.run(["./goose-shot", "build", args.film], check=True, stdout=sp.DEVNULL)
    runs = {"gpu": [], "cpu": []}
    errors = []
    for i in range(args.rounds):
        order = list(runs)
        if i % 2:
            order.reverse()
        with tempfile.TemporaryDirectory(dir="build") as directory:
            for name in order:
                row = session(args.film, flags, name, Path(directory) / name)
                assert [f["frame"] for f in row["frames"]] == list(range(args.first, args.first + args.frames))
                runs[name].append(row)
            for record in row["frames"]:
                filename = f"f{record['frame']:06}.pfm"
                errors.append(compare(Path(directory) / "cpu" / filename, Path(directory) / "gpu" / filename))
    stats = {}
    for name, sessions in runs.items():
        stats[name] = dict(
            wall_ms=statistics.median(s["wall_ms"] for s in sessions),
            first_ms=statistics.median(s["frames"][0]["elapsed_ms"] for s in sessions),
            warm_ms=distribution([f["total_ms"] for s in sessions for f in s["frames"][1:]]))
    result = dict(settings=vars(args), runs=runs, errors=errors, timings=stats,
                  wall_ratio=stats["cpu"]["wall_ms"]/stats["gpu"]["wall_ms"],
                  warm_ratio=stats["cpu"]["warm_ms"]["median"]/stats["gpu"]["warm_ms"]["median"])
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
