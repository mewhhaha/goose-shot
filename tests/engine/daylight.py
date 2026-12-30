"""Load an exported daylight series in Godot and optionally capture matching views."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from check import HERE, VALIDATOR


def check_daylight(render=False):
    godot = os.environ.get("GODOT", "godot")
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "bench/daylight.goose", "build/engine/daylight"], check=True)
    subprocess.run(["build/engine/daylight", "--allow-files", ".", "--allow-fork", "--"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(directory)
        for index in range(3):
            for ext in ("exr", "sky.json", "png"):
                name = f"daylight-{index}.{ext}"
                shutil.copyfile(Path("build") / name, tmp / name)
        shutil.copyfile(Path("build/daylight.glb"), tmp / "daylight.glb")
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, tmp / "daylight.glb"], check=True)
        for name in ("goose_daylight.gd", "goose_daylight.gdshader"):
            shutil.copyfile(Path("engine/godot") / name, tmp / name)
        shutil.copyfile(HERE / "daylight.gd", tmp / "daylight.gd")
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Daylight"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [godot, *mode, "--path", tmp, "--script", "res://daylight.gd"]
        if render:
            args.extend(["--", "--render"])
        subprocess.run(args, check=True, timeout=60)
        if render:
            shutil.copyfile(tmp / "comparison.jpg", base / "daylight.jpg")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="capture matching views with a display")
    check_daylight(parser.parse_args().render)
