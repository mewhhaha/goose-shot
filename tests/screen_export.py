"""Check an ordered post chain, odd crops, sample timing and cache invalidation."""
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from cli import run
from png_reader import read_png

FUSE = "examples/game/fuse"
BASE = ["--size", "121x93", "--at", "f12", "--spp", "2"]


def read_linear(path):
    head, dims, order, data = path.read_bytes().split(b"\n", 3)
    w, h = map(int, dims.split())
    assert head == b"PF" and float(order) == -1
    return struct.unpack(f"<{w*h*3}f", data)


def verify(tmp):
    def linear(*options):
        dest = tmp / "frame.pfm"
        run(*BASE, "--still", dest, *options, film=FUSE)
        return read_linear(dest)

    bare = linear("--set", "flash=0", "--set", "outline=0")
    assert bare == linear("--set", "gain=0", "--set", "outline=0")
    ink = linear("--set", "flash=0")
    pulse = linear("--set", "outline=0")
    after = linear()
    before = linear("--set", "reverse=1")
    changed = 0
    for i, (x, y, z, a, b) in enumerate(zip(bare, ink, pulse, after, before)):
        assert abs(a-(y+z-x)) < 2e-6, (i, x, y, z, a)
        assert abs(b-(y if y != x else z)) < 2e-6, i
        changed += abs(a-b) > 0.0001
    assert changed > 100 and ink != bare and pulse != bare
    print("order swapped", changed, "components as predicted")

    def png(*opts, channels=3):
        path = tmp / "crop.png"
        run(*BASE, "--still", path, *opts, film=FUSE)
        return read_png(path, channels)

    for flags, channels in [([], 3), (["--transparent", "--temporal", "3", "--shutter", "270"], 4)]:
        full = png(*flags, "--jobs", "1", channels=channels)
        assert full == png(*flags, "--jobs", "4", channels=channels)
        for x, y, w, h in [(35, 18, 61, 43), (0, 0, 46, 42), (73, 42, 48, 51), (36, 36, 1, 1)]:
            crop = png(*flags, "--crop", f"{x},{y},{w},{h}", "--jobs", "4", channels=channels)
            expected = [r[x*channels:(x+w)*channels] for r in full[y:y+h]]
            assert crop == expected, (flags, x, y, w, h)
    for name in ("normal", "depth", "albedo"):
        assert png("--pass", name) == png("--pass", name, "--set", "flash=0", "--set", "outline=0")


def plume(tmp):
    # The emitter and the opaque guard must use the same camera. Compare
    # their linear result with and without the medium to isolate its width.
    film = "examples/game/flare"
    dest = tmp / "flame.pfm"
    base = ["--at", "f13", "--set", "kind=2", "--size", "120x150",
            "--spp", "1", "--denoise", "0"]

    def render(active, *flags):
        run(*base, "--set", f"volume={active}", *flags, "--still", dest, film=film)
        return read_linear(dest)

    def span(*flags):
        off = render(0, *flags)
        on = render(1, *flags)
        x = [i//3 % 120 for i, (a, b) in enumerate(zip(off, on)) if abs(a - b) > 5e-5]
        return max(x) - min(x) + 1

    heights = ("1.04", "2.08", "4.16", "8.32")
    widths = [span("--ortho", h) for h in heights]
    assert all(abs(w - 2*next_w) <= 3 for w, next_w in zip(widths, widths[1:])), widths
    model = tmp / "burner.glb"
    run(*base, "--ortho", heights[2], "--export-camera", "--export", model, film=film)
    imported = ["--input", model, "--input-camera", "0"]
    assert span(*imported) == widths[2]
    assert span(*imported, "--fit") < widths[2]
    full = render(1, *imported)
    region = render(1, *imported, "--crop", "35,57,45,38")
    # PFM orders scanlines bottom first.
    expected = tuple(v for y in range(150-57-38, 150-57)
                     for v in full[3*(120*y+35):3*(120*y+35+45)])
    assert region == expected

    # Keep the burner fixed and clip the entire plume in front of or
    # behind a perspective camera's visible interval.
    model = tmp / "burner.gltf"
    run(*base, "--export-camera", "--export", model, film=film)
    scene = json.loads(model.read_bytes())
    imported = ["--input", model, "--input-camera", "0"]
    for near, far, visible in [(0.01, 100, True), (0.01, 1, False), (6, 100, False)]:
        lens = dict(aspectRatio=0.8, yfov=0.6, znear=near, zfar=far)
        scene["cameras"] = [dict(type="perspective", perspective=lens)]
        model.write_text(json.dumps(scene))
        assert (render(0, *imported) != render(1, *imported)) == visible
    print("plume widths", widths, "plus imported, fitted, cropped and perspective clip checks")


def clock(tmp):
    source = Path("tests/fixtures/screen_probe.goose")
    probe = tmp / "probe"
    subprocess.run(["scripts/build", source, probe], check=True)

    def invoke(*args, error=None):
        task = subprocess.run([probe, "--allow-files", ".", "--allow-fork", "--", "--at", "f3", *args],
                              capture_output=True, text=True)
        if error is None:
            assert task.returncode == 0, task
        else:
            assert task.returncode == 2 and error in task.stderr, task

    gain = Path("build/probe-gain.bin")
    gain.write_bytes(b"\x01")
    path = tmp / "sample.pfm"
    try:
        invoke("--still", path, "--temporal", "4", "--shutter", "360", "--crop", "5,2,4,3")
        p = read_linear(path)
        # PFM starts at the bottom of the crop. Four middle-of-interval
        # shutter samples at frame 3 average 0.35 seconds at ten fps.
        assert abs(p[0]-5.5/32) < 1e-6 and abs(p[1]-4.5/18) < 1e-6 and abs(p[2]-0.35) < 1e-6, p
        saved = path.read_bytes()
        model = tmp / "model.glb"
        model.write_bytes(b"existing")
        for mode, message in [(1, "missing is not registered"), (2, "wrong type for gain"),
                              (3, "has no implementation"), (4, "shutter sample 3/4")]:
            invoke("--still", path, "--export", model, "--set", f"mode={mode}",
                   "--temporal", "4", "--shutter", "360", error=message)
            assert path.read_bytes() == saved and model.read_bytes() == b"existing"
        invoke("--still", path, "--export", model, "--temporal", "4", "--shutter", "360")
        assert model.read_bytes()[:4] == b"glTF"
        invoke("--lint", "--set", "mode=2", error="wrong type for gain")
        files = ("--stills", tmp / "sequence", "--resume")
        invoke(*files, "--jobs", "1")
        frame = tmp / "sequence/f000003.png"
        data = frame.read_bytes()
        stamp = frame.stat().st_mtime_ns
        invoke(*files, "--jobs", "4")
        assert frame.stat().st_mtime_ns == stamp
        gain.write_bytes(b"\x02")
        invoke(*files, error="film, settings or pose changed")
        gain.write_bytes(b"\x01")
        changed = tmp / "changed.goose"
        changed.write_text(source.read_text().replace("return v(u,v0,", "return v(v0,u,"))
        subprocess.run(["scripts/build", changed, probe], check=True)
        invoke(*files, error="film, settings or pose changed")
        assert frame.read_bytes() == data and frame.stat().st_mtime_ns == stamp
    finally:
        gain.unlink(missing_ok=True)
    print("checked shutter time, missing and mistyped passes, rollback and resume signatures")


with tempfile.TemporaryDirectory(dir="build") as directory:
    tmp = Path(os.path.relpath(directory))
    verify(tmp)
    plume(tmp)
    clock(tmp)
