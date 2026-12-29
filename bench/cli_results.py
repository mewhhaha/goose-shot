#!/usr/bin/env python3
"""Check the two standard 1080p CLI runs and print portable timing data."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import statistics
import struct

from compare import host, identify


def collect(log, root):
    text = log.read_text()
    directory = root / re.search(r"^output (.*)$", text, re.M)[1]
    result = {}
    groups = [
        ("cold build", 1),
        ("unchanged builds", 3),
        ("material edits", 3),
        ("lint", 3),
        ("still spp=1", 3),
        ("still spp=4", 3),
    ]
    for label, count in reversed(groups):
        text, found, block = text.rpartition("\n" + label + "\n")
        if not found:
            raise ValueError(f"{log} has no section {label}")
        values = re.findall(r"^elapsed ([\d.]+) cpu ([\d.]+) system ([\d.]+)$", block, re.M)
        if len(values) != count:
            raise ValueError(f"expected {count} observations in {log} for {label}")
        data = {field: list(map(float, samples)) for field, samples in
                zip(("wall_s", "user_s", "system_s"), zip(*values))}
        if label.startswith("still"):
            digest = re.search(r"^([0-9a-f]{64})  .*\.png$", block, re.M)
            if not digest:
                raise ValueError(f"{log} contains no PNG checksum for {label}")
            data["png_sha256"] = digest[1]
            for i in range(1, count + 1):
                file = directory / f"pottery-{label[-1]}-{i}.png"
                image = file.read_bytes()
                if not image.startswith(b"\x89PNG\r\n\x1a\n") or struct.unpack_from(">II", image, 16) != (1920, 1080):
                    raise ValueError(f"expected a 1920x1080 PNG at {file}")
                if hashlib.sha256(image).hexdigest() != digest[1]:
                    raise ValueError(f"pixel file mismatch at {file}")
        data["median_s"] = statistics.median(data["wall_s"])
        result[label] = data
    return dict(reversed(list(result.items())))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bloodshot", type=Path, help="Bloodshot checkout used for time-cli.sh")
    parser.add_argument("--bloodshot-log", type=Path, default="build/cli-bloodshot.log")
    parser.add_argument("--goose-log", type=Path, default="build/cli-goose.log")
    args = parser.parse_args()
    mesh = identify(Path("build/bloodshot/pottery.mesh"))
    if identify(args.bloodshot / "target/pottery.mesh")["sha256"] != mesh["sha256"]:
        parser.error("the two mesh files differ")
    if "size 1920x1080, jobs 4" not in args.goose_log.read_text().splitlines():
        parser.error("expected a standard four-worker Goose run")
    try:
        blood = collect(args.bloodshot_log, args.bloodshot)
        goose = collect(args.goose_log, Path("."))
    except (ValueError, OSError, TypeError) as error:
        parser.error(str(error))
    report = {"host": host(), "mesh": mesh, "width": 1920, "height": 1080, "jobs": 4,
              "bloodshot": blood, "goose_shot": goose,
              "speedup": {k: blood[k]["median_s"] / goose[k]["median_s"] for k in blood}}
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
