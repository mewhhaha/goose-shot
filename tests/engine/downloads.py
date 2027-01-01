"""Rebuild, unpack, import and play the published Godot projects."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

from check import HERE, VALIDATOR

ROOT = HERE.parents[1]
GALLERY = ROOT / "docs/gallery"
GODOT = os.environ.get("GODOT", "godot")
sys.path.insert(0, str(ROOT / "scripts"))
from footfall_game import gallop_clip
from godot_zip import write_project


def archive_writes():
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as temp:
        folder = Path(temp)
        project = folder / "project.godot"
        project.write_bytes(b"project")
        zip_path = folder / "download.zip"
        zip_path.write_bytes(b"previous build")
        try:
            write_project(zip_path, {"project.godot": project, "lost.glb": folder / "lost.glb"})
        except FileNotFoundError:
            pass
        else:
            raise AssertionError("Published an incomplete project")
        assert zip_path.read_bytes() == b"previous build"
        try:
            write_project(project, {"project.godot": project})
        except ValueError:
            pass
        else:
            raise AssertionError("ZIP overwrote a project input")
        assert project.read_bytes() == b"project"


def godot(folder, *args, display=False):
    mode = ["--audio-driver", "Dummy"] if display else ["--headless"]
    result = subprocess.run([GODOT, *mode, "--path", folder, *args], cwd=ROOT, timeout=180,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode or "ERROR:" in result.stdout:
        raise RuntimeError(result.stdout)
    for line in result.stdout.splitlines():
        if line.startswith(("Played ", "Walked ", "OpenGL API")):
            print(line)
    return result.stdout


def unpack(name, builder, folder):
    published = GALLERY / f"{name}-godot.zip"
    rebuilt = folder / published.name
    subprocess.run([sys.executable, builder, "--zip", rebuilt], cwd=ROOT, check=True, timeout=180)
    # Compare the files. zlib and zlib-ng compress the same data to different bytes.
    with zipfile.ZipFile(published) as old, zipfile.ZipFile(rebuilt) as new:
        if old.namelist() != new.namelist() or any(old.read(n) != new.read(n) for n in old.namelist()):
            raise RuntimeError(f"Rebuild {published.name} from {builder}")
    # Exercise the actual download, independent of the source and build directories.
    with zipfile.ZipFile(published) as project:
        entries = project.namelist()
        assert entries[0] == "project.godot" and len(set(entries)) == len(entries)
        assert len(entries) == {"alder-ford": 44, "postmark": 8, "footfall": 14}[name]
        assert project.read("LICENSE") == (ROOT / "LICENSE").read_bytes()
        assert b"F5" in project.read("README.txt")
        assert not {"profile.gd", "walk.gd", "compare.gd", "data/path-mask.png", "proof.gd"}.intersection(entries)
        for item in project.infolist():
            assert item.date_time == (1980, 1, 1, 0, 0, 0) and item.external_attr >> 16 == 0o100644
            assert not item.filename.endswith((".uid", ".import")) and ".godot/" not in item.filename
        target = folder / "Unpacked game"
        project.extractall(target)
    return target


def check_shared_mesh(game):
    # A gallop can reuse only its own animal's geometry and bind data.
    target = game / "wrong.gltf"
    try:
        gallop_clip(game / "cat.glb", game / "dog.glb", target)
    except ValueError as exc:
        assert "changed the shared data" in str(exc) and not target.exists()
    else:
        raise AssertionError("Shared a different animal's mesh")
    only = subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, game / "dog-gallop.gltf"],
                          cwd=ROOT, capture_output=True, text=True)
    assert only.returncode and "Undeclared buffer dog.glb" in only.stderr


def check_game(name, builder, scene, options):
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as temp:
        game = unpack(name, builder, Path(temp))
        if name == "footfall":
            check_shared_mesh(game)
        models = sorted(game.rglob("*.glb")) + sorted(game.rglob("*.gltf"))
        subprocess.run(["node", HERE / "validate.cjs", VALIDATOR, *models], cwd=ROOT, check=True)
        # Start directly from the extracted tree before Godot has generated any local state.
        godot(game, "--fixed-fps", "60", "--quit-after", "12")
        godot(game, "--editor", "--import", scene)
        godot(game, "--editor", "--quit-after", "120", scene, display=options.graphical_editor)
        layout = (game / ".godot/editor/editor_layout.cfg").read_text()
        assert f'current_scene="res://{scene}"' in layout
        print(f"Opened {scene} in the Godot editor")

        # Add probes only after the standalone project has opened successfully.
        shutil.copyfile(HERE / "downloads.gd", game / "proof.gd")
        probe = ["--fixed-fps", "60", "--script", "res://proof.gd"]
        output = godot(game, *probe)
        assert "Played res://" + scene in output
        if name == "alder-ford":
            shutil.copyfile(ROOT / "bench/valley/walk.gd", game / "walk.gd")
            walk = godot(game, "--fixed-fps", "60", "--script", "res://walk.gd")
            assert "Walked 121 stations" in walk
        if options.render:
            # Exercise the compact controls in a second window size. The
            # dedicated Footfall render case uses the full desktop layout.
            window = ["--resolution", "640x400"] if name == "footfall" else []
            output = godot(game, *window, *probe, "--", "--render", display=True)
            assert "Played res://" + scene in output
            shots = [name + "-game"]
            if name == "postmark":
                shots.extend(["postmark-compact", "postmark-tall"])
            for stem in shots:
                shutil.copyfile(game / (stem + ".png"), ROOT / "build" / (stem + ".png"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="render and check gameplay on a display")
    parser.add_argument("--graphical-editor", action="store_true", help="also open the editor on a display")
    options = parser.parse_args()
    (ROOT / "build").mkdir(exist_ok=True)
    archive_writes()
    check_game("alder-ford", "bench/valley.py", "valley.tscn", options)
    check_game("postmark", "scripts/postmark_game.py", "postmark.tscn", options)
    check_game("footfall", "scripts/footfall_game.py", "main.tscn", options)
