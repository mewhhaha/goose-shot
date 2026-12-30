"""Bake the same tree as a mesh, ring and depth atlas. Optionally compare real frames."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

from check import HERE, VALIDATOR


def check_impostors(render=False):
    base = Path("build/engine")
    target = base / "impostors"
    target.mkdir(exist_ok=True, parents=True)
    subprocess.run(["scripts/build", HERE.relative_to(Path.cwd()) / "impostors.goose",
                    base / "bake-orchard"], check=True)
    subprocess.run([base / "bake-orchard", "--allow-files", ".", "--allow-fork", "--"], check=True)
    subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, target / "orchard.glb"], check=True)
    for name in ("goose_impostor.gd", "goose_impostor.gdshader"):
        shutil.copyfile(Path("engine/godot") / name, target / name)
    shutil.copyfile(HERE / "impostors.gd", target / "impostors.gd")
    (target / "project.godot").write_text(
        'config_version=5\n[application]\nconfig/name="Impostors"\n'
        '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
    )
    args = [os.environ.get("GODOT", "godot"), "--path", target, "--script", "res://impostors.gd"]
    if render:
        args += ["--resolution", "64x64", "--audio-driver", "Dummy", "--disable-vsync", "--", "--render"]
    else:
        args.append("--headless")
    result = subprocess.run(args, text=True, capture_output=True, timeout=100)
    print(result.stdout, end="")
    if result.returncode or "ERROR:" in result.stderr or "Godot impostors passed" not in result.stdout:
        raise SystemExit(result.stderr or "Godot exited before completing the comparison")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="compare silhouettes and benchmark using a real display")
    check_impostors(parser.parse_args().render)
