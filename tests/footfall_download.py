"""Check the downloadable GLBs and all values in the browser's comparison chart."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

import milla
from run_export import measure


def verify(tmp):
    site = Path("docs/site")
    with zipfile.ZipFile("docs/gallery/footfall-godot.zip") as archive:
        for actor in ("dog", "cat", "horse"):
            name = actor + ".glb"
            (tmp / name).write_bytes(archive.read(name))
    (tmp / "package.json").write_text('{"type":"module"}')
    for module in ("postmark-model.js", "goose-glb.mjs", "footfall-model.js", "footfall-marks.js"):
        shutil.copyfile(site / module, tmp / module)
    subprocess.run(["node", "tests/footfall_download.cjs", tmp], check=True)

    reports = json.loads((site / "footfall-reference.json").read_text())
    assert [r["animal"] for r in reports] == ["dog", "cat", "horse"]
    for row in reports:
        actor = row["animal"]
        assert row["lead_left"] == (actor == "cat")
        clip = tmp / (actor + "-run.glb")
        if actor == "cat":
            milla.verify(clip)
        data = measure(clip, actor, row["lead_left"])
        assert data["period_frames"] == row["period_frames"]
        assert data["feet"] == row["feet"]
        assert data["withers_m"] == row["withers_m"]
        assert len(row["comparison"]) == len(data["comparison"])
        for src, actual in zip(row["comparison"], data["comparison"]):
            for key, value in actual.items():
                if key in ("skin_h", "delta_h"):
                    assert abs(value - src[key]) < .00015, (src, actual)
                else:
                    assert src[key] == value, (src, actual)
        print(actor, "matched", len(row["comparison"]), "silhouettes and 8 contact events")


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        verify(Path(directory))
