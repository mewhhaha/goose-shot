"""Blender to Goose to Godot, then back to the Blender compositor."""
import argparse
import json
from math import dist
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile
import zipfile

from check import HERE, VALIDATOR

sys.path.insert(0, str(HERE.parent))
from layers_export import EXR, MATERIAL, OBJECT

BASE = Path("build/rescue")
GAME = Path("examples/game")
COMPOSITE = BASE / "compositor"


def blender(script, *args):
    sp.run([os.environ.get("BLENDER", "blender"), "-b", "--factory-startup", "--python-exit-code", "1",
            "--python", script, "--", *args], check=True)


def optics():
    source = json.loads((BASE / "source.json").read_text())
    reference = json.loads((BASE / "poses.json").read_text())
    assert len(source) == len(reference) == 49
    errors = {key: max(dist(a[key], b[key]) for a, b in zip(source, reference))
              for key in ("eye", "direction", "wake", "target")}
    print("Maximum Blender to Goose differences", errors)
    assert max(errors.values()) < 2e-5
    assert reference[0]["drops"] == reference[11]["drops"] == reference[48]["drops"] == 0
    assert reference[12]["drops"] == reference[17]["drops"] == 144
    assert dist(source[0]["eye"], source[-1]["eye"]) > 2


def plate(rig):
    # Directly seek to frame 17 in the film. The standalone export must
    # match the plate produced while recording the full sequence.
    film = BASE / "film"
    sp.run(["scripts/build", GAME / "breakwater.goose", film], check=True)
    with tempfile.TemporaryDirectory(dir=BASE) as folder:
        root = Path(folder)
        (root / GAME).mkdir(parents=True)
        shutil.copyfile(rig, root / GAME / "breakwater.glb")
        sp.run([film.resolve(), "--allow-files", ".", "--allow-fork", "--", "--at", "f17",
                "--layers", "beauty,depth,object,material", "--matte-pairs", "2",
                "--spp", "4", "--still", "direct.exr"], cwd=root, check=True)
        assert (root / "direct.exr").read_bytes() == (BASE / "impact.exr").read_bytes()


def composite():
    source = BASE / "impact.exr"
    COMPOSITE.mkdir(exist_ok=True)
    blender(HERE / "layers_blender.py", "breakwater", source, COMPOSITE)
    plate = EXR(source)
    assert (plate.width, plate.height, len(plate.channels)) == (512, 288, 21)

    def image(name):
        return EXR(COMPOSITE / (name + "0001.exr")).channels

    spray = plate.matte(OBJECT, "Spray")
    buoy = plate.matte(OBJECT, "Lifebuoy")
    canvas = plate.matte(MATERIAL, "Canvas")
    orange = plate.matte(MATERIAL, "Tangerine")
    assert spray == image("spray")["R"] and buoy == image("buoy")["R"] and canvas == image("canvas")["R"]
    assert all(whole == tape+paint for whole, tape, paint in zip(buoy, canvas, orange))
    protected = [i for i, weight in enumerate(buoy) if weight == 1]
    mixed = sum(1 for a, b in zip(spray, buoy) if a > 0 and b > 0)
    assert len(protected) > 12000 and mixed > 100 and sum(spray) > 2000
    haze = image("haze")["R"]
    depth = plate.channels["ViewLayer.Depth.Z"]
    assert all(abs(amount - min(1.0, max(0.0, (z-3.2)*0.48))) < 1e-6 for amount, z in zip(haze, depth))
    assert sum(a > 0.1 for a in haze) > 20000
    original = image("original")
    tint = image("tint")
    fog = image("fog")
    for channel, gain, sky in zip("RGB", (0.95, 0.30, 0.07), (0.23, 0.44, 0.61)):
        assert original[channel] == plate.channels[f"ViewLayer.Combined.{channel}"]
        assert all(original[channel][i] == fog[channel][i] for i in protected)
        for i, value in enumerate(original[channel]):
            warm = value + spray[i]*gain
            assert abs(tint[channel][i]-warm) < 2e-6
            assert abs(fog[channel][i]-(warm*(1-haze[i]) + haze[i]*sky)) < 2e-6
    print(f"Blender EXR masks match, {len(protected)} protected and {mixed} overlapping pixels")


def godot(render):
    # Exercise exactly what a game developer downloads, including the UI.
    with tempfile.TemporaryDirectory(dir=BASE) as folder:
        project = Path(folder)
        with zipfile.ZipFile(BASE / "breakwater.zip") as bundle:
            assert set(bundle.namelist()) == {
                "project.godot", "breakwater.tscn", "timeline.gd", "breakwater.gd",
                "goose_vat.gd", "goose_vat.gdshader", "LICENSE", "harbor.glb",
                "tube.gsvat", "canvas.gsvat", "sea.gsvat", "foam.r8",
            }
            bundle.extractall(project)
        shutil.copyfile(HERE / "breakwater.gd", project / "check.gd")
        shutil.copyfile(BASE / "poses.json", project / "poses.json")
        args = [os.environ.get("GODOT", "godot"), "--path", project, "--fixed-fps", "24", "--script", "res://check.gd"]
        if render:
            args += ["--audio-driver", "Dummy", "--resolution", "64x64", "--disable-vsync", "--", "--render"]
        else:
            args += ["--headless", "--"]
        bad = project / "broken"
        bad.mkdir()
        for name in ("harbor.glb", "tube.gsvat", "canvas.gsvat", "sea.gsvat"):
            shutil.copyfile(project / name, bad / name)
        (bad / "foam.r8").write_bytes((project / "foam.r8").read_bytes()[:-1])
        result = sp.run([*args, "res://broken"], capture_output=True, text=True, timeout=100)
        print(result.stdout, end="")
        if result.returncode or "ERROR:" in result.stderr or "Breakwater playback passed" not in result.stdout:
            raise SystemExit(result.stderr or "Godot exited before completing comparison")
        for image in project.glob("godot-*.png"):
            shutil.copyfile(image, BASE / image.name)


def check(render):
    BASE.mkdir(parents=True, exist_ok=True)
    rig = BASE / "rig.glb"
    blender(GAME / "breakwater_rig.py", rig, BASE / "source.json")
    sp.run([sys.executable, "scripts/breakwater_game.py", "--rig", rig,
            "--zip", BASE / "breakwater.zip"], check=True)
    sp.run(["node", HERE / "validate.cjs", VALIDATOR, GAME / "breakwater.glb", rig, BASE / "game/harbor.glb"], check=True)
    optics()
    plate(rig)
    composite()
    godot(render)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="capture actual Godot Compatibility shader playback")
    check(parser.parse_args().render)
