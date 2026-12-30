"""Verify actual AnimatedSprite2D playback at a fixed 120 Hz in Godot 4."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def main():
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "examples/game/pickup.goose", base / "pickup"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        root = Path(directory)
        subprocess.run([base / "pickup", "--allow-files", ".", "--", "--atlas", root / "shard.png",
                        "--columns", "3", "--padding", "2", "--extrude", "2", "--pivot", "48,68",
                        "--at", "f0,f1,f3,f5,f7,f9,f11", "--quiet"], check=True)
        doc = json.loads((root / "shard.json").read_text())
        doc["size"][1] += 1
        (root / "wrong-size.json").write_text(json.dumps(doc))
        shutil.copy("examples/game/sprite_sheet.gd", root)
        shutil.copy("tests/engine/sprites.gd", root)
        (root / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Sprite check"\n')
        p = subprocess.run([os.environ.get("GODOT", "godot"), "--headless", "--path", root, "--fixed-fps", "120",
                            "--quit-after", "270", "--script", "res://sprites.gd"],
                           text=True, capture_output=True, timeout=30)
        assert p.returncode == 0 and "Godot sprite playback passed" in p.stdout, p.stdout + p.stderr
        print(p.stdout.strip())


if __name__ == "__main__":
    main()
