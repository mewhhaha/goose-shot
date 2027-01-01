"""Exercise launch commands, suite selection and failure reporting without external engines."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import os
from pathlib import Path
import shlex
import shutil
import subprocess as sp
import sys
import tempfile
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent / "engine"))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import suite
from godot_zip import play_command, write_project


def launch():
    project = Path("/tmp/Artist's folder/Project $3 (final)")
    for engine in ("godot", "/opt/Godot Editor/Godot 4.7"):
        with patch.dict(os.environ, {"GODOT": engine}):
            assert shlex.split(play_command(project)) == [engine, "--path", str(project)]
    with patch.dict(os.environ, {}, clear=True):
        assert play_command(Path("build/game")) == "godot --path build/game"


def archive_paths():
    # A conflict with a known project input must fail before invoking
    # the compiler or replacing a previous build. This copy has no tools.
    cases = {
        "scripts/cascade_game.py": ["examples/game/cascade/project.godot", "build/cascade-game/cascade.glb"],
        "scripts/postmark_game.py": ["examples/rig/postmark.cues", "build/postmark-game/tall.glb"],
        "scripts/footfall_game.py": ["examples/game/footfall/project.godot", "examples/game/footfall/meadow.jpg",
                                     "examples/rig/shorthair.jpg", "build/footfall-game/dog.glb",
                                     "build/footfall-game/dog-gallop.gltf"],
        "scripts/breakwater_game.py": ["engine/godot/goose_vat.gd", "build/rescue/game/foam.r8"],
        "bench/valley.py": ["engine/godot/goose_chunks.gd", "build/valley/game/valley.tscn"],
    }
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        for name in (*cases, "scripts/godot_zip.py", "tests/engine/check.py"):
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(Path(__file__).resolve().parents[1] / name, root / name)
        for builder, paths in cases.items():
            for name in (*paths, "LICENSE"):
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(b"previous contents")
                result = sp.run([sys.executable, builder, "--zip", name], cwd=root,
                                capture_output=True, text=True)
                assert result.returncode and "is a project input" in result.stderr, result
                assert target.read_bytes() == b"previous contents"
        # A custom download name need not end in .zip.
        output = root / "My game" / "download"
        with redirect_stdout(StringIO()):
            write_project(output, {"LICENSE": root / "LICENSE"})
        with zipfile.ZipFile(output) as archive:
            assert archive.read("LICENSE") == b"previous contents"


def selection():
    command = ["engine checks/suite.py", "--only", "events", "viseme", "--render",
               "--only", "viseme", "pinna", "events", "variants"]
    out, err = StringIO(), StringIO()
    errors = [FileNotFoundError("missing"), sp.CalledProcessError(1, ["consumer"]),
              sp.TimeoutExpired("consumer", 5), None]
    with patch.object(suite.os, "chdir"), patch.object(Path, "mkdir"):
        with patch.object(sys, "argv", command), patch.object(suite, "check", side_effect=errors) as run:
            with redirect_stdout(out), redirect_stderr(err):
                assert suite.main() == 1
    names = ["events", "viseme", "pinna", "variants"]
    assert [call.args for call in run.call_args_list] == [(name, True) for name in names]
    assert err.getvalue().count("FAIL ") == 3 and "PASS variants" in out.getvalue()
    assert "1/4 engine checks passed" in out.getvalue()
    retry = shlex.split(out.getvalue().split("Retry with ")[1])
    assert retry == ["python3", command[0], "--render", "--only", *names[:-1]]


def completion():
    expected = suite.CONFIRMATION["events"]
    for text in ("", suite.CONFIRMATION["viseme"], expected + "\nSCRIPT ERROR: bad frame", expected):
        result = sp.CompletedProcess(["godot"], 0, stdout=text)
        with patch.object(suite.sp, "run", return_value=result), redirect_stdout(StringIO()):
            try:
                suite.playback("events")
            except RuntimeError:
                assert text != expected
            else:
                assert text == expected


launch()
archive_paths()
selection()
completion()
print("Engine launch, suite selection, continuation, retry and completion checks passed")
