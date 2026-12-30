"""Bake the Atelier arm via the film CLI and compare every tick in Godot 4."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess as sp
import tempfile


def check(render=False):
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    Path("build/tests").mkdir(exist_ok=True)
    reference = base / "gesture-test"
    film = base / "gesture"
    sp.run(["scripts/build", "tests/gesture.goose", reference], check=True)
    sp.run([reference, "--allow-files", ".", "--"], check=True)
    sp.run(["scripts/build", "examples/rig/gesture.goose", film], check=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder)
        for key, mask in [("skin", "8"), ("sleeve", "16")]:
            target = tmp / f"{key}.gsvat"
            sp.run([film, "--allow-files", ".", "--", "--set", f"mask={mask}",
                    "--export-vat", target, "--vat-substeps", "2"], check=True)
            print(key, target.stat().st_size, "bytes", flush=True)
        for name in ("goose_vat.gd", "goose_vat.gdshader"):
            shutil.copyfile(Path("engine/godot") / name, tmp / name)
        shutil.copyfile(Path(__file__).with_suffix(".gd"), tmp / "gesture.gd")
        shutil.copyfile("build/tests/gesture.bin", tmp / "gesture.bin")
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Atelier arm"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [os.environ.get("GODOT", "godot"), *mode, "--path", tmp, "--script", "res://gesture.gd"]
        if render:
            args.extend(["--", "--render"])
        sp.run(args, check=True, timeout=90)
        if render:
            for image in tmp.glob("gesture-*.png"):
                shutil.copyfile(image, base / image.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="also check the GPU silhouettes on a display")
    check(parser.parse_args().render)
