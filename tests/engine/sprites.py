"""Verify actual AnimatedSprite2D playback at a fixed 120 Hz in Godot 4."""
import copy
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
        for case in ["size", "pivot", "ticks", "last", "fraction", "type"]:
            bad = copy.deepcopy(doc)
            if case == "size":
                bad["size"][1] += 1
            elif case == "pivot":
                bad["pivot"][0] = bad["source_size"][0] + 1
            elif case in ("ticks", "last"):
                item = bad["frames"][0 if case == "ticks" else -1]
                item.update(ticks=2, seconds=2 / bad["fps"])
            elif case == "fraction":
                bad["frames"][1]["rect"][0] += 0.5
            elif case == "type":
                bad["frames"][1]["seconds"] = "0.5"
            (root / f"wrong-{case}.json").write_text(json.dumps(bad))
        shutil.copy("examples/game/sprite_sheet.gd", root)
        shutil.copy("tests/engine/sprites.gd", root)
        (root / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Sprite check"\n')
        p = subprocess.run([os.environ.get("GODOT", "godot"), "--headless", "--path", root, "--fixed-fps", "120",
                            "--quit-after", "270", "--script", "res://sprites.gd"],
                           text=True, capture_output=True, timeout=30)
        assert p.returncode == 0 and "Godot sprite playback passed" in p.stdout, p.stdout + p.stderr
        assert "SCRIPT ERROR" not in p.stderr, p.stderr
        print(p.stdout.strip())


if __name__ == "__main__":
    main()
