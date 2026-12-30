"""Verify relocated outputs without rebuilding. Add --godot to exercise their consumers."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SHOT = ROOT/"goose-shot"


def check(tmp, godot):
    project = tmp/"artist"
    project.mkdir()
    manifest = project/"exports.json"
    plan = json.loads((ROOT/"game-effects.json").read_bytes())
    # Keep the ordinary CLI suite small. The engine check covers every
    # manifest output kind, plus a model using material variants.
    if godot:
        game = json.loads((ROOT/"game-assets.json").read_bytes())
        plan["targets"] = game["targets"]
        plan["assets"].extend(game["assets"])
        plan["assets"].append({"id":"team", "film":"examples/game/wayfinder.goose",
                               "outputs":[{"kind":"model", "path":"build/game/team.glb"}]})
        (project/"examples").mkdir()
        shutil.copyfile(ROOT/"examples/budgets.json", project/"examples/budgets.json")
    else:
        plan["assets"] = [plan["assets"][0], plan["assets"][-1]]
    for item in plan["assets"]:
        item["film"] = str(ROOT/item["film"])
    manifest.write_text(json.dumps(plan))

    def run(*args, expected="", **env):
        result = subprocess.run([SHOT, "assets", *args], cwd=tmp, text=True, capture_output=True,
                                env=dict(os.environ, **env), timeout=240)
        report = json.loads(result.stdout)
        assert result.returncode == (2 if expected else 0), (args, report, result.stderr)
        assert not expected or expected in str(report["errors"]), (expected, report)
        return report

    run(manifest, "--package", "build/game", expected="overlaps an output")
    assert not (project/"build").exists()
    run(manifest, "--plan", "--package", "kit", expected="choose")
    first = run(manifest, "--only", "guard", "--package", "first")
    assert first["built"] == first["bundle"]["assets"] == ["guard"]
    run(manifest, "--package", "first", expected="already exists")
    # A previous pose's spare source must never enter a fresh package.
    (project/"build/game/guard.node-99.gdshader").write_text("obsolete")
    result = run(manifest, "--package", "complete kit")
    assert result["skipped"] == ["guard"] and result["bundle"]["manifest"] == "complete kit/bundle.json"
    kit = tmp/"relocated kit"
    (project/"complete kit").rename(kit)
    metadata = kit/"bundle.json"
    original = metadata.read_bytes()
    doc = json.loads(original)
    assert str(tmp) not in str(doc) and str(ROOT) not in str(doc)
    assert doc["build"]["debug"] == (os.getenv("SHOT_DEBUG") == "1")
    assert doc["assets"][0]["outputs"][0]["arguments"] == ["--at", "f12"]
    assert doc["assets"][0]["outputs"][0]["adapters"] == ["godot/goose_shader.gd"]
    files = {f["path"]:f for f in doc["files"]}
    assert len(files) == result["bundle"]["files"]
    assert all("node-99" not in p for p in files) and not list(kit.rglob("*.goose"))
    texture = "files/build/game/guard.tex-0.png"
    table = "files/build/game/guard.shaders.json"
    assert files[texture]["role"] == "texture" and files[table]["role"] == "shader_bindings"
    if godot:
        assert files["files/build/game/dominoes-cost.json"]["role"] == "asset_report"
    plan["assets"][0]["options"]["at"] = "f9999"
    manifest.write_text(json.dumps(plan))
    run(manifest, "--package", "failed", expected="f9999")
    assert not (project/"failed").exists()
    shutil.rmtree(project)

    def verify(*flags, expected="", **env):
        return run("--verify", kit, *flags, expected=expected, GOOSEW="/no/compiler",
                   WTIME_AOT_BIN="/no/compiler", **env)

    assert verify()["verified"]["files"] == len(files)
    for name in (texture, table, "godot/goose_shader.gd"):
        path = kit/name
        data = path.read_bytes()
        path.write_bytes(data[::-1])
        verify(expected="SHA-256 mismatch")
        path.unlink()
        verify(expected="missing bundle file")
        changed = json.loads(original)
        changed["files"] = [f for f in changed["files"] if f["path"] != name]
        metadata.write_text(json.dumps(changed))
        verify(expected=Path(name).name)
        metadata.write_bytes(original)
        path.write_bytes(data)
    other = kit/"unrelated.png"
    other.symlink_to(kit/texture)
    verify(expected="symlink")
    other.unlink()
    other.write_bytes(b"obsolete")
    verify(expected="unlisted")
    other.unlink()
    bad = json.loads(original)
    bad["files"][0]["path"] = "../outside"
    metadata.write_text(json.dumps(bad))
    verify(expected="relative bundle path")
    metadata.write_bytes(original)
    verify("--godot", expected="Godot bundle check failed", GODOT="/bin/true")
    if godot:
        prior = {p:p.stat().st_mtime_ns for p in kit.rglob("*")}
        engine = verify("--godot")["verified"]["godot"]
        assert prior == {p:p.stat().st_mtime_ns for p in kit.rglob("*")}
        rows = {(r["asset"], r["kind"]):r for r in engine["checked"]}
        assert rows["guard", "godot"]["materials"] == 2
        assert rows["crest", "decals"]["materials"] == 1
        assert rows["signal", "animation"]["material_tracks"] == 2
        assert rows["bonbon", "vat"]["frames"] == 131
        assert rows["dominoes", "animation"]["bodies"] == 11
        assert rows["dominoes", "animation"]["tracks"] == 22
        assert rows["dominoes", "atlas"]["frames"] == 4
        assert rows["team", "model"]["variants"] >= 2
        assert engine["file_only"] == ["files/build/game/impact.exr"]
        # Rehash a complete but incompatible binding. Only loading this
        # exact file in the engine can detect the mesh index mismatch.
        binding = json.loads((kit/table).read_bytes())
        binding["bindings"][0]["mesh"] = 99999
        data = json.dumps(binding).encode()
        (kit/table).write_bytes(data)
        files[table].update(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
        metadata.write_text(json.dumps(doc))
        verify()
        verify("--godot", expected="Shader material does not match the model")
    assert not project.exists()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="shot handoff ") as directory:
        check(Path(directory), args.godot)
    print("Portable handoff, relocation and consumer checks passed" if args.godot else
          "Portable handoff, relocation and integrity checks passed")
