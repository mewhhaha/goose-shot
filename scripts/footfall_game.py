"""Pack the Footfall clips and a standalone Godot 4 playback project."""
from concurrent.futures import ThreadPoolExecutor
import argparse
import base64
import json
import os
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
    end = max(doc["bufferViews"][i]["byteOffset"] + doc["bufferViews"][i]["byteLength"] for i in samples)
    # The mesh and binds precede the tracks. Embedded coat images follow
    # them. Both clips have the same number of keys, so offsets must agree.
    if (not split or original[mesh_at:mesh_at + split] != binary[:split]
            or original[mesh_at + end:] != binary[end:]):
        raise ValueError(f"{take.name} changed the shared data in {model.name}")
    for i, view in enumerate(doc["bufferViews"]):
        offset = view.get("byteOffset", 0)
        if i in samples:
            view.update(buffer=1, byteOffset=offset - split)
        else:
            if offset < end and offset + view["byteLength"] > split:
                raise ValueError("Unexpected data between motion tracks")
            view["byteOffset"] = mesh_at + offset
    payload = base64.b64encode(binary[split:end]).decode("ascii")
    doc["buffers"] = [
        {"uri": model.name, "byteLength": len(original)},
        {"uri": "data:application/octet-stream;base64," + payload, "byteLength": end - split},
    ]
    target.write_bytes(json.dumps(doc, separators=(",", ":"), allow_nan=False).encode() + b"\n")


def build(archive):
    film = ROOT / "build/engine/footfall"
    source = ROOT / "examples/rig/footfall.goose"
    inputs = [ASSETS / file for file in ("project.godot", "main.tscn", "game.gd",
                                         "controls.gd", "meadow.gd", "meadow.jpg", "README.txt")]
    inputs.append(ROOT / "LICENSE")
    files = {path.name: TARGET / path.name for path in inputs}
    for name in ANIMALS:
        for suffix in (".glb", "-gallop.gltf"):
            files[name + suffix] = TARGET / (name + suffix)
    check_archive(archive, [source, ROOT / "examples/rig/shorthair.jpg", *(ROOT / "studies").glob("footfall*.goose"),
                            *inputs, *files.values()], executable=film)
    TARGET.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", source, film], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(dir=film.parent) as tmp:
        # Each pair shares one model. Different animals have no shared outputs.
        def export(animal, name):
            worker = os.environ.get("SHOT_WORKER", "footfall")
            env = dict(os.environ, SHOT_WORKER=f"{worker}-{name}")
            args = [film, "--allow-files", ".", "--", "--set", "stage=0", "--set", f"animal={animal}"]
            model = files[name + ".glb"]
            take = Path(tmp) / (name + "-gallop.glb")
            subprocess.run([*args, "--export-animation", model], cwd=ROOT, env=env, check=True)
            subprocess.run([*args, "--set", "gait=3", "--export-animation", take], cwd=ROOT, env=env, check=True)
            gallop_clip(model, take, files[name + "-gallop.gltf"])

        with ThreadPoolExecutor(max_workers=len(ANIMALS)) as pool:
            list(pool.map(export, range(len(ANIMALS)), ANIMALS))
    for path in inputs:
        shutil.copyfile(path, files[path.name])
    if archive:
        write_project(archive, files)
    print("Play with", play_command(TARGET))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, metavar="PATH", help="write the standalone Godot project")
    build(parser.parse_args().zip)
