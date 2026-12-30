"""Print a launch command and package a Godot project for distribution."""
import os
from pathlib import Path
import shlex
import tempfile
import zipfile


def play_command(folder):
    """Keep the editor and project paths intact when pasted into a shell."""
    return shlex.join([os.environ.get("GODOT", "godot"), "--path", str(folder)])


def write_project(archive, sources):
    """Use only the named project files. Ignore timestamps, permissions and editor caches."""
    archive = Path(archive)
    target = archive.resolve()
    if any(source.resolve() == target for source in sources.values()):
        raise ValueError(f"{archive} is a project input. Choose a separate ZIP path.")
    archive.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=archive.parent) as temp:
        path = Path(temp) / "game.zip"
        with zipfile.ZipFile(path, "w") as bundle:
            for name in sorted(sources, key=lambda n: (n != "project.godot", n)):
                entry = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
                entry.create_system = 3
                entry.external_attr = 0o100644 << 16
                bundle.writestr(entry, sources[name].read_bytes(),
                                compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        path.replace(archive)
    print(f"Wrote {archive} ({len(sources)} files, {archive.stat().st_size} bytes)")
