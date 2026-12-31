"""Check both Trace cat exports in Khronos glTF Validator, Godot and Blender."""

import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile

from check import HERE, VALIDATOR

sys.path.insert(0, str(HERE.parent))
from png_reader import read_png


def check():
    base = Path("build/trace-engine")
    base.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder).resolve()
        project, media = "docs/site/trace-cat.json", Path("docs/gallery/trace-cat.png")
        clay, painted = tmp / "clay.glb", tmp / "painted.glb"
        cli = ["./goose-shot", "trace", project]
        sp.run([*cli, "--out", clay], check=True)
        sp.run([*cli, "--media", media, "--project-colors", "--out", painted], check=True)
        sp.run(["node", HERE / "validate.cjs", VALIDATOR, clay, painted], check=True)

        # The preview reads the project and PNG independently of both GLBs.
        rgb = b"".join(read_png(media, 3))
        sp.run(["node", HERE / "trace_preview.mjs", project, tmp], input=rgb, check=True)
        (tmp / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Trace"\n')
        consumers = {
            "Godot": [os.getenv("GODOT", "godot"), "--headless", "--path", tmp,
                      "--script", HERE / "trace.gd"],
            "Blender": [os.getenv("BLENDER", "blender"), "-b", "--factory-startup", "-t", "1",
                        "--python-exit-code", "1", "--python", HERE / "trace_blender.py", "--", tmp],
        }
        for name, args in consumers.items():
            # A script error can otherwise leave Godot running or exit successfully.
            result = sp.run(args, timeout=90, text=True, stdout=sp.PIPE, stderr=sp.STDOUT)
            print(result.stdout, end="")
            result.check_returncode()
            if "ERROR:" in result.stdout or f"Trace {name} passed" not in result.stdout.splitlines():
                raise RuntimeError(f"No clean Trace result from {name}")


if __name__ == "__main__":
    check()
