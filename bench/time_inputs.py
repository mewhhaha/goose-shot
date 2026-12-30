#!/usr/bin/env python3
"""Compare two Orbit executables on a 48-frame sequence with and without file inputs."""

import argparse
import datetime
import hashlib
import json
from pathlib import Path
import statistics
import subprocess as sp
import time

from compare import host, identify


MODELS = ("AnimatedCube.gltf", "BoxAnimated.glb", "BrainStem.glb", "Fox.glb", "MorphStressTest.glb")
DEPENDENCIES = ("AnimatedCube.bin", "AnimatedCube_BaseColor.png")
PAINT = Path("docs/gallery/orbit.png")
SKY = Path("docs/gallery/kinetic.png")
FRAMES = 48
HEADER = b"P6\n160 90\n255\n"
FRAME_BYTES = len(HEADER) + 160*90*3


def check_stream(data):
    if len(data) != FRAMES*FRAME_BYTES or not all(
            data.startswith(HEADER, i*FRAME_BYTES) for i in range(FRAMES)):
        raise ValueError(f"expected {FRAMES} complete 160x90 RGB frames")
    return hashlib.sha256(data).hexdigest()


def measure(programs, launches, name, inputs, render):
    args = [*inputs, "--range", f"0:{FRAMES-1}"]
    if render:
        args += ["--size", "160x90", "--spp", "1", "--jobs", "1", "--pipe", "--quiet"]
    else:
        args += ["--lint"]
    rows = {key: [] for key in programs}
    case = dict(name=name, mode="pipe" if render else "lint", args=args, times_ms=rows, order=[])
    commands = {key: [path.resolve(), "--allow-files", ".", "--", *args] for key, path in programs.items()}
    for i in range(launches):
        order = list(commands)
        if i % 2:
            order.reverse()
        case["order"].append(order)
        for key in order:
            start = time.perf_counter_ns()
            data = sp.check_output(commands[key])
            elapsed = (time.perf_counter_ns() - start) / 1e6
            if render:
                digest = check_stream(data)
                if digest != case.setdefault("stream_sha256", digest):
                    raise ValueError(f"different output for {name} on {key} launch {i+1}")
                if "distinct_frames" not in case:
                    case["distinct_frames"] = len({data[i:i+FRAME_BYTES] for i in range(0, len(data), FRAME_BYTES)})
            elif f"checked {FRAMES} frames".encode() not in data:
                raise ValueError(f"incomplete pose check for {name} on {key} launch {i+1}")
            rows[key].append(elapsed)
    medians = {k: statistics.median(values) for k, values in rows.items()}
    case["medians_ms"] = medians
    case["speedup"] = medians["before"] / medians["after"]
    return case


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--models", type=Path, help="directory under the project with the five Khronos samples")
    parser.add_argument("--launches", type=int, default=5, help="launches per case and executable")
    args = parser.parse_args()
    if args.launches < 1:
        parser.error("use at least one launch")
    programs = {"before": args.before, "after": args.after}
    files = [PAINT, SKY]
    cases = []
    if args.models:
        try:
            models = args.models.resolve().relative_to(Path.cwd())
        except ValueError:
            parser.error("--models must be inside the current directory")
        files.extend(models / item for item in MODELS + DEPENDENCIES)
        for item in MODELS:
            cases.append((item, ["--input", str(models / item), "--clip", "0"], False))
    for name, inputs in (("textures", ["--map", f"0={PAINT}", "--environment", str(SKY)]),
                         ("control", [])):
        cases.extend((name, inputs, render) for render in (False, True))
    for path in [*programs.values(), *files]:
        if not path.is_file():
            parser.error(f"missing file {path}")
    report = {"timestamp_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
              "host": host(), "executables": {key: identify(path) for key, path in programs.items()},
              "inputs": [identify(path) for path in files], "frames": FRAMES, "launches": args.launches,
              "runs": [measure(programs, args.launches, *case) for case in cases]}
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
