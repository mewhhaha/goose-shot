"""Load articulated Goose bodies, apply an impulse and inspect the ragdoll mapping."""
import json
import os
from pathlib import Path
import shutil
import subprocess as sp
import tempfile


def check():
    base = Path("build/engine")
    base.mkdir(parents=True, exist_ok=True)
    Path("build/tests").mkdir(exist_ok=True)
    test = base / "joints-test"
    film = base / "stunt"
    sp.run(["scripts/build", "tests/joints.goose", test], check=True)
    sp.run([test, "--allow-files", ".", "--"], check=True)
    sp.run(["scripts/build", "examples/rig/stunt.goose", film], check=True)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder)
        for key, mode, frame in [("hardware", 0, 0), ("actor", 1, 15)]:
            sp.run([film, "--allow-files", ".", "--", "--set", f"dummy={mode}", "--at", f"f{frame}",
                    "--export", tmp / f"{key}.glb"], check=True)
            shutil.copyfile(f"build/tests/{key}.json", tmp / f"{key}.json")
        for key in ["duplicate", "axis", "binding", "index", "limits", "pivot"]:
            data = json.loads((tmp / "actor.json").read_text())
            if key == "duplicate":
                data["bodies"][2] = data["bodies"][0]
            elif key == "axis":
                data["joints"][0]["local_a"]["rotation"] = [0, 0, 0, 0]
            elif key == "binding":
                data["bindings"][1]["joint"] = data["bindings"][0]["joint"]
            elif key == "index":
                data["joints"][0]["a"] = 0.5
            elif key == "limits":
                data["joints"][2]["lower"] = 3.0
            else:
                data["joints"][3]["local_b"]["offset"][0] += 0.2
            (tmp / f"{key}.json").write_text(json.dumps(data))
        for name in ("goose_bodies.gd", "goose_joints.gd"):
            shutil.copyfile(Path("engine/godot") / name, tmp / name)
        shutil.copyfile(Path(__file__).with_suffix(".gd"), tmp / "joints.gd")
        for backend in ("GodotPhysics3D", "Jolt Physics"):
            (tmp / "project.godot").write_text(
                'config_version=5\n[application]\nconfig/name="Stunt"\n'
                f'[physics]\n3d/physics_engine="{backend}"\n'
            )
            sp.run([os.environ.get("GODOT", "godot"), "--headless", "--path", tmp,
                    "--script", "res://joints.gd"], check=True, timeout=30)


if __name__ == "__main__":
    check()
