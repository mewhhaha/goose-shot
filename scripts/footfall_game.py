"""Pack the Footfall clips and a standalone Godot 4 playback project."""
import argparse
import base64
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

from godot_zip import check_archive, play_command, write_project

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "examples/game/footfall"
TARGET = ROOT / "build/footfall-game"
ANIMALS = ("dog", "cat", "horse")


def gallop_clip(model, take, target):
    """Reuse the GLB as an external glTF buffer for all geometry and bind data."""
    original = model.read_bytes()
    source = take.read_bytes()
    # Goose's GLBs contain a JSON chunk followed by a single BIN chunk.
    mesh_at = 28 + struct.unpack_from("<I", original, 12)[0]
    start = 28 + struct.unpack_from("<I", source, 12)[0]
    doc = json.loads(source[20:start - 8])
    binary = source[start:]
    motion, = doc["animations"]
    samples = {doc["accessors"][sampler[key]]["bufferView"]
               for sampler in motion["samplers"] for key in ("input", "output")}
    split = min(doc["bufferViews"][i].get("byteOffset", 0) for i in samples)
    # Refuse the optimization if a new performance changes the shared mesh.
    if not split or original[mesh_at:mesh_at + split] != binary[:split]:
        raise ValueError(f"{take.name} changed the shared data in {model.name}")
    for i, view in enumerate(doc["bufferViews"]):
        offset = view.get("byteOffset", 0)
        if i in samples:
            view.update(buffer=1, byteOffset=offset - split)
        else:
            if offset + view["byteLength"] > split:
                raise ValueError("Expected the motion tracks after all mesh and bind data")
            view["byteOffset"] = mesh_at + offset
    payload = base64.b64encode(binary[split:]).decode("ascii")
    doc["buffers"] = [
        {"uri": model.name, "byteLength": len(original)},
        {"uri": "data:application/octet-stream;base64," + payload, "byteLength": len(binary) - split},
    ]
    target.write_bytes(json.dumps(doc, separators=(",", ":"), allow_nan=False).encode() + b"\n")


def build(archive):
    film = ROOT / "build/engine/footfall"
    source = ROOT / "examples/rig/footfall.goose"
    inputs = [ASSETS / file for file in ("project.godot", "main.tscn", "game.gd",
                                         "controls.gd", "meadow.gd", "README.txt")]
    inputs.append(ROOT / "LICENSE")
    files = {path.name: TARGET / path.name for path in inputs}
    for name in ANIMALS:
        for suffix in (".glb", "-gallop.gltf"):
            files[name + suffix] = TARGET / (name + suffix)
    check_archive(archive, [source, *(ROOT / "studies").glob("footfall*.goose"),
                            *inputs, *files.values()], executable=film)
    TARGET.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", source, film], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(dir=film.parent) as tmp:
        for animal, name in enumerate(ANIMALS):
            args = [film, "--allow-files", ".", "--", "--set", "stage=0", "--set", f"animal={animal}"]
            model = files[name + ".glb"]
            take = Path(tmp) / (name + "-gallop.glb")
            subprocess.run([*args, "--export-animation", model], cwd=ROOT, check=True)
            subprocess.run([*args, "--set", "gait=3", "--export-animation", take], cwd=ROOT, check=True)
            gallop_clip(model, take, files[name + "-gallop.gltf"])
    for path in inputs:
        shutil.copyfile(path, files[path.name])
    if archive:
        write_project(archive, files)
    print("Play with", play_command(TARGET))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, metavar="PATH", help="write the standalone Godot project")
    build(parser.parse_args().zip)
