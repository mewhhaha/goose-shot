"""Decode the CLI's actual sample textures in Godot 4. Optionally draw them."""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import tempfile


def check(render=False):
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    Path("build/tests").mkdir(exist_ok=True)
    sp.run(["scripts/build", "tests/vat.goose", base / "vat"], check=True)
    sp.run([base / "vat", "--allow-files", ".", "--"], check=True)
    sp.run(["scripts/build", "examples/bonbon.goose", base / "bonbon"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder)
        for key, steps in [("bonbon", "1"), ("fine", "4")]:
            sp.run([base / "bonbon", "--allow-files", ".", "--", "--export-vat",
                    tmp / f"{key}.gsvat", "--vat-substeps", steps], check=True)
        for name in ("goose_vat.gd", "goose_vat.gdshader"):
            shutil.copyfile(Path("engine/godot") / name, tmp / name)
        shutil.copyfile(Path(__file__).with_suffix(".gd"), tmp / "vat.gd")
        shutil.copyfile("build/tests/vat-reference.bin", tmp / "vat-reference.bin")
        shutil.copyfile("build/tests/vat-cloth.gsvat", tmp / "cloth.gsvat")
        shutil.copyfile("build/tests/vat-travel.gsvat", tmp / "travel.gsvat")
        raw = Path("build/tests/vat-safe.gsvat").read_bytes()
        (tmp / "short.gsvat").write_bytes(raw[:-1])
        for name, offset, value in [("order", 76, 91), ("index", 152, 99), ("normal", 320, 0x7FC00000),
                                    ("bounds", 32, 0xC1200000), ("position_w", 188, 0), ("normal_w", 332, 1 << 30)]:
            malformed = bytearray(raw)
            struct.pack_into("<I", malformed, offset, value)
            (tmp / f"{name}.gsvat").write_bytes(malformed)
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="VAT playback"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [os.environ.get("GODOT", "godot"), *mode, "--path", tmp, "--script", "res://vat.gd"]
        if render:
            args.extend(["--", "--render"])
        sp.run(args, check=True, timeout=90)
        if render:
            for image in tmp.glob("vat-*.png"):
                shutil.copyfile(image, base / image.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="render the actual spatial shader on a display")
    check(parser.parse_args().render)
