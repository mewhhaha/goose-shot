#!/usr/bin/env python3
"""Check that reversing the lamp's 70 roots preserves its fitted frame.

Run with python3 bench/check_fit.py from a checkout with the pinned compilers.
"""
import json
from pathlib import Path
import subprocess


def shot(*args):
    subprocess.run(["./goose-shot", *args], check=True)


def main():
    out = Path("build/fit-order")
    out.mkdir(parents=True, exist_ok=True)
    file = out / "lamp.gltf"
    shot("kinetic", "--at", "f18", "--export", file)
    scene = json.loads(file.read_text())
    roots = scene["scenes"][scene["scene"]]["nodes"]
    # Omit only the studio cove from both fits. Its 24 m span would set
    # the scale. All lamp transforms, geometry and materials stay fixed.
    assert len(roots) == 71 and scene["nodes"][roots[-1]]["mesh"] == 70
    roots.pop()
    frames = []
    for order in ["original", "reversed"]:
        path = out / (order + ".gltf")
        path.write_text(json.dumps(scene, separators=(",", ":")))
        view = ["kinetic", "--at", "f18", "--input", path, "--fit", "--size", "384x320"]
        shot(*view, "--lint")
        shot(*view, "--qa", "--qa-margin", "2", "--qa-strict")
        frames.append(path.with_suffix(".png"))
        shot(*view, "--spp", "24", "--bounces", "2", "--jobs", "1", "--still", frames[-1])
        roots.reverse()
    shot("compare", *frames, "--tolerance", "0", "--max-fraction", "0")


if __name__ == "__main__":
    main()
