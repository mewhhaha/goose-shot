#!/usr/bin/env python3
"""Check every selected case against a speed target in saved compare.py reports."""

import argparse
import json
import math
from pathlib import Path
import statistics
import sys


def times(record, trials, launches):
    samples = record["times_ms"]
    if not isinstance(samples, list) or not samples or len(samples) != trials * launches:
        raise ValueError("invalid number of trials")
    if any(not math.isfinite(t) or t <= 0 for t in samples):
        raise ValueError("invalid trial timings")
    starts = record["starts"] if launches > 1 else [record]
    if not isinstance(starts, list) or len(starts) != launches:
        raise ValueError("invalid number of first frames")
    first_frames = []
    for row in starts:
        if launches > 1 and row["buffer_sha256"] != record["buffer_sha256"]:
            raise ValueError("different output between launches")
        setup, warmup = row["setup_ms"], row["warmup_ms"]
        if min(setup, warmup) < 0 or not math.isfinite(setup + warmup) or setup + warmup <= 0:
            raise ValueError("invalid first frame time")
        first_frames.append(setup + warmup)
    median = statistics.median(samples)
    first = statistics.median(first_frames)
    if not math.isclose(median, record["median_ms"]) or not math.isclose(first, record["first_frame_ms"]):
        raise ValueError("recorded times disagree with raw observations")
    return median, first, first_frames


def cases(report, mode, per_launch=False):
    version = report["format_version"]
    if version not in (1, 2) or report["passed"] is not True:
        raise ValueError("expected a passing compare.py report")
    launches = report["launches"] if version == 2 else 1
    if not isinstance(launches, int) or (version == 2 and not 2 <= launches <= 1000):
        raise ValueError("invalid launch count for report version")
    trials = report["trials"]
    if type(trials) is not int or trials < 1:
        raise ValueError("invalid trial count")
    seen = False
    for run in report["runs"]:
        if run["mode"] != mode:
            continue
        seen = True
        a, b = run["bloodshot"], run["goose_shot"]
        if run["failures"] or not b["matches_first_cpu_count"]:
            raise ValueError("image checks failed")
        if any(a[k] != b[k] for k in ("width", "height", "mode", "spp", "vertices", "triangles")):
            raise ValueError("mismatched render settings")
        # Version 1 added jobs_requested when the timing loop became
        # part of the film CLI. Older reports still record CPU affinity.
        n = len(set(run["cpus"]))
        if mode != b["mode"] or run["spp"] != b["spp"] or run["cores"] != n or b.get("jobs_requested", n) != n:
            raise ValueError("mismatched case label")
        if version == 2:
            order = run["order"]
            if sorted(order) != ["bloodshot", "goose_shot"] or run["launch_orders"] != [
                    order if i % 2 == 0 else order[::-1] for i in range(launches)]:
                raise ValueError("expected alternating launch order")
        a_warm, a_first, a_starts = times(a, trials, launches)
        b_warm, b_first, b_starts = times(b, trials, launches)
        warm, first = a_warm / b_warm, a_first / b_first
        if not math.isclose(warm, run["speedup"]) or not math.isclose(first, run["first_frame_speedup"]):
            raise ValueError("recorded speedup disagrees with raw observations")
        label = f"{b['width']}x{b['height']}  {run['cores']} CPU  {mode}  {b['spp']} spp"
        if not per_launch:
            yield label, warm, first
            continue
        # compare.py appends each process's warm frames in launch order.
        # Compare corresponding launches even when the engines start in reverse.
        for i in range(launches):
            span = slice(i * trials, (i + 1) * trials)
            a_median = statistics.median(a["times_ms"][span])
            b_median = statistics.median(b["times_ms"][span])
            yield f"{label}  pair {i+1}/{launches}", a_median / b_median, a_starts[i] / b_starts[i]
    if not seen:
        raise ValueError(f"no {mode} cases")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", nargs="+", type=Path)
    parser.add_argument("--minimum", type=float, default=10.0, help="required speedup for every case (default 10)")
    parser.add_argument("--mode", choices=["depth", "rgb", "lambert"], default="rgb")
    parser.add_argument("--first-frame", action="store_true", help="test setup plus warm-up instead of median time")
    parser.add_argument("--per-launch", action="store_true", help="check the target separately for each pair of processes")
    args = parser.parse_args()
    if not math.isfinite(args.minimum) or args.minimum <= 0:
        parser.error("--minimum must be finite and positive")
    passed = count = 0
    print("Checking", "first frames" if args.first_frame else "warm medians", f"against {args.minimum:g}x")
    for path in args.reports:
        try:
            rows = list(cases(json.loads(path.read_text()), args.mode, args.per_launch))
        except (OSError, KeyError, TypeError, ValueError, OverflowError) as error:
            parser.error(f"{path} ({error})")
        for label, warm, first in rows:
            ratio = first if args.first_frame else warm
            ok = ratio >= args.minimum
            count += 1
            passed += ok
            print(f"{path.name}  {label}  {ratio:.4f}x  {'PASS' if ok else 'BELOW'}")
    unit = "launch pairs" if args.per_launch else "cases"
    print(f"{passed}/{count} {unit} reached the target")
    return 0 if passed == count else 1


if __name__ == "__main__":
    sys.exit(main())
