"""Measure the compositor's actual masks, recolor and fog in Blender 4.3."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from layers_export import EXR, MATERIAL, OBJECT, TESTS


def verify(source, folder):
    original = EXR(source)
    read = lambda label: EXR(folder / f"{label}0001.exr").channels
    base = read("original")
    rear = read("rear")["R"]
    front = read("front")["R"]
    tint = read("tint")
    fog = read("fog")
    assert rear == original.matte(OBJECT, "Pear")
    assert front == original.matte(MATERIAL, "Ceramic")
    depth = original.channels["ViewLayer.Depth.Z"]
    protected = [i for i, a in enumerate(front) if a == 1]
    overlap = [i for i, a in enumerate(front) if a > 0 and rear[i] > 0]
    assert len(protected) > 2500 and len(overlap) > 25
    assert all(tint["R"][i] < base["R"][i] for i in overlap)
    assert sum(abs(a - b) > 0.01 for a, b in zip(tint["R"], fog["R"])) > 2500
    for channel, scale, haze in zip("RGB", (0.25, 1, 0.4), (0.38, 0.48, 0.63)):
        assert base[channel] == original.channels[f"ViewLayer.Combined.{channel}"]
        assert all(base[channel][i] == tint[channel][i] == fog[channel][i] for i in protected)
        for i, value in enumerate(base[channel]):
            tinted = value * (1 - rear[i] * (1 - scale))
            fraction = min(1.0, max(0.0, (depth[i] - 4.1) * 0.65))
            final = tinted * (1 - fraction) + fraction * haze
            assert abs(tinted - tint[channel][i]) < 2e-6
            assert abs(final - fog[channel][i]) < 2e-6
    print(f"Blender EXR round trip passed for {len(overlap)} mixed and {len(protected)} protected pixels")


if __name__ == "__main__":
    TESTS.mkdir(parents=True, exist_ok=True)
    subprocess.run(["scripts/build", "tests/layers.goose", TESTS / "layers"], check=True)
    subprocess.run([TESTS / "layers", "--allow-files", ".", "--allow-fork", "--"], check=True)
    source = TESTS / "layers.exr"
    with tempfile.TemporaryDirectory(dir=TESTS) as tmp:
        folder = Path(tmp)
        subprocess.run([os.environ.get("BLENDER", "blender"), "-b", "--factory-startup",
                        "--python-exit-code", "1", "--python", HERE / "layers_blender.py",
                        "--", source, folder], check=True)
        verify(source, folder)
        for name in ("original", "tint", "fog"):
            (folder / f"{name}0001.png").replace(TESTS / f"layers-{name}.png")
