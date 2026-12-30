"""Optional Godot material track playback and core-only fallback test."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from check import HERE, VALIDATOR


def check():
    base = Path("build/signal-test")
    base.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "examples/game/signal.goose", "build/signal-test/signal"], check=True)
    with tempfile.TemporaryDirectory(dir=base) as directory:
        tmp = Path(os.path.relpath(directory))
        outputs = [tmp / "signal.glb", tmp / "signal.gltf"]
        for output in outputs:
            subprocess.run(["build/signal-test/signal", "--allow-files", ".", "--", "--at", "f6,f12,f18",
                            "--animate-material", "0.emission", "--animate-material", "0.base-color",
                            "--export-animation", output], check=True)
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, *outputs], check=True)
        # Simulate the channels a core-animation consumer can read.
        core = json.loads(outputs[1].read_text())
        core["extensionsUsed"].remove("KHR_animation_pointer")
        clip, = core["animations"]
        channels = [ch for ch in clip["channels"] if ch["target"]["path"] != "pointer"]
        channel, = channels
        clip["samplers"] = [clip["samplers"][channel["sampler"]]]
        channel["sampler"] = 0
        clip["channels"] = channels
        (tmp / "core.gltf").write_text(json.dumps(core))
        (tmp / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Signal"\n')
        for script in [HERE / "material_keys.gd", Path("engine/godot/goose_material_keys.gd")]:
            shutil.copyfile(script, tmp / script.name)
        subprocess.run([os.environ.get("GODOT", "godot"), "--headless", "--path", tmp,
                        "--script", "res://material_keys.gd"], check=True, timeout=30)


if __name__ == "__main__":
    check()
