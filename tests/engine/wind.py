"""Check Godot wind attributes and optionally render the actual game shader."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from check import HERE, VALIDATOR


def check_wind(render=False):
    godot = os.environ.get("GODOT", "godot")
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    (base.parent / "tests").mkdir(exist_ok=True)
    subprocess.run(["scripts/build", "tests/wind.goose", "build/engine/wind"], check=True)
    subprocess.run(["build/engine/wind", "--allow-files", ".", "--"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(directory)
        for name in ("wind.glb", "wind.wind.bin", "wind.wind.json", "wind-probes.json"):
            shutil.copyfile(Path("build/tests") / name, tmp / name)
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, tmp / "wind.glb"], check=True)
        for name in ("goose_wind.gd", "goose_wind.gdshader"):
            shutil.copyfile(Path("engine/godot") / name, tmp / name)
        shutil.copyfile(HERE / "wind.gd", tmp / "wind.gd")
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Wind"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [godot, *mode, "--path", tmp, "--script", "res://wind.gd"]
        if render:
            args.extend(["--", "--render"])
        subprocess.run(args, check=True, timeout=60)
        if render:
            for image in tmp.glob("wind-*.png"):
                shutil.copyfile(image, base / image.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="use a display and check the rendered silhouette")
    check_wind(parser.parse_args().render)
