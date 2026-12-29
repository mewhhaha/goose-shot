#!/usr/bin/env python3
"""Check RGB buffers from two paired runs, one of them with --exact."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import sys


def differences(left, right):
    if left.stat().st_size != right.stat().st_size or left.stat().st_size % 12:
        raise ValueError(f"{left} and {right} must have the same number of RGB pixels")
    lhs = hashlib.sha256()
    rhs = hashlib.sha256()
    count = different = 0
    peak = total = squares = 0.0
    pixel = struct.Struct("<fff")
    with left.open("rb") as a, right.open("rb") as b:
        while True:
            x, y = a.read(65536 * 12), b.read(65536 * 12)
            if not x:
                break
            lhs.update(x)
            rhs.update(y)
            for p, q in zip(pixel.iter_unpack(x), pixel.iter_unpack(y)):
                dr, dg, db = abs(p[0]-q[0]), abs(p[1]-q[1]), abs(p[2]-q[2])
                if not math.isfinite(dr+dg+db):
                    raise ValueError(f"nonfinite color at pixel {count}")
                peak = max(peak, dr, dg, db)
                total += dr+dg+db
                squares += dr*dr+dg*dg+db*db
                different += (max(p) > 0.0001) != (max(q) > 0.0001)
                count += 1
    if not count:
        raise ValueError("empty RGB buffers")
    return {"pixels": count, "max_abs": peak, "mae": total/(count*3),
            "rmse": math.sqrt(squares/(count*3)), "mask_differences": different,
            "default_sha256": lhs.hexdigest(), "exact_sha256": rhs.hexdigest()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("default", type=Path, help="directory from --save-images")
    parser.add_argument("exact", type=Path, help="directory from --exact --save-images")
    parser.add_argument("--max-error", type=float, help="fail if any absolute channel error exceeds this")
    args = parser.parse_args()
    if args.max_error is not None and not (math.isfinite(args.max_error) and args.max_error >= 0):
        parser.error("--max-error must be finite and nonnegative")
    try:
        cases = sorted(p.name for p in args.default.glob("goose_shot-rgb-*.f32"))
        if not cases or cases != sorted(p.name for p in args.exact.glob("goose_shot-rgb-*.f32")):
            parser.error("expected matching sets of Goose Shot RGB files")
        report = {name: differences(args.default / name, args.exact / name) for name in cases}
    except (OSError, ValueError, struct.error) as error:
        parser.error(str(error))
    print(json.dumps(report, indent=2, allow_nan=False))
    if args.max_error is not None and any(r["max_abs"] > args.max_error for r in report.values()):
        print("A color difference exceeds the requested tolerance.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
