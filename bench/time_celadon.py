#!/usr/bin/env python3
"""Measure a fresh process through a finished PNG from both Celadon films."""

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import struct
import subprocess
import sys
import tempfile
import time

from compare import host, identify


SEED = 191
PREVIEW_BLOCK = 4
DENOISE = {
    "goose_shot": {"strength": 0.95, "passes": 3, "range": 0.3},
    "preview": {"strength": 0.95, "passes": 4, "range": 0.65},
}


def run(engine, root, size, jobs, trial, save):
    goose = engine in DENOISE
    executable = "build/celadon" if goose else "target/celadon"
    env = {k: v for k, v in os.environ.items() if not k.startswith("BLOODSHOT_")}
    base = "build" if goose else "target"
    with tempfile.TemporaryDirectory(dir=root / base) as tmp:
        path = Path(tmp).resolve() / "frame.png"
        cmd = [executable]
        if goose:
            cmd.extend(["--allow-files", ".", "--allow-fork", "--", "--jobs", str(jobs),
                        "--seed", str(SEED), "--shutter", "0"])
            if engine == "preview":
                cmd.append("--preview")
            else:
                denoise = DENOISE[engine]
                cmd.extend(["--spp", "4", "--bounces", "5", "--denoise", str(denoise["strength"]),
                            "--denoise-range", str(denoise["range"]), "--denoise-passes", str(denoise["passes"])])
        else:
            env.update(BLOODSHOT_TRACE="cpu", BLOODSHOT_SPP="4", BLOODSHOT_BOUNCES="5")
            cmd.extend(["--scale", "1", "--shutter-deg", "0"])
        cmd.extend(["--at", "f57", "--size", size, "--still", str(path.relative_to(root))])
        start = time.perf_counter_ns()
        subprocess.run(cmd, cwd=root, env=env, stdout=sys.stderr, check=True)
        elapsed = (time.perf_counter_ns() - start) / 1e9
        png = path.read_bytes()
        dimensions = tuple(map(int, size.split("x")))
        if (not png.startswith(b"\x89PNG\r\n\x1a\n") or len(png) < 33 or
                struct.unpack_from(">II", png, 16) != dimensions or not png.endswith(b"IEND\xaeB`\x82")):
            raise ValueError(f"{engine} did not produce a complete {size} PNG")
        digest = hashlib.sha256(png).hexdigest()
        if save and trial == 0:
            save.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, save / f"{engine}-{size}.png")
        print(f"{engine} {size} trial {trial + 1} took {elapsed:.3f} s", file=sys.stderr, flush=True)
        return elapsed, digest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bloodshot", type=Path, help="Bloodshot checkout containing target/celadon")
    parser.add_argument("--trials", type=int, default=3)
    parser.add_argument("--save-images", type=Path, help="copy the first PNG from each test")
    parser.add_argument("--include-preview", action="store_true",
                        help="also time the Goose Shot --preview lighting preset")
    args = parser.parse_args()
    jobs = len(os.sched_getaffinity(0))
    if not 1 <= jobs <= 32 or args.trials < 1:
        parser.error("use taskset to assign 1–32 CPUs and select at least one trial")
    roots = {"bloodshot": args.bloodshot.resolve(), "goose_shot": Path.cwd()}
    results = {
        "timestamp_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "host": host(), "frame": 57, "samples_per_pixel": 4, "bounces": 5, "workers": jobs,
        "trials": args.trials, "format": "PNG", "shutter_degrees": 0,
        "goose_denoise": DENOISE["goose_shot"],
        "scope": "Process start through finished still, including each film's own grade and filtering",
        "executables": {}, "sources": {}, "runs": [],
    }
    for engine, exe, src in [
        ("goose_shot", "build/celadon", "examples/celadon.goose"),
        ("bloodshot", "target/celadon", "src/examples/flagship/celadon.blood"),
    ]:
        for group, path in [("executables", exe), ("sources", src)]:
            results[group][engine] = {"path": path, "sha256": identify(roots[engine] / path)["sha256"]}

    if args.include_preview:
        info = json.loads(subprocess.check_output(["build/celadon", "--", "--preview", "--info"]))
        if (info["spp"], info["bounces"], info["shade_block"], info["balanced_preview"]) != (4, 5, PREVIEW_BLOCK, True):
            parser.error("unexpected lighting preset, check the film build")
        roots["preview"] = roots["goose_shot"]
        results["goose_seed"] = SEED
        results["preview_settings"] = {"shade_block": PREVIEW_BLOCK, "denoise": DENOISE["preview"],
                                       "balanced_preview": True, "preset": "--preview"}
        for group in ("executables", "sources"):
            results[group]["preview"] = results[group]["goose_shot"]

    engines = list(roots)
    for index, size in enumerate(("640x360", "1920x1080")):
        row = {"size": size, "order": []}
        for engine in roots:
            row[engine] = {"wall_s": [], "png_sha256": []}
        for trial in range(args.trials):
            # Rotate who starts each trial and offset the first run at the next size.
            start = (trial + index) % len(engines)
            names = engines[start:] + engines[:start]
            row["order"].append(names)
            for engine in names:
                elapsed, digest = run(engine, roots[engine], size, jobs, trial, args.save_images)
                row[engine]["wall_s"].append(elapsed)
                row[engine]["png_sha256"].append(digest)
        for engine in roots:
            data = row[engine]
            data["median_s"] = statistics.median(data["wall_s"])
            data["identical_repeats"] = len(set(data["png_sha256"])) == 1
        row["speedup"] = row["bloodshot"]["median_s"] / row["goose_shot"]["median_s"]
        if args.include_preview:
            preview = row["preview"]["median_s"]
            row["preview_speedup_vs_bloodshot"] = row["bloodshot"]["median_s"] / preview
            row["preview_speedup_vs_goose_shot"] = row["goose_shot"]["median_s"] / preview
        results["runs"].append(row)
    print(json.dumps(results, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
