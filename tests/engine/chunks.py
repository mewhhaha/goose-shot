"""Exercise the moving-camera chunk loader, seam probes, reuse and recovery."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

from check import HERE, VALIDATOR


def snapshot(folder):
    return {f.name: (hashlib.sha256(f.read_bytes()).digest(), f.stat().st_mtime_ns)
            for f in folder.iterdir() if f.name.startswith(("tile-", "chunks."))}


def check_chunks(render=False):
    godot = os.environ.get("GODOT", "godot")
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    data = Path("build/tests/chunks-data")
    data.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "tests/chunks.goose", "build/engine/chunks"], check=True)
    for i in range(2):
        subprocess.run(["build/engine/chunks", "--allow-files", ".", "--"], check=True)
        if i == 0:
            previous = snapshot(data)
        else:
            assert snapshot(data) == previous, "identical chunks were modified"
    manifest = json.loads((data / "chunks.json").read_text())
    tiles = {tuple(t["coord"]): t for t in manifest["tiles"]}
    ids = set()
    for key, t in tiles.items():
        for other in t["neighbors"]:
            assert list(key) in tiles[tuple(other)]["neighbors"]
        assert t["lod"][0]["triangles"] > t["lod"][1]["triangles"]
        assert t["lod"][0]["file"] == t["collision"]["file"]
        instances = json.loads((data / t["instances"]).read_text())["instances"]
        assert len(instances) == t["count"] == 3
        for item in instances:
            assert item["id"] not in ids
            ids.add(item["id"])
    assert len(tiles) == 10 and len(ids) == 30
    subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, *sorted(data.glob("*.glb"))], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(directory)
        shutil.copytree(data, tmp / "chunks-data")
        for name in ("goose_wind.gd", "goose_wind.gdshader", "goose_chunks.gd"):
            shutil.copyfile(Path("engine/godot") / name, tmp / name)
        shutil.copyfile(HERE / "chunks.gd", tmp / "chunks.gd")
        (tmp / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Chunks"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        mode = ["--audio-driver", "Dummy"] if render else ["--headless"]
        args = [godot, *mode, "--path", tmp, "--script", "res://chunks.gd"]
        if render:
            args.extend(["--", "--render"])
        subprocess.run(args, check=True, timeout=60)
        result = json.loads((tmp / "route.json").read_text())
        output = base / ("chunks-render.json" if render else "chunks-headless.json")
        output.write_text(json.dumps(result, indent=2))
    print("Peak Godot static memory %.2f MiB" % (result["peak_bytes"] / 2**20))
    for key in ["tiles", "triangles", "instances", "cards", "colliders", "assets", "stream_ms", "frame_ms"]:
        values = sorted(x[key] for x in result["samples"] if x[key] is not None)
        if values:
            print(key, "min / median / p95 / max", min(values), statistics.median(values),
                  values[int(0.95 * len(values))], max(values))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="profile rendered frames with a display")
    check_chunks(parser.parse_args().render)
