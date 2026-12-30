"""Check file mapping, CLI sample timing and failure-safe publication."""
from pathlib import Path
import struct
import subprocess as sp
from tempfile import TemporaryDirectory


def run(program, *args, error=()):
    result = sp.run([Path("build/tests") / program, "--allow-files", ".", "--", *args],
                    capture_output=True, text=True)
    log = result.stdout + result.stderr
    assert result.returncode == (2 if error else 0), (args, result.returncode, log)
    assert all(part in log for part in error), (args, error, log)
    return log


def check(tmp):
    sp.run(["scripts/build", "tests/fixtures/vat_motion.goose", "build/tests/vat-motion"], check=True)
    path = tmp / "plane motion.gsvat"
    save = ["--export-vat", path]
    log = run("vat-motion", *save, "--at", "f0,f1", "--vat-substeps", "2")
    raw = path.read_bytes()
    assert "3 samples" in log and "2 x 4x3 RGBA32F" in log
    assert struct.unpack_from("<8s6I", raw) == (b"GSVAT001", 4, 2, 3, 4, 3, 1)
    assert struct.unpack_from("<6f", raw, 32) == (-0.5, 0, -0.5, 0.75, 0, 0.5)
    start, size = struct.unpack_from("<2I", raw, 56)
    assert size == len(raw) == start + 384 == 564
    assert struct.unpack_from("<3f4I", raw, 64) == (0, 0.125, 0.25, 0, 1, 2, 3)
    for i, x in enumerate([-0.5, -0.375, -0.25]):
        assert struct.unpack_from("<f", raw, start + 64*i) == (x,)
        assert struct.unpack_from("<4f", raw, start + 192 + 64*i) == (0, 1, 0, 0)

    for args, why in [
        (["--at", "f0,f2,f3"], ("f2 -", "UV layout", "sample 1", "vertex 1")),
        (["--at", "f1,f2", "--vat-substeps", "2"], ("f1 -", "sample 1", "vertex 2")),
        (["--at", "f0,f3"], ("f3 -", "topology", "face 0")),
        (["--at", "f0,f4"], ("f4 -", "changed mesh")),
        (["--vat-instance", "9"], ("f0 -", "missing vertex animation instance")),
        (["--at", "f1"], ("at least two frames",)),
        (["--vat-limit", "3"], ("texture dimensions",)),
        (["--export-animation", tmp / "bad.glb"], ("other output options",)),
        (["--shutter", "180"], ("without shutter",)),
        (["--export-vat", path], ("choose one",)),
    ]:
        run("vat-motion", *save, *args, error=why)
        assert path.read_bytes() == raw
    run("vat-motion", "--export-vat", tmp / "bad.glb", error=("expects a .gsvat file",))
    run("vat-motion", "--vat-limit", "2048", error=("require --export-vat",))
    assert not (tmp / "bad.glb").exists()

    # Bonbon's direct time samples and the CLI's extracted scene instance match.
    run("bonbon", *save)
    raw = path.read_bytes()
    assert raw == Path("build/tests/vat-api.gsvat").read_bytes()
    run("bonbon", *save, "--vat-mib", "1", error=("exceeds byte limit",))
    assert path.read_bytes() == raw
    run("bonbon", *save, "--at", "f3,f6,f15", "--vat-instance", "1")
    assert struct.unpack_from("<3f", path.read_bytes(), 64) == struct.unpack("<3f", struct.pack("<3f", 0, 0.1, 0.4))


if __name__ == "__main__":
    with TemporaryDirectory(dir="build") as directory:
        check(Path(directory))
    print("vertex animation CLI tests passed")
