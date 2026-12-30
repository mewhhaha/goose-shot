"""Load a baked team shield in Godot and optionally compare its moving light in Cycles."""
import argparse
from copy import deepcopy
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import sys

from check import HERE, VALIDATOR

sys.path.insert(0, str(HERE.parent))
from png_reader import read_png

BASE = Path("build/engine/wayfinder")
FRAMES = (0, 12, 24)
EXT = "KHR_materials_variants"


def film(*args):
    sp.run([BASE / "film", "--allow-files", ".", "--allow-fork", "--", *args], check=True)


def variant_fixtures():
    raw = (BASE / "wayfinder.glb").read_bytes()
    size, = struct.unpack_from("<I", raw, 12)
    for problem in ("duplicate", "fractional", "unknown", "bad-material", "partial", "painted"):
        suffix = raw[20+size:]
        doc = json.loads(raw[20:20+size])
        mappings = doc["meshes"][0]["primitives"][0]["extensions"][EXT]["mappings"]
        if problem == "painted":
            # Share the original materials between a plain and a painted
            # surface. Only the new mesh has COLOR_0 and lacks a Tide mapping.
            copy = deepcopy(doc["meshes"][0])
            prim = copy["primitives"][0]
            del prim["extensions"][EXT]["mappings"][0]
            attrs = prim["attributes"]
            n = doc["accessors"][attrs["POSITION"]]["count"]
            rgb = bytes([124, 191, 212, 255]) * n
            attrs["COLOR_0"] = len(doc["accessors"])
            doc["accessors"].append(dict(bufferView=len(doc["bufferViews"]), componentType=5121,
                                         count=n, type="VEC4", normalized=True))
            doc["bufferViews"].append(dict(buffer=0, byteOffset=len(suffix)-8,
                                            byteLength=len(rgb), target=34962))
            doc["buffers"][0]["byteLength"] = len(suffix)-8 + len(rgb)
            suffix = struct.pack("<I", doc["buffers"][0]["byteLength"]) + suffix[4:] + rgb
            doc["nodes"][0]["children"].append(len(doc["nodes"]))
            doc["nodes"].append(dict(name="Painted", mesh=len(doc["meshes"]), translation=[2, 0, 0]))
            doc["meshes"].append(copy)
        elif problem == "partial":
            # Selecting Tide must clear a previous Ember override if Tide
            # has no explicit mapping on this particular surface.
            del mappings[0]
        elif problem == "bad-material":
            mappings[1]["material"] = len(doc["materials"])
        else:
            mappings[1]["variants"] = [{"duplicate": 0, "fractional": 0.1, "unknown": 2}[problem]]
        data = json.dumps(doc, separators=(",", ":")).encode()
        data += b" " * (-len(data) % 4)
        head = struct.pack("<4sIII4s", b"glTF", 2, 20+len(data)+len(suffix), len(data), b"JSON")
        (BASE / f"{problem}.glb").write_bytes(head+data+suffix)


def godot(render):
    variant_fixtures()
    sp.run(["node", HERE / "validate.cjs", VALIDATOR, BASE / "painted.glb"], check=True)
    for source in (Path("engine/godot/goose_variants.gd"), Path("examples/game/wayfinder.gdshader"),
                   HERE / "wayfinder.gd"):
        shutil.copyfile(source, BASE / source.name)
    (BASE / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Wayfinder"\n'
                                        '[rendering]\nrenderer/rendering_method="gl_compatibility"\n')
    args = [os.getenv("GODOT", "godot"), "--path", BASE, "--script", "res://wayfinder.gd"]
    if render:
        args += ["--audio-driver", "Dummy", "--resolution", "64x64", "--disable-vsync", "--", "--render"]
    else:
        args += ["--headless"]
    result = sp.run(args, text=True, capture_output=True, timeout=60)
    print(result.stdout, end="")
    if result.returncode or "ERROR:" in result.stderr or "Wayfinder Godot checks passed" not in result.stdout:
        raise SystemExit(result.stderr or "Godot exited before completing comparison")


def disk(path):
    # A central 109 px radius includes all eight points of the compass.
    rows = read_png(path, 3)
    assert len(rows) == 384 and all(len(row) == 3*384 for row in rows)
    samples = []
    center = mass = 0
    for y, row in enumerate(rows):
        for x in range(384):
            if (x+0.5-192)**2 + (y+0.5-192)**2 < 109**2:
                rgb = row[3*x:3*x+3]
                center += (x+0.5)*sum(rgb)
                mass += sum(rgb)
                samples.extend(rgb)
    return samples, center/mass


def compare():
    film("--input", BASE / "rig.glb", "--input-camera", "0", "--input-lights", "--clip", "0",
         "--at", "f0,f12,f24", "--stills", BASE / "goose", "--size", "384x384", "--spp", "4", "--curve", "srgb")
    sp.run([os.environ.get("BLENDER", "blender"), "-b", "--factory-startup", "--python-exit-code", "1",
            "--python", HERE / "wayfinder_blender.py", "--", BASE.resolve()], check=True)
    weighted_x = []
    for frame in FRAMES:
        shot, x = disk(BASE / "goose" / f"f{frame:06}.png")
        raw, _ = disk(BASE / f"raw-{frame}.png")
        adapted, other = disk(BASE / f"cycles-{frame}.png")
        before = sum(abs(a-b) for a, b in zip(raw, shot))/len(shot)
        after = sum(abs(a-b) for a, b in zip(adapted, shot))/len(shot)
        print(f"f{frame} mean RGB8 difference raw {before:.2f}, adapted {after:.2f}, "
              f"brightness centers Goose {x:.2f} px and Cycles {other:.2f} px")
        assert after < 12 and abs(x-other) < 4
        weighted_x.append((x, other))
    for first, middle, last in zip(*weighted_x):
        assert first+6 < middle < last-6, "the lamp should travel left to right"


def check(render, blender):
    BASE.mkdir(parents=True, exist_ok=True)
    sp.run(["scripts/build", "examples/game/wayfinder.goose", BASE / "film"], check=True)
    model = BASE / "wayfinder.glb"
    rig = BASE / "rig.glb"
    film("--at", "f0", "--export", model)
    assert model.read_bytes() == Path("docs/wayfinder/wayfinder.glb").read_bytes()
    film("--range", "0:24", "--export-animation", rig, "--export-camera", "--export-lights")
    sp.run(["node", HERE / "validate.cjs", VALIDATOR, model, rig], check=True)
    original = [path.read_bytes() for path in (model, rig)]
    godot(render)
    if blender:
        compare()
    assert original == [path.read_bytes() for path in (model, rig)]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="check Godot Compatibility pixels and the editable rim")
    parser.add_argument("--blender", action="store_true", help="compare moving-light renders in Blender Cycles")
    args = parser.parse_args()
    check(args.render, args.blender)
