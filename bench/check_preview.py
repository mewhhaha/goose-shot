#!/usr/bin/env python3
"""Compare --preview, ordinary block sampling and optional full shading with gallery stills."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile

from check_celadon import decode
from check_denoise import metrics
from compare import identify

# Frame, resolution, gallery samples per pixel and bounce limit from scripts/gallery.
SHOTS = {
    "celadon": (57, 1920, 1080, 48, 5),
    "endgame": (29, 640, 360, 64, 2),
    "cascade": (40, 640, 360, 48, 2),
    "silk": (31, 640, 360, 64, 2),
    "tide": (0, 960, 540, 96, 2),
}
FILTER = ["--denoise", "0.95", "--denoise-range", "0.65", "--denoise-passes", "4"]
MODES = {
    "preview": ["--preview"],
    "manual": ["--spp", "4", "--shade-block", "4", *FILTER],
    "full": ["--spp", "4", "--shade-block", "1", *FILTER],
}


def plate(command, path, width, height):
    path.unlink(missing_ok=True)
    subprocess.run([*command, "--quiet", "--still", path], check=True, stdout=sys.stderr)
    header = f"P6\n{width} {height}\n255\n".encode()
    ppm = path.read_bytes()
    if not ppm.startswith(header) or len(ppm) != len(header) + width * height * 3:
        raise ValueError(f"expected a complete {width}x{height} RGB8 PPM")
    return ppm[len(header):]


def compare(name, modes, seeds, jobs, path):
    frame, width, height, spp, bounces = SHOTS[name]
    size = f"{width}x{height}"
    gallery = Path("docs/gallery") / f"{name}.png"
    target = decode(gallery, width, height)
    src = Path("examples") / f"{name}.goose"
    film = Path("build") / name
    subprocess.run(["scripts/build", src, film], check=True, stdout=sys.stderr)
    base = [film, "--allow-files", ".", "--allow-fork", "--", "--at", f"f{frame}",
            "--size", size, "--jobs", str(jobs), "--bounces", str(bounces), "--shutter", "0"]
    rows = {}
    report = {"film": name, "frame": frame, "size": size, "bounces": bounces,
              "reference": {**identify(gallery), "spp": spp}, "executable": identify(film),
              "modes": rows}
    for mode, flags in modes.items():
        cmd = [*base, *flags]
        info = json.loads(subprocess.check_output([*cmd, "--info"]))
        settings = {k: info[k] for k in ("spp", "shade_block", "balanced_preview")}
        if info["bounces"] != bounces or settings["spp"] != 4:
            raise ValueError(f"unexpected sampling defaults for {name} {mode}")
        # All three modes use the same filter. Only repeat a render when
        # the film reports distinct sampling or shading settings.
        same = next((k for k, row in rows.items() if row["settings"] == settings), None)
        if same:
            rows[mode] = {"same_as": same, **rows[same]}
            continue
        results = []
        for seed in seeds:
            print(f"{name} {mode} seed {seed}", file=sys.stderr)
            rgb = plate([*base, "--seed", str(seed), *flags], path, width, height)
            results.append({"seed": seed, "rgb_sha256": hashlib.sha256(rgb).hexdigest(),
                            **metrics(rgb, target)})
        mean = {k: statistics.fmean(r[k] for r in results) for k in ("mae", "rmse")}
        rows[mode] = {"settings": settings, "mean": mean, "samples": results}
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--films", nargs="+", choices=SHOTS, default=list(SHOTS))
    parser.add_argument("--seeds", nargs="+", type=int, default=[191, 7, 931, 633])
    parser.add_argument("--full", action="store_true", help="also shade every camera sample independently")
    parser.add_argument("--jobs", type=int, default=min(4, len(os.sched_getaffinity(0))))
    args = parser.parse_args()
    if not 1 <= args.jobs <= 64 or any(not 0 <= s < 2**32 for s in args.seeds):
        parser.error("use 1 to 64 workers and unsigned 32-bit seeds")
    if len(set(args.seeds)) != len(args.seeds) or len(set(args.films)) != len(args.films):
        parser.error("choose each seed and film once")
    modes = {k: v for k, v in MODES.items() if k != "full" or args.full}
    try:
        Path("build").mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir="build") as tmp:
            path = Path(tmp).resolve().relative_to(Path.cwd()) / "test.ppm"
            report = {"units": "8-bit display RGB, peak 255", "jobs": args.jobs, "flags": modes,
                      "shots": [compare(name, modes, args.seeds, args.jobs, path) for name in args.films]}
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
