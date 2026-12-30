"""Bake all three plumes and verify Godot playback and EXR agreement."""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import tempfile


def exr_check(path):
    raw = path.read_bytes()
    magic, version, width, height, count, fps = struct.unpack_from("<4s5I", raw)
    assert (magic, version, width, height, count, fps) == (b"GSVL", 1, 128, 128, 41, 20)
    stride = 16 * width * height
    assert len(raw) == 24 + stride * count
    clear = struct.pack("<4f", 0, 0, 0, 1) * (width * height)
    assert raw[24 : 24 + stride] == clear == raw[-stride:]
    exr = path.with_suffix(".exr").read_bytes()
    assert struct.unpack_from("<II", exr) == (20000630, 2)
    for channel in b"ABGR":
        assert b"ViewLayer.Combined." + bytes([channel, 0]) in exr
    # Compare every pixel of the uncompressed planar EXR with frame 13.
    first = len(exr) - (8 + width * 16) * height
    for y in range(height):
        offset = first + y * (8 + width * 16)
        assert struct.unpack_from("<II", exr, offset) == (y, width * 16)
        line = 24 + stride * 13 + y * width * 16
        for x in range(width):
            red, green, blue, t = struct.unpack_from("<4f", raw, line + 16 * x)
            for i, value in enumerate((1 - t, blue, green, red)):
                index = offset + 8 + 4 * (i * width + x)
                assert exr[index : index + 4] == struct.pack("<f", value)


def fixtures(tmp):
    # Pure emission, pure attenuation and two mixed contributions.
    row = struct.pack("<16f", 0.3, 0.2, 0.1, 1, 0, 0, 0, 0.5,
                      0.15, 0.04, 0, 0.4, 0.1, 0.2, 0.1, 0)
    tiny = struct.pack("<4s5I", b"GSVL", 1, 4, 4, 1, 20) + row * 4
    (tmp / "add.gsvol").write_bytes(tiny)
    (tmp / "short.gsvol").write_bytes(tiny[:-1])
    for name, offset, value in [("magic", 0, 0), ("version", 4, 2), ("size", 8, 1 << 31),
                                ("count", 16, 0), ("fps", 20, 0), ("nan", 24, 0x7FC00000),
                                ("negative", 28, 0xBF800000), ("transmission", 36, 0x40000000)]:
        malformed = bytearray(tiny)
        struct.pack_into("<I", malformed, offset, value)
        (tmp / f"{name}.gsvol").write_bytes(malformed)


def check(render=False, demo=False, once=False):
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    sp.run(["scripts/build", "bench/flare.goose", base / "bake-flare"], check=True)
    sp.run([base / "bake-flare", "--allow-files", ".", "--"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder)
        for label in ("smoke", "dust", "flame"):
            path = Path(f"build/{label}.gsvol")
            exr_check(path)
            shutil.copyfile(path, tmp / path.name)
        fixtures(tmp)
        for name in ("goose_volume.gd", "goose_volume.gdshader", "volume_demo.gd"):
            shutil.copyfile(Path("engine/godot") / name, tmp / name)
        shutil.copyfile(Path(__file__).with_suffix(".gd"), tmp / "volume.gd")
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Volume playback"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        if demo:
            args = [os.environ.get("GODOT", "godot"), "--audio-driver", "Dummy",
                    "--path", tmp, "--script", "res://volume_demo.gd"]
            if once:
                args.extend(["--", "--once"])
            sp.run(args, check=True, timeout=60 if once else None)
            return
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [os.environ.get("GODOT", "godot"), *mode, "--path", tmp, "--script", "res://volume.gd"]
        if render:
            args.extend(["--", "--render"])
        sp.run(args, check=True, timeout=90)
        if render:
            for image in tmp.glob("volume-*.png"):
                shutil.copyfile(image, base / image.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--render", action="store_true", help="compare the canvas shader against linear composition")
    mode.add_argument("--demo", action="store_true", help="open the interactive three-clip Godot demo")
    parser.add_argument("--once", action="store_true", help="exit the demo at the end of one loop")
    args = parser.parse_args()
    check(args.render, args.demo, args.once)
