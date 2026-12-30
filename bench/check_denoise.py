#!/usr/bin/env python3
"""Compare filtered previews with a higher-sample frame from the same film."""

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from compare import identify


def metrics(data, target):
    if not data or len(data) != len(target) or len(data) % 3:
        raise ValueError("RGB buffers must have identical, nonzero dimensions")
    delta = [abs(a - b) for a, b in zip(data, target)]
    mse = sum(d * d for d in delta) / len(delta)
    return {
        "mae": sum(delta) / len(delta),
        "rmse": math.sqrt(mse),
        "psnr_db": 10 * math.log10(255 ** 2 / mse) if mse else None,
        "max_abs": max(delta),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--film", type=Path, default=Path("build/celadon"))
    parser.add_argument("--frame", type=int, default=57)
    parser.add_argument("--bounces", type=int, default=5)
    parser.add_argument("--jobs", type=int, default=min(4, len(os.sched_getaffinity(0))))
    args = parser.parse_args()
    if args.frame < 0 or not 1 <= args.jobs <= 64 or not 1 <= args.bounces <= 64:
        parser.error("use a nonnegative frame and 1 to 64 bounces and workers")
    film = args.film.resolve()
    out = {
        "executable": {"path": str(args.film), "sha256": identify(film)["sha256"]},
        "size": "640x360", "frame": args.frame, "bounces": args.bounces, "seed": 191,
        "jobs": args.jobs, "units": "8-bit display RGB, peak 255",
    }
    path_root = Path("build")
    path_root.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path_root) as tmp:
        path = Path(tmp).resolve().relative_to(Path.cwd()) / "test.ppm"

        def plate(spp, strength, passes, tolerance):
            path.unlink(missing_ok=True)
            cmd = [film, "--allow-files", ".", "--allow-fork", "--", "--jobs", str(args.jobs),
                   "--at", f"f{args.frame}", "--size", out["size"], "--seed", "191",
                   "--bounces", str(args.bounces), "--spp", str(spp), "--denoise", str(strength),
                   "--denoise-passes", str(passes), "--denoise-range", str(tolerance),
                   "--shutter", "0", "--still", path]
            subprocess.run(cmd, check=True, stdout=sys.stderr)
            frame = path.read_bytes()
            header = b"P6\n640 360\n255\n"
            if not frame.startswith(header) or len(frame) != len(header) + 640 * 360 * 3:
                raise ValueError("expected a complete 640x360 RGB8 binary PPM")
            info = {"spp": spp, "strength": strength, "passes": passes, "range": tolerance,
                    "ppm_sha256": hashlib.sha256(frame).hexdigest()}
            return info, frame[len(header):]

        # A noisy finite reference can reward a filter that leaves noise in
        # place. Report both the raw and lightly filtered 128-sample targets.
        out["reference"], raw = plate(128, 0, 1, 0.2)
        out["filtered_reference"], filtered = plate(128, 0.95, 1, 0.2)
        out["previews"] = []
        for spp in (4, 16):
            for strength, passes, tolerance in [(0, 1, 0.2), (0.95, 1, 0.2), (0.95, 3, 0.3)]:
                row, data = plate(spp, strength, passes, tolerance)
                row["vs_reference"] = metrics(data, raw)
                row["vs_filtered_reference"] = metrics(data, filtered)
                out["previews"].append(row)
    print(json.dumps(out, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
