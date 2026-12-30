"""Exercise suite selection and failure reporting without external engines."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
import shlex
import subprocess as sp
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent / "engine"))
import suite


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


selection()
completion()
print("Engine suite selection, continuation, retry and completion checks passed")
