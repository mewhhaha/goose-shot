"""Check release archives without compiling films: stable bytes, file modes and rejected downloads."""

import os
from pathlib import Path
import subprocess as sp
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import release


def folder(base):
    kit = base / "kit"
    (kit / "bin").mkdir(parents=True)
    (kit / "bin/film").write_text("#!/bin/sh\n")
    (kit / "bin/film").chmod(0o755)
    (kit / "README.md").write_text("read me\n")
    return kit


with tempfile.TemporaryDirectory(prefix="release test ") as directory:
    tmp = Path(directory)
    sums = []
    for i, name in enumerate(("first", "second")):
        kit = folder(tmp / name)
        os.utime(kit / "README.md", (1000 + i, 1000 + i))
        (kit / "README.md").chmod(0o600 if i else 0o664)
        release.pack(kit, tmp / f"{name}.tar.xz", 1700000000)
        sums.append(release.digest(tmp / f"{name}.tar.xz"))
    assert sums[0] == sums[1], "the same files gave different archives"
    with tarfile.open(tmp / "first.tar.xz") as tar:
        modes = {m.name: m.mode for m in tar if m.isfile()}
        assert modes == {"kit/README.md": 0o644, "kit/bin/film": 0o755}
        assert all(m.uid == 0 and m.mtime == 1700000000 for m in tar)

    def rejected(message):
        p = sp.run([sys.executable, ROOT / "scripts/release.py", downloads, "--verify"], capture_output=True, text=True)
        assert p.returncode and message in p.stderr, p.stderr

    downloads = tmp / "downloads"
    downloads.mkdir()
    (downloads / "film.glb").write_bytes(b"glTF")
    (downloads / "SHA256SUMS").write_text(release.digest(downloads / "film.glb") + "  film.glb\n")
    (downloads / "extra.zip").write_bytes(b"")
    rejected("unlisted or missing files")
    (downloads / "extra.zip").unlink()
    (downloads / "film.glb").write_bytes(b"changed")
    rejected("differs from SHA256SUMS")
    p = sp.run([sys.executable, ROOT / "scripts/release.py", downloads], capture_output=True, text=True)
    assert p.returncode and "Choose a new directory" in p.stderr
print("Release archives are reproducible and changed downloads are rejected")
