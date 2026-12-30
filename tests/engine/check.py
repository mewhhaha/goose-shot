"""Optional end-to-end Cascade check. Run from the repository root."""
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

ENGINE = "4.7.2"
VALIDATOR = "2.0.0-dev.3.10"
HERE = Path(__file__).resolve().parent


def wrong_scale(source, target):
    """Make a second, valid GLB whose first mesh is twice as wide."""
    raw = source.read_bytes()
    length, = struct.unpack_from("<I", raw, 12)
    doc = json.loads(raw[20:20+length])
    tile = next(node for node in doc["nodes"] if "mesh" in node)
    tile.setdefault("scale", [1, 1, 1])[0] *= 2
    data = json.dumps(doc, separators=(",", ":"), allow_nan=False).encode()
    data += b" " * (-len(data) % 4)
    chunks = struct.pack("<I4s", len(data), b"JSON") + data + raw[20+length:]
    target.write_bytes(struct.pack("<4sII", b"glTF", 2, 12 + len(chunks)) + chunks)


def check():
    godot = os.environ.get("GODOT", "godot")
    version = subprocess.check_output([godot, "--version"], text=True).strip()
    if not version.startswith(ENGINE + ".stable"):
        raise SystemExit(f"Expected Godot {ENGINE} stable, found {version}")
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(directory).resolve().relative_to(Path.cwd())
        clip = tmp / "cascade.glb"
        wrong = tmp / "wrong-scale.glb"
        subprocess.run(["./goose-shot", "cascade", "--export-animation", clip], check=True)
        for frame in (0, 35, 71):
            subprocess.run(["./goose-shot", "cascade", "--at", f"f{frame}",
                            "--export", tmp / f"pose-{frame}.glb"], check=True)
        subprocess.run(["scripts/build", "tests/collision_export.goose", "build/engine/collision_export"],
                       check=True)
        subprocess.run(["build/engine/collision_export", "--allow-files", ".", "--"], check=True)
        shutil.copyfile("build/static-sphere.glb", tmp / "static-sphere.glb")
        wrong_scale(clip, wrong)
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, clip, wrong,
                        tmp / "static-sphere.glb"], check=True)
        (tmp / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Cascade"\n')
        shutil.copyfile(HERE / "check.gd", tmp / "check.gd")
        shutil.copyfile(HERE / "physics.gd", tmp / "physics.gd")
        shutil.copyfile("engine/godot/goose_bodies.gd", tmp / "goose_bodies.gd")
        subprocess.run([godot, "--headless", "--path", tmp, "--script", "res://physics.gd"],
                       check=True, timeout=60)
        command = [godot, "--headless", "--path", tmp, "--script", "res://check.gd", "--"]
        subprocess.run([*command, clip.name], check=True, timeout=60)
        result = subprocess.run([*command, wrong.name], capture_output=True, text=True, timeout=60)
        if result.returncode != 1 or "frame 0 mesh 0 scale" not in result.stderr:
            raise SystemExit("Failed to detect the incorrect tile scale\n" + result.stdout + result.stderr)
        print("Negative control caught the wrong scale.")


if __name__ == "__main__":
    check()
