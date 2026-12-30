#!/usr/bin/env python3
"""Measure unchanged nested film startup with and without the Goose Wasm cache."""

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile
import time

from compare import host, identify


ROOT = Path(__file__).resolve().parents[1]
FILMS = ("game/wayfinder", "rig/postmark", "fluid/pour")


def measure(name, pairs):
    env = dict(os.environ, GOOSEW_DAEMON="0")
    env.pop("SHOT_DEPS_FILE", None)
    env.pop("SHOT_WASM_CACHE", None)
    cmd = [ROOT / "goose-shot", name, "--info"]
    with tempfile.TemporaryDirectory() as tmp:
        if name == "rig/postmark":
            cue = Path("examples/rig/postmark.cues")
            (Path(tmp) / cue.parent).mkdir(parents=True)
            shutil.copyfile(ROOT / cue, Path(tmp) / cue)
        folder = Path(tmp) / "build"
        exe = folder / Path(name).name
        wasm = exe.with_suffix(".wasm")
        info = subprocess.check_output(cmd, cwd=tmp, env=env)
        stamp = exe.stat().st_ino
        hashes = [identify(f)["sha256"] for f in (exe, wasm)]
        cache = folder / ".goosew"
        if not cache.is_dir() or not any(cache.iterdir()):
            raise ValueError(f"{name} did not populate the compiler cache")
        launches = []
        for i in range(pairs):
            order = ("uncached", "cached") if i % 2 == 0 else ("cached", "uncached")
            times = {}
            for mode in order:
                options = env if mode == "cached" else dict(env, SHOT_WASM_CACHE="")
                start = time.perf_counter_ns()
                result = subprocess.check_output(cmd, cwd=tmp, env=options)
                times[mode] = (time.perf_counter_ns() - start) / 1e6
                if result != info or stamp != exe.stat().st_ino or hashes != [identify(f)["sha256"] for f in (exe, wasm)]:
                    raise ValueError(f"{name} changed results or rebuilt the executable during {mode} timing")
            launches.append(times)
        medians = {mode: statistics.median(row[mode] for row in launches) for mode in launches[0]}
        return {"film": name, "title": json.loads(info)["title"], "pairs_ms": launches,
                "median_ms": medians, "speedup": medians["uncached"] / medians["cached"],
                "info_sha256": hashlib.sha256(info).hexdigest(),
                "native_sha256": hashes[0], "wasm_sha256": hashes[1]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pairs", type=int, default=8)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("provide at least one pair")
    report = {"timestamp_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
              "host": host(), "pairs": args.pairs,
              "scope": "Launcher through --info, with unchanged native executables and no rendering",
              "runs": [measure(name, args.pairs) for name in FILMS]}
    print(json.dumps(report, indent=2))
