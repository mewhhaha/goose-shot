#!/usr/bin/env python3
"""Replay Goose Shot cases from saved CPU comparisons and check every float byte."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from check_speed import cases
from compare import identify


def replay(renderer, report):
    if not report["runs"] or not isinstance(report["goose_interpolation"], bool):
        raise ValueError("expected render cases and a choice of interpolation")
    for mode in {row["mode"] for row in report["runs"]}:
        if mode not in ("depth", "rgb", "lambert"):
            raise ValueError(f"unknown pass {mode}")
        list(cases(report, mode))

    mesh = report["mesh"]
    path = Path(mesh["path"]).resolve()
    if Path.cwd() not in path.parents or not path.is_file():
        raise ValueError(f"expected a mesh under the current directory at {path}")
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / "input.mesh"
        shutil.copyfile(path, source)
        if identify(source)["sha256"] != mesh["sha256"]:
            raise ValueError(f"mesh differs from the measured input at {path}")
        for row in report["runs"]:
            src = row["goose_shot"]
            width, height, samples = src["width"], src["height"], row["spp"]
            jobs, mode = row["cores"], row["mode"]
            label = f"{width}x{height} {jobs} jobs {mode} {samples} spp"
            output = root / "image.f32"
            output.unlink(missing_ok=True)
            cmd = [renderer, "--allow-files", ".", "--allow-fork", "--", mode, source.name,
                   output.name, str(width), str(height), str(samples), "1", str(jobs)]
            if not report["goose_interpolation"]:
                cmd.append("--exact")
            result = subprocess.run(cmd, cwd=root, check=True, stdout=subprocess.PIPE)
            actual = json.loads(result.stdout)
            keys = ("mode", "width", "height", "spp", "vertices", "triangles")
            if any(actual[k] != src[k] for k in keys) or actual["jobs_requested"] != jobs:
                raise ValueError(f"unexpected render settings for {label}")
            if output.stat().st_size != width * height * (4 if mode == "depth" else 12):
                raise ValueError(f"unexpected output size for {label}")
            yield label, identify(output)["sha256"], src["buffer_sha256"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", nargs="+", type=Path, help="passing compare.py reports")
    parser.add_argument("--renderer", type=Path, default=Path("build/render"),
                        help="local Goose Shot renderer to check (default %(default)s)")
    args = parser.parse_args()
    passed = count = 0
    for report in args.reports:
        try:
            for label, digest, expected in replay(args.renderer.resolve(), json.loads(report.read_bytes())):
                ok = digest == expected
                count += 1
                passed += ok
                status = "PASS" if ok else f"DIFF {digest} expected {expected}"
                print(report.name, label, status, flush=True)
        except (OSError, KeyError, TypeError, ValueError, OverflowError, subprocess.CalledProcessError) as err:
            parser.error(f"{report} ({err})")
    print(f"{passed}/{count} linear buffers matched")
    return 0 if count == passed else 1


if __name__ == "__main__":
    sys.exit(main())
