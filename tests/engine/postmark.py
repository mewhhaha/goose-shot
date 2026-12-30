"""Rebuild Postmark at two proportions and play the exported clips in Godot 4."""
import argparse
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import tempfile

from check import HERE, VALIDATOR


def closed_surface(doc, binary, primitive, name):
    """A sealed, connected shell with outward winding, including at the cuffs."""
    def values(index, fmt):
        accessor = doc["accessors"][index]
        view = doc["bufferViews"][accessor["bufferView"]]
        start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, binary, start + i * stride) for i in range(accessor["count"])]

    vertices = values(primitive["attributes"]["POSITION"], "<3f")
    index = primitive["indices"]
    fmt = {5123: "<H", 5125: "<I"}[doc["accessors"][index]["componentType"]]
    ids = [i for i, in values(index, fmt)]
    neighbors = [set() for _ in vertices]
    volume = 0.0
    for i, j, k in zip(ids[::3], ids[1::3], ids[2::3]):
        # A duplicate directed edge is a fold, reversed face or non-manifold join.
        for u, v in ((i, j), (j, k), (k, i)):
            assert u != v and v not in neighbors[u], (name, u, v)
            neighbors[u].add(v)
        (a, b, c), (d, e, f), (g, h, z) = vertices[i], vertices[j], vertices[k]
        volume += a * (e*z - f*h) + b * (f*g - d*z) + c * (d*h - e*g)
    assert volume > 0 and len(ids) == 6 * (len(vertices) - 2), name
    seen = set()
    todo = [0]
    while todo:
        u = todo.pop()
        if u not in seen:
            seen.add(u)
            for v in neighbors[u]:
                assert u in neighbors[v], (name, u, v)
                todo.append(v)
    assert len(seen) == len(vertices), name


def hierarchy(path, control=False):
    data = path.read_bytes()
    end = 20 + struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:end])
    binary = memoryview(data)[end + 8:]
    nodes = doc["nodes"]
    names = [node["name"] for node in nodes]
    assert len(set(names)) == len(names)
    surfaces = {"BootL", "BootR", "TrouserL", "TrouserR", "Brush", "Tunic"}
    roots = {names[i] for i in doc["scenes"][0]["nodes"]}
    assert roots == {"Pelvis", "Armature_0"} | surfaces
    skin, = doc["skins"]
    assert names[skin["skeleton"]] == "Armature_0"
    assert doc["accessors"][skin["inverseBindMatrices"]]["count"] == len(skin["joints"]) == 28
    assert [names[i] for i in skin["joints"]] == ["Skin_0_" + v for v in names[:28]]
    assert {node["name"] for node in nodes if "skin" in node} == surfaces
    closed = surfaces | {"Face", "PalmR"}
    assert closed <= set(names)
    for node in nodes:
        if node["name"] not in closed:
            continue
        primitive, = doc["meshes"][node["mesh"]]["primitives"]
        closed_surface(doc, binary, primitive, node["name"])
        if node["name"] not in surfaces:
            continue
        assert node["skin"] == 0
        attrs = primitive["attributes"]
        assert {"JOINTS_0", "WEIGHTS_0"} <= attrs.keys()
        if node["name"] in ("Tunic", "Brush"):
            assert "COLOR_0" in attrs
        assert len({doc["accessors"][attrs[k]]["count"] for k in ("POSITION", "JOINTS_0", "WEIGHTS_0")}) == 1
    clip, = doc["animations"]
    targets = set()
    for channel in clip["channels"]:
        sampler = clip["samplers"][channel["sampler"]]
        times = doc["accessors"][sampler["input"]]
        assert times["count"] == doc["accessors"][sampler["output"]]["count"] == 181
        assert times["min"] == [0] and times["max"] == [3]
        assert sampler.get("interpolation", "LINEAR") == "LINEAR"
        target = channel["target"]
        targets.add((names[target["node"]], target["path"]))
    assert {("Pelvis", "translation"), ("FootL", "rotation"), ("FootR", "rotation"),
            ("IrisR", "scale"), ("ElbowR", "rotation")} <= targets
    assert {("Skin_0_FootR", "rotation"), ("Skin_0_ElbowFoldR", "rotation"),
            ("Skin_0_TailTip", "rotation")} <= targets
    assert all(("Skin_0_" + joint, path) in targets
               for joint, path in targets if joint in names[:28])
    expressive = {("Jaw", "rotation"), ("Mouth", "scale"), ("Paw", "rotation")}
    if control:
        assert {("Mouth", "scale"), ("Tongue", "scale")}.isdisjoint(targets)
    else:
        assert expressive <= targets
    return [(node["name"], node.get("children", [])) for node in nodes]


def check(render=False):
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    film = base / "postmark"
    sp.run(["scripts/build", "examples/rig/postmark.goose", film], check=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder)
        compact, tall, control = [tmp / name for name in ("postmark.glb", "tall.glb", "control.glb")]

        def bake(path, *settings):
            args = [film, "--allow-files", ".", "--", "--set", "stage=0"]
            for value in settings:
                args.extend(["--set", value])
            sp.run([*args, "--export-animation", path], check=True)

        # Overwrite one asset, then restore its original controls at the same path.
        bake(compact)
        original = compact.read_bytes()
        bake(compact, "tall=1")
        compact.rename(tall)
        bake(compact, "tall=0")
        assert original == compact.read_bytes() != tall.read_bytes()
        bake(control, "wave=0", "talk=0")
        sp.run(["node", HERE / "validate.cjs", VALIDATOR, compact, tall, control], check=True)
        assert hierarchy(compact) == hierarchy(tall) == hierarchy(control, True)
        shutil.copyfile(HERE / "postmark.gd", tmp / "postmark.gd")
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Postmark"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [os.environ.get("GODOT", "godot"), *mode, "--path", tmp, "--script", "res://postmark.gd"]
        if render:
            args.extend(["--", "--render"])
        run = sp.run(args, text=True, stdout=sp.PIPE, stderr=sp.STDOUT, timeout=90)
        print(run.stdout)
        run.check_returncode()
        if "ERROR:" in run.stdout or "Replayed Postmark and verified both builds" not in run.stdout:
            raise SystemExit("Godot did not finish Postmark cleanly")
        if render:
            for build in ("short", "tall"):
                for frame in (0, 76, 158):
                    image = tmp / f"postmark-{build}-{frame}.png"
                    shutil.copyfile(image, base / image.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="also check silhouettes on a display")
    check(parser.parse_args().render)
