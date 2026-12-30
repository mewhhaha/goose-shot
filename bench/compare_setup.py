#!/usr/bin/env python3
"""Compare the first exposure of two Goose builds using the same resolution and mesh."""

import argparse
import datetime
import json
import os
from pathlib import Path
import shutil
import statistics
import tempfile

from compare import identify, host, render


def measure(directory, mesh, builds, cpus, launches, width, height):
    shutil.copyfile(mesh, directory / "input.mesh")
    cases = []
    for spp in (1, 4):
        expected = dict(mode="rgb", spp=spp, width=width, height=height)
        case = dict(expected, cpus=cpus, mesh=identify(mesh), order=[], observations={})
        for i in range(launches):
            order = list(builds)
            if i % 2:
                order.reverse()
            case["order"].append(order)
            for name in order:
                args = argparse.Namespace(renderer=builds[name], trials=1, exact=False,
                                          width=expected["width"], height=expected["height"])
                record = render(args, "goose_shot", directory, cpus, expected)
                output = directory / "goose_shot.f32"
                if (record.get("jobs_requested", len(cpus)) != len(cpus)
                        or record["triangles"] != case.setdefault("triangles", record["triangles"])
                        or record["vertices"] != case.setdefault("vertices", record["vertices"])):
                    raise ValueError(f"{name} reported different geometry or worker count")
                if output.stat().st_size != expected["width"] * expected["height"] * 12:
                    raise ValueError(f"{name} produced the wrong buffer size")
                digest = identify(output)["sha256"]
                if digest != case.setdefault("buffer_sha256", digest):
                    raise ValueError(f"Different RGB output on {mesh}, {spp} samples, {name}, launch {i+1}")
                row = {k: record[k] for k in ("setup_ms", "warmup_ms", "first_frame_ms")}
                case["observations"].setdefault(name, []).append(row)
        medians = {}
        for name, rows in case["observations"].items():
            medians[name] = {k: statistics.median(row[k] for row in rows) for k in rows[0]}
        case["medians"] = medians
        case["first_frame_speedup"] = medians["before"]["first_frame_ms"] / medians["after"]["first_frame_ms"]
        cases.append(case)
    return cases


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("meshes", type=Path, nargs="+")
    parser.add_argument("--launches", type=int, default=8)
    parser.add_argument("--size", default="320x180", metavar="WIDTHxHEIGHT",
                        help="image dimensions (default %(default)s)")
    args = parser.parse_args()
    try:
        width, height = map(int, args.size.split("x"))
    except ValueError:
        parser.error("expected --size WIDTHxHEIGHT")
    if not (1 <= width <= 32768 and 1 <= height <= 32768 and width*height <= 33554432):
        parser.error("invalid size, limit 32768 per side and 33554432 total pixels")
    if args.launches < 1:
        parser.error("use at least one launch")
    cpus = sorted(os.sched_getaffinity(0))
    if not 1 <= len(cpus) <= 64:
        parser.error("use taskset to choose 1 to 64 CPUs")
    builds = {"before": args.before, "after": args.after}
    report = {"timestamp_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
              "host": host(), "executables": {k: identify(v) for k, v in builds.items()},
              "launches": args.launches, "runs": []}
    with tempfile.TemporaryDirectory() as tmp:
        for mesh in args.meshes:
            report["runs"].extend(measure(Path(tmp), mesh, builds, cpus, args.launches, width, height))
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
