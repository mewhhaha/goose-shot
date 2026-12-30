"""Generate two editable Godot bundles and independent Goose pose/pixel references."""
import argparse
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys

from check import HERE, VALIDATOR

sys.path.insert(0, str(HERE.parent))
from export_animation import unpack

BASE = Path("build/shader-engine")


def run(film, *args):
    return subprocess.check_output([BASE / film, "--allow-files", ".", "--allow-fork", "--", *args], text=True)


def points(path):
    doc, blob = unpack(path)
    primitive, = doc["meshes"][doc["nodes"][0]["mesh"]]["primitives"]

    def stream(key):
        acc = doc["accessors"][primitive["attributes"][key]]
        assert (acc["type"], acc["componentType"]) == ("VEC3", 5126)
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        stride = view.get("byteStride", 12)
        return [struct.unpack_from("<3f", blob, start+i*stride) for i in range(acc["count"])]

    return list(zip(stream("POSITION"), stream("NORMAL")))


def references():
    rest = points(BASE / "fern.glb")
    ids = sorted(range(len(rest)), key=lambda i: rest[i][0][1])
    ids = [ids[i*(len(ids)-1)//15] for i in range(16)]
    probes = {"rest": [rest[i] for i in ids], "poses": [], "surfaces": []}
    for frame, strength in [(0, 0.47), (6, 0.47), (18, 0.47), (6, 0), (6, 0.78)]:
        ref = BASE / "reference.glb"
        run("breeze", "--at", f"f{frame}", "--set", f"strength={strength}", "--export-godot", ref)
        samples = points(ref)
        assert len(samples) == len(rest)
        assert samples[ids[0]][0] == rest[ids[0]][0]  # saturated base remains pinned
        probes["poses"].append(dict(seconds=frame/24, strength=strength, samples=[samples[i] for i in ids]))
    for frame in [0, 12, 24]:
        samples = []
        for x, y in [(77, 134), (112, 90), (148, 185), (191, 170), (211, 136), (225, 146),
                     (287, 146), (305, 136), (321, 170), (364, 185), (400, 90), (435, 134)]:
            p = json.loads(run("aegis", "--at", f"f{frame}", "--pick", f"{x},{y}", "--json"))
            if p.get("object") not in (0, 4):
                continue
            assert p["front"]
            samples.append(dict(x=x, y=y, color=p["albedo"], glow=p["emission"], normal=p["normal"]))
        assert len(samples) >= 5
        probes["surfaces"].append(dict(frame=frame, samples=samples))
    assert max(max(v["glow"]) for q in probes["surfaces"] for v in q["samples"]) > 0.12
    (BASE / "probes.json").write_text(json.dumps(probes))


def check(render):
    BASE.mkdir(parents=True, exist_ok=True)
    for name in ("breeze", "aegis"):
        subprocess.run(["scripts/build", f"examples/game/{name}.goose", BASE / name], check=True)
    run("breeze", "--bundle", BASE / "fern")
    run("aegis", "--at", "f12", "--export-godot", BASE / "guard.glb")
    # Reuse the fern assets under distinct prefixes so a malformed manifest
    # cannot pass merely because its referenced files are missing.
    for bad in ["fractional", "invalid-vector", "overflow"]:
        for suffix in [".glb", ".node-0.gdshader"]:
            shutil.copyfile(BASE / ("fern"+suffix), BASE / (bad+suffix))
        data = json.loads((BASE / "fern.shaders.json").read_text())
        entry = data["bindings"][0]
        if bad == "fractional":
            entry["node"] = 0.1
        elif bad == "invalid-vector":
            next(p for p in entry["uniforms"] if p["type"] == "color")["value"] = [0, "green", 0]
        else:
            entry["margin"] = 1e100
        (BASE / (bad+".shaders.json")).write_text(json.dumps(data))
    subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, BASE / "fern.glb", BASE / "guard.glb"], check=True)
    original = [(p, p.read_bytes()) for p in (BASE / "fern.glb", BASE / "guard.glb")]
    if render:
        references()
    shutil.copyfile("engine/godot/goose_shader.gd", BASE / "goose_shader.gd")
    shutil.copyfile(HERE / "shaders.gd", BASE / "shaders.gd")
    (BASE / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Shader test"\n'
                                        '[rendering]\nrenderer/rendering_method="gl_compatibility"\n')
    args = [os.environ.get("GODOT", "godot"), "--path", BASE, "--script", "res://shaders.gd"]
    if render:
        args += ["--audio-driver", "Dummy", "--resolution", "64x64", "--disable-vsync", "--", "--render"]
    else:
        args += ["--headless"]
    result = subprocess.run(args, text=True, capture_output=True, timeout=60)
    print(result.stdout, end="")
    if result.returncode or "ERROR:" in result.stderr or "Godot shader bundles passed" not in result.stdout:
        raise SystemExit(result.stderr or "Godot exited before completing comparison")
    assert all(path.read_bytes() == before for path, before in original)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="compare Compatibility GPU results with Goose")
    check(parser.parse_args().render)
