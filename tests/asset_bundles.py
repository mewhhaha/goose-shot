"""Check incremental builds with scene-dependent Godot files and grouped effects."""
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def check(project):
    manifest = project / "effects.json"
    document = json.loads((ROOT / "game-effects.json").read_bytes())
    for item in document["assets"]:
        item["film"] = str(ROOT / item["film"])
    guard, crest, bonbon, signal = document["assets"]
    names = [item["id"] for item in document["assets"]]
    out = project / "build/game"

    def run(built=(), failed=(), error="", clean=False):
        manifest.write_text(json.dumps(document))
        args = [ROOT / "goose-shot", "assets", manifest]
        if clean:
            args.append("--clean")
        result = subprocess.run(args, text=True, capture_output=True)
        data = json.loads(result.stdout)
        assert result.returncode == (2 if failed or error else 0), (result, data)
        assert list(built) == data["built"] and list(failed) == data["failed"], data
        skipped = [name for name in names if name not in built and name not in failed]
        assert data["skipped"] == ([] if "manifest" in data["errors"] else skipped), data
        if error:
            assert error in str(data["errors"]), data

    def snapshot():
        return {p.name: hashlib.sha256(p.read_bytes()).digest() for p in out.iterdir()}

    # Implicit destinations must be reserved before any film runs.
    for path in ["guard.tex-0.png", "guard.node-2.gdshader/icon.png"]:
        signal["outputs"].append({"kind": "still", "path": "build/game/" + path})
        run(error="duplicate destination")
        signal["outputs"].pop()
    for name in ["guard.shaders.json", "crest.decals.json"]:
        signal["outputs"][0]["report"] = "build/game/" + name
        run(error="duplicate destination")
        del signal["outputs"][0]["report"]
    signal["inputs"] = ["build/game/guard.node-1.gdshader"]
    run(error="overlaps an input")
    del signal["inputs"]
    assert not (project / "build").exists()

    run(names)
    good = snapshot()
    assert len(good) == 11, sorted(good)
    table = json.loads((out / "guard.shaders.json").read_bytes())
    assert len(table["bindings"]) == 2
    for binding in table["bindings"]:
        assert b"shader_type spatial" in (out / ("guard" + binding["source"])).read_bytes()
        assert binding["textures"][0]["file"] == ".tex-0.png"
    assert (out / "guard.tex-0.png").read_bytes().startswith(b"\x89PNG")
    assert json.loads((out / "crest.decals.json").read_bytes())["receivers"]
    with (out / "bonbon.gsvat").open("rb") as stream:
        assert stream.read(8) == b"GSVAT001"
    exr = (out / "impact.exr").read_bytes()
    assert b"ViewLayer.CryptoObject" in exr and b"ViewLayer.Depth.Z" in exr
    raw = (out / "signal.glb").read_bytes()
    gltf = json.loads(raw[20:20+int.from_bytes(raw[12:16], "little")])
    assert gltf["cameras"] and "KHR_animation_pointer" in gltf["extensionsUsed"]
    assert sum(c["target"]["path"] == "pointer" for c in gltf["animations"][0]["channels"]) == 2
    run()
    (out / "guard.node-1.gdshader").unlink()
    (out / "crest.decals.json").write_text("bad")
    run(["guard", "crest"])
    assert snapshot() == good
    (out / "guard.tex-0.png").write_bytes(b"damage")
    run(["guard"])
    assert snapshot() == good
    (out / "guard.shaders.json").write_text("corrupt")
    run(["guard"])
    assert snapshot() == good

    # A new shader and metadata have been staged when the still fails.
    # A separate VAT job exceeds its byte budget. Neither group can leak.
    guard["params"] = {"width": 0.13}
    guard["outputs"].append({"kind": "still", "path": "build/game/pose.png",
                             "options": {"at": "f99"}})
    bonbon["outputs"][0]["options"]["vat-mib"] = 1
    run(failed=["guard", "bonbon"], error="exceeds byte limit")
    assert snapshot() == good
    guard["outputs"].pop()
    bonbon["outputs"][0]["options"]["vat-mib"] = 24
    run(["guard"])
    assert snapshot()["guard.shaders.json"] != good["guard.shaders.json"]
    del guard["params"]
    run(["guard"])
    assert snapshot() == good
    target = out / "guard.tex-0.png"
    target.unlink()
    target.symlink_to("crest.png")
    run(failed=["guard"], error="expected a shader file")
    assert target.is_symlink() and snapshot()["crest.png"] == good["crest.png"]
    target.unlink()
    run(["guard"])
    run(names, clean=True)
    assert snapshot() == good
    run()


with tempfile.TemporaryDirectory(dir="build", prefix="asset bundles ") as temp:
    check(Path(temp))
print("Shader and decal sidecars, VAT, multilayer EXR, camera and material animation passed")
