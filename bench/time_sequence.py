#!/usr/bin/env python3
"""Time camera movement and static or animated geometry in two Goose builds."""

import argparse
import datetime
import json
from pathlib import Path

from compare import host, identify
from time_inputs import measure


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path, help="directory containing orbit and celadon binaries")
    parser.add_argument("after", type=Path, help="directory containing the corresponding updated binaries")
    parser.add_argument("model", type=Path, help="self-contained GLB under the project directory")
    parser.add_argument("--launches", type=int, default=6)
    args = parser.parse_args()
    if args.launches < 1:
        parser.error("use at least one launch")
    if args.model.suffix.lower() != ".glb" or not args.model.is_file():
        parser.error("provide a GLB model")
    try:
        model = args.model.resolve().relative_to(Path.cwd())
    except ValueError:
        parser.error("the model must be under the project directory")

    report = dict(timestamp_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                  host=host(), model=identify(model), launches=args.launches, executables={}, runs=[])
    for film in ("orbit", "celadon"):
        programs = {"before": args.before / film, "after": args.after / film}
        report["executables"][film] = {key: identify(path) for key, path in programs.items()}
        for source in ("authored", "imported"):
            flags = ["--bounces", "1", "--seed", "191"]
            if source == "imported":
                flags += ["--input", str(model), "--fit"]
            case = measure(programs, args.launches, f"{film}-{source}", flags, True)
            report["runs"].append(case)
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
