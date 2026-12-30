#!/usr/bin/env python3
"""Check Celadon batch timings and measure displayed errors across eight moving frames."""

import argparse
import json
import math
from pathlib import Path
import statistics
import subprocess

from check_celadon import decode
from check_denoise import metrics
from compare import identify

FRAMES = list(range(50, 58))
ENGINES = ("bloodshot", "goose_shot", "preview")


def verify(report, single):
    if report["frames"] != FRAMES or single["frame"] != FRAMES[-1]:
        raise ValueError("expected frames 50–57 and a separate frame 57")
    for field in ("executables", "sources", "workers", "samples_per_pixel", "bounces",
                  "goose_seed", "shutter_degrees", "goose_denoise", "preview_settings"):
        if report[field] != single[field]:
            raise ValueError(f"{field} changed between runs")
    trials = report["trials"]
    sizes = ("640x360", "1920x1080")
    for data in report, single:
        if [r["size"] for r in data["runs"]] != list(sizes):
            raise ValueError("expected both Celadon resolutions")
    for index, (row, old) in enumerate(zip(report["runs"], single["runs"])):
        if len(row["order"]) != trials:
            raise ValueError("unexpected number of batch launches")
        for t in range(trials):
            i = (t + index) % len(ENGINES)
            if row["order"][t] != list(ENGINES[i:] + ENGINES[:i]):
                raise ValueError("unexpected batch order")
        for engine in ENGINES:
            data = row[engine]
            times, hashes = data["wall_s"], data["png_sha256"]
            if len(times) != trials or not times or not all(t > 0 and math.isfinite(t) for t in times):
                raise ValueError(f"{engine} has missing or invalid observations")
            duration = statistics.median(times)
            if duration != data["median_s"] or duration / len(FRAMES) != data["seconds_per_frame"]:
                raise ValueError(f"{engine} timings disagree with observations")
            if (len(hashes) != trials or not data["identical_repeats"] or
                    any(h != hashes[0] for h in hashes) or len(hashes[0]) != len(FRAMES) or
                    len(set(hashes[0])) != len(FRAMES)):
                raise ValueError(f"{engine} produced a different or incomplete sequence")
            if any(h != hashes[0][-1] for h in old[engine]["png_sha256"]) or not old[engine]["png_sha256"]:
                raise ValueError(f"{engine} frame 57 differs from the standalone still")
        a, b, c = (row[engine]["median_s"] for engine in ENGINES)
        if (row["speedup"], row["preview_speedup_vs_bloodshot"],
                row["preview_speedup_vs_goose_shot"]) != (a/b, a/c, b/c):
            raise ValueError("speed ratios disagree with medians")


def change_error(prev, pixels, prev_ref, reference):
    # Subtract the same screen-space change in the high-sample render.
    # No warping or motion estimation. This also responds to edge detail.
    if not len(prev) == len(pixels) == len(prev_ref) == len(reference) or not pixels:
        raise ValueError("expected four matching RGB frames")
    total = sum(abs((b-a) - (d-c)) for a, b, c, d in zip(prev, pixels, prev_ref, reference))
    return total / len(pixels)


def errors(row, images, refs):
    results = []
    previous = {}
    for i, frame in enumerate(FRAMES):
        ref = refs / f"f{frame:06}.png"
        target = decode(ref, 640, 360)
        item = {"frame": frame, "reference_sha256": identify(ref)["sha256"]}
        for name in ("goose_shot", "preview"):
            path = images / f"{name}-640x360-f{frame}.png"
            if identify(path)["sha256"] != row[name]["png_sha256"][0][i]:
                raise ValueError(f"{path} differs from the timed image")
            pixels = decode(path, 640, 360)
            item[name] = metrics(pixels, target)
            if i:
                item[name]["change_mae"] = change_error(previous[name], pixels, previous["ref"], target)
            previous[name] = pixels
        previous["ref"] = target
        results.append(item)
    means = {}
    for name in ("goose_shot", "preview"):
        means[name] = {k: statistics.mean(f[name][k] for f in results if k in f[name])
                       for k in ("mae", "change_mae")}
    return dict(size=row["size"], units="display RGB bytes, 0 to 255", means=means, frames=results)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("move", type=Path, help="timing JSON with --sequence --include-preview")
    parser.add_argument("single", type=Path, help="single-frame timing JSON with --include-preview")
    parser.add_argument("--images", type=Path, help="--save-images directory for the sequence")
    parser.add_argument("--reference", type=Path, help="640x360 reference PNGs named f000050.png to f000057.png")
    args = parser.parse_args()
    if bool(args.images) != bool(args.reference):
        parser.error("supply --images and --reference together")
    try:
        move = json.loads(args.move.read_text())
        verify(move, json.loads(args.single.read_text()))
        if args.images:
            report = errors(move["runs"][0], args.images, args.reference)
            report["sequence_sha256"] = identify(args.move)["sha256"]
            print(json.dumps(report, indent=2, allow_nan=False))
        else:
            print("Both sizes matched the recorded medians, repeated sequences and individual frame 57 renders.")
    except (OSError, KeyError, TypeError, ValueError, IndexError, subprocess.CalledProcessError) as err:
        parser.error(str(err))


if __name__ == "__main__":
    main()
