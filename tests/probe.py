"""Offline capability checks on the real launcher and on a clean project."""
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile

root = Path(__file__).resolve().parents[1]
launcher = root / "goose-shot"


def run(*args, expected=0, **kwargs):
    p = sp.run([launcher, *args], text=True, capture_output=True, timeout=60, **kwargs)
    assert p.returncode == expected, (args, p.returncode, p.stdout, p.stderr)
    return p.stdout


names = run("list", cwd=root).splitlines()
at_home = json.loads(run("list", "--json", cwd=root))
assert at_home["version"] == 1
assert [e["name"] for e in at_home["examples"]] == names
for entry in at_home["examples"]:
    assert (root / entry["source"]).is_file() and entry["missing"] == []
    assert all((root / p).is_file() for p in entry["inputs"])
run("list", "--bogus", expected=2)
run("probe", "--bogus", expected=2)
run("probe", "--examples", "--strict", expected=2, stdin=sp.DEVNULL)
run("probe", "list", "--json", expected=2, stdin=sp.DEVNULL)
run("list", "--json", "extra", expected=2)
run("--version", "--json", expected=2)
have = json.loads(run("probe", "--json", cwd=root))
assert have["version"] == 1
assert have["goose_shot"] == (root / "VERSION").read_text().strip()
assert run("--version").strip() == "Goose Shot " + have["goose_shot"]
assert have["host"]["minimum_glibc"] == "2.38"
assert have["preview"]["hardware"] is None
assert have["preview"]["devices"] is None
assert have["preview"]["default"] == "auto" and have["preview"]["cpu_fallback"]
assert "glb" in have["capabilities"]["models"]
assert set(have["optional"]) == {"ffmpeg", "ffprobe", "godot", "blender"}
assert not have["missing_example_inputs"]
if have["ready"]:
    assert all(record["runnable"] for record in have["build"]["compilers"].values())
    assert have["problems"] == []

with tempfile.TemporaryDirectory(prefix="shot probe ") as tmp:
    project = Path(tmp)
    env = dict(os.environ, GOOSEW=str(project / "no goose"), WTIME_AOT_BIN=str(project / "no wtime"),
               SHOT_CPU="unknown", GODOT=str(project / "no godot"), BLENDER=str(project / "no blender"))
    data = json.loads(run("probe", "--json", cwd=project, env=env))
    assert not data["ready"]
    assert all(c["path"] is None and not c["runnable"] for c in data["build"]["compilers"].values())
    assert data["optional"]["godot"]["path"] is None
    for value in ("GOOSEW", "WTIME_AOT_BIN", "SHOT_CPU"):
        assert value in str(data["problems"])
    strict = json.loads(run("probe", "--strict", "--json", expected=2, cwd=project, env=env))
    assert strict["problems"] == data["problems"]
    films = json.loads(run("list", "--json", cwd=project))["examples"]
    assert [f for f in films if f["missing"]] == data["missing_example_inputs"]
    broken = {f["name"]: f["missing"] for f in films if f["missing"]}
    assert broken["game/breakwater"] == ["examples/game/breakwater.glb"]
    assert broken["rig/postmark"] == ["examples/rig/postmark.cues"]
    assert not list(project.iterdir())
print("Capability probe, explicit overrides and runtime inputs passed")
