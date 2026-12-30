"""Rebuild Northbound, check its static GLB and optionally compare rendered Godot layers."""
import argparse
from array import array
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
OUT = Path("build/decals")
VALIDATOR = "2.0.0-dev.3.10"
CHANNELS = ["albedo", "roughness", "metallic", "normal", "emission"]


def linear(c):
    return c/12.92 if c <= .04045 else ((c+.055)/1.055)**2.4


TABLE = list(map(linear, (i/255 for i in range(256))))


def read(label, pose, mode):
    path = OUT / f"{label}-{pose}-{mode}"
    if label in ("goose", "lift", "shift", "roundtrip"):
        data = array("f")
        data.frombytes(path.with_suffix(".rgb").read_bytes())
        if sys.byteorder != "little":
            data.byteswap()
        assert len(data) == 256*256*3
        return data
    raw = path.with_suffix(".rgba").read_bytes()
    assert len(raw) == 256*256*4
    return array("f", (TABLE[x] for i, x in enumerate(raw) if i % 4 != 3))


def compare(label):
    total = mismatch = 0
    peak = 0
    worst = [0]*5
    for pose in range(4):
        # The albedo green channel is nonzero everywhere on this shield.
        ref = read("goose", pose, 1)
        got = read(label, pose, 1)
        a = {i for i in range(0, len(ref), 3) if ref[i+1] > 0}
        b = {i for i in range(0, len(got), 3) if got[i+1] > 0}
        mask = a & b
        assert len(mask) > 32000 and len(a ^ b) <= 10
        total += len(mask)
        mismatch += len(a ^ b)
        if pose == 0:
            # Both split UV columns run through the cream-colored breast.
            for x in (127,128):
                assert got[3*(166*256+x)] > .95
        if pose == 2:
            assert max(got) < .15, "paint on the back"
        for mode, name in enumerate(CHANNELS, 1):
            ref = read("goose", pose, mode)
            got = read(label, pose, mode)
            errors = [abs(ref[i+c]-got[i+c]) for i in mask for c in range(3)]
            mean = sum(errors)/len(errors)
            assert mean < .004, (label, pose, name, mean)
            assert max(errors) < (.018 if label == "live" or pose == 2 else .26)
            worst[mode-1] = max(worst[mode-1], mean)
            peak = max(peak, max(errors))
    print(label, "shared pixels", total, "coverage differences", mismatch,
          "peak", round(peak, 6), "worst channel means", [round(x, 6) for x in worst])


def update_checks():
    original = read("live", 0, 2)
    for label, source in [("off", "lift"), ("moved", "shift")]:
        ref = read(source, 0, 2)
        got = read(label, 0, 2)
        assert max(abs(x-y) for x,y in zip(got,ref)) < .012
        assert sum(abs(x-y) > .05 for x,y in zip(got,original)) > 200
    painted = read("repaint", 0, 1)
    start = 3*(166*256+127)
    assert math.dist(painted[start:start+3], list(map(linear, [.5,.2,.9]))) < .012


def bad_fixtures():
    for bad in ["fraction", "order", "mask", "alpha", "tiny", "axis", "unsupported", "version"]:
        data = json.loads((OUT / "live.decals.json").read_text())
        entry = data["receivers"][0]
        mark = entry["stack"][0]
        if bad == "fraction":
            entry["node"] = 1.5
        elif bad == "order":
            mark["order"] = 9
        elif bad == "mask":
            mark["mask"] = 96
        elif bad == "alpha":
            mark["channel"] = 3  # RGB image, no alpha plane
        elif bad == "tiny":
            mark["size"][0] = 1e-100
        elif bad == "axis":
            mark["up"] = mark["outward"]
        elif bad == "unsupported":
            entry["unsupported_godot"] = "alpha"
        else:
            data["version"] = 2
        (OUT / f"{bad}.decals.json").write_text(json.dumps(data))
        shutil.copyfile(OUT / "live.glb", OUT / f"{bad}.glb")


def check(render):
    OUT.mkdir(exist_ok=True, parents=True)
    subprocess.run(["scripts/build", HERE / "decals.goose", OUT / "study"], check=True)
    subprocess.run([OUT / "study", "--allow-files", ".", "--allow-fork", "--"], check=True)
    models = [OUT / f"{name}.glb" for name in ("live","partial","static")]
    subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, *models], check=True)
    before = [p.read_bytes() for p in models]
    compare("roundtrip")
    bad_fixtures()
    for path in [Path("engine/godot/goose_decals.gd"), Path("engine/godot/goose_decals.gdshader"), HERE/"decals.gd"]:
        shutil.copyfile(path, OUT/path.name)
    (OUT / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Decal integration"\n'
                                        '[rendering]\nrenderer/rendering_method="gl_compatibility"\n')
    args = [os.environ.get("GODOT","godot"), "--path", OUT, "--script", "res://decals.gd"]
    if render:
        for path in OUT.glob("*.rgba"):
            path.unlink()
        args += ["--audio-driver","Dummy","--resolution","64x64","--disable-vsync","--","--render"]
    else:
        args += ["--headless"]
    result = subprocess.run(args, text=True, capture_output=True, timeout=90)
    print(result.stdout, end="")
    if result.returncode or "ERROR:" in result.stderr or "Godot decal bindings passed" not in result.stdout:
        raise SystemExit(result.stderr or "Godot exited before completing comparison")
    if render:
        compare("live")
        compare("partial")
        update_checks()
    assert before == [p.read_bytes() for p in models]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="render editable shields and compare five passes")
    check(parser.parse_args().render)
