"""Bake and assemble a standalone Breakwater player for Godot 4."""
import argparse
from pathlib import Path
import shutil
import subprocess as sp
import zipfile

ROOT = Path(__file__).resolve().parents[1]
OUT = Path("build/rescue")
GAME = OUT / "game"
PLAYER = Path("examples/game/breakwater")
SOURCES = [PLAYER / name for name in ("project.godot", "breakwater.tscn", "timeline.gd", "breakwater.gd")]
SOURCES += [Path("engine/godot") / name for name in ("goose_vat.gd", "goose_vat.gdshader")]
SOURCES.append(Path("LICENSE"))
PAYLOAD = ("harbor.glb", "tube.gsvat", "canvas.gsvat", "sea.gsvat", "foam.r8")


def build(rig, archive):
    (ROOT / GAME).mkdir(parents=True, exist_ok=True)
    sp.run(["scripts/build", "bench/breakwater.goose", OUT / "bake"], cwd=ROOT, check=True)
    args = [OUT / "bake", "--allow-files", ".", "--allow-fork", "--"]
    if rig:
        args.append(rig.resolve().relative_to(ROOT))
    sp.run(args, cwd=ROOT, check=True)
    for source in SOURCES:
        shutil.copyfile(ROOT / source, ROOT / GAME / source.name)
    if archive:
        with zipfile.ZipFile(archive, "w") as bundle:
            for name in [*(source.name for source in SOURCES), *PAYLOAD]:
                entry = zipfile.ZipInfo(name)
                entry.create_system = 3
                entry.external_attr = 0o100644 << 16
                bundle.writestr(entry, (ROOT / GAME / name).read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
        print(f"Wrote {archive}")
    print(f"Run with godot --path {ROOT / GAME}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rig", type=Path, help="Blender GLB in this checkout, defaults to the included shot")
    parser.add_argument("--zip", type=Path, help="Also write a standalone Godot project ZIP")
    args = parser.parse_args()
    build(args.rig, args.zip)
