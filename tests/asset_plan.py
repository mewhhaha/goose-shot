"""Plan and run a generated model, its icon and a consumer of that icon."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def check(project):
    source = project/"prop.goose"
    original = (ROOT/"examples/orbit.goose").read_text().replace("../src", os.path.relpath(ROOT/"src", project))
    source.write_text(original)
    mesh = {"id":"mesh", "film":source.name, "outputs":[{"kind":"model", "path":"out/prop.glb"}]}
    icon = {"id":"icon", "film":source.name, "input":"out/prop.glb", "depends_on":["mesh"],
            "outputs":[{"kind":"still", "path":"out/icon.png", "options":{"fit":True, "size":"64x64"}}]}
    mapped = {"id":"mapped", "film":source.name, "maps":{"0":"out/icon.png"}, "depends_on":["icon"],
              "outputs":[{"kind":"model", "path":"out/mapped.glb"}]}
    other = {"id":"other", "film":"absent.goose", "outputs":[{"kind":"model", "path":"out/other.glb"}]}
    manifest = project/"art.json"
    jobs = [mapped, other, icon, mesh]

    def save():
        manifest.write_text(json.dumps({"version":1, "assets":jobs}))

    def run(*flags, file=manifest, problem="", env=None):
        p = subprocess.run([ROOT/"goose-shot", "assets", file.name, *flags], cwd=project, text=True,
                           env=env, capture_output=True, timeout=120)
        result = json.loads(p.stdout)
        assert p.returncode == (2 if problem else 0), (flags, result, p.stderr)
        assert not problem or problem in str(result["errors"]), result
        return result

    # No cache, tools, output directories or writes required for inspection.
    save()
    order = ["mesh", "icon", "mapped"]
    subset = ["--only", "mapped"]
    before = list(project.iterdir())
    plan = run("--plan", *subset, env=dict(os.environ, GOOSEW="/no/compiler"))
    rows = plan["plan"]
    signature = plan["manifest_sha256"]
    assert signature == hashlib.sha256(manifest.read_bytes()).hexdigest()
    guard = ["--expect-manifest", signature]
    manifest.write_bytes(manifest.read_bytes() + b"\n")
    run(*subset, *guard, "--package", "stale", problem="manifest changed")
    assert list(project.iterdir()) == before
    save()
    assert [r["id"] for r in rows] == order
    assert rows[0]["reason"] == "toolchain_unavailable"
    assert rows[1]["generated_inputs"] == ["out/prop.glb"] and rows[1]["depends_on"] == ["mesh"]
    assert rows[1]["outputs"] == ["out/icon.png"] and rows[1]["action"] == "check"
    assert rows[0]["sources"] == [source.name]
    run("--only", "unknown", problem="unknown asset")
    mesh["depends_on"] = ["missing"]
    save()
    run(problem="unknown asset missing")
    mesh["depends_on"] = ["mapped"]
    save()
    run("--plan", problem="cycle")
    run(problem="cycle")
    del mesh["depends_on"]
    icon["depends_on"] = []
    save()
    run(problem="add mesh to depends_on")
    icon["depends_on"] = ["mesh"]
    save()
    assert list(project.iterdir()) == before

    # A missing unrelated film stays uncompiled. Selection is transitive.
    assert run(*subset, *guard, "--no-overwrite")["built"] == order
    assert not (project/"out/other.glb").exists()
    assert len(list((project/"build/.shot-assets/films").iterdir())) == 1

    def times():
        return {p:p.stat().st_mtime_ns for p in project.rglob("*")}
    prior = times()
    rows = run("--dry-run", *subset)["plan"]
    assert [r["action"] for r in rows] == ["skip"]*3 and all(r["reason"] == "cached" for r in rows)
    assert len(rows[0]["sources"]) > 1 and times() == prior
    assert run("--only", "icon", "--only", "mapped", "--no-overwrite")["skipped"] == order

    # Repairing an upstream product can yield byte-identical input.
    model = project/"out/prop.glb"
    model.write_bytes(b"damage")
    rows = run("--plan", *subset)["plan"]
    assert rows[0]["reason"] == "output_changed" and rows[0]["path"] == "out/prop.glb"
    assert rows[1]["action"] == "check"
    run(*subset, "--no-overwrite", "--package", "blocked", problem="output already exists")
    assert model.read_bytes() == b"damage" and not (project/"blocked").exists()
    repair = run(*subset)
    assert repair["built"] == ["mesh"] and repair["skipped"] == ["icon", "mapped"]
    source.write_text(original+"\n")
    row = run("--plan", *subset)["plan"][0]
    assert row["reason"] == "source_changed" and row["path"] == "prop.goose"
    source.write_text(original)
    mesh["options"] = {"at":"f12"}
    other["film"] = source.name
    save()
    assert run("--plan", *subset)["plan"][0]["reason"] == "settings_changed"
    assert run("--clean", "--only", "mesh")["built"] == ["mesh"]
    run(*subset)

    # Failed second output blocks both dependents, even with usable old files.
    before = {p:p.read_bytes() for p in (project/"out").iterdir()}
    mesh["outputs"].append({"kind":"still", "path":"out/bad.png", "options":{"at":"f9999"}})
    save()
    failed = run(problem="f9999")
    assert failed["built"] == ["other"] and failed["failed"] == order, failed
    assert failed["blocked"] == {"icon":["mesh"], "mapped":["icon"]}
    diagnostic, = failed["diagnostics"]
    assert diagnostic["asset"] == "mesh" and diagnostic["output_index"] == 1
    assert diagnostic["path"] == "out/bad.png" and "f9999" in diagnostic["arguments"]
    assert not (project/"out/bad.png").exists() and all(p.read_bytes() == data for p,data in before.items())
    mesh["outputs"].pop()
    mesh["inputs"] = ["missing.dat"]
    save()
    missing = run("--plan", problem="missing input")
    assert missing["blocked"] == failed["blocked"]
    del mesh["inputs"]
    save()
    assert run()["skipped"] == ["other", *order]

    # Ownership is per manifest and covers its entire declared namespace.
    peer = project/"props.json"
    def claim(path, kind="model"):
        peer.write_text(json.dumps({"version":1,"assets":[{"id":"peer","film":source.name,
                                  "outputs":[{"kind":kind,"path":path}]}]}))
    claim("out/prop.glb")
    run("--plan", file=peer, problem="art.json/mesh")
    run("--clean", file=peer, problem="props.json/peer")
    jobs.append({"id":"guard","film":source.name,"outputs":[{"kind":"godot","path":"out/guard.glb"}]})
    save()
    run(*subset)
    claim("out/guard.tex-3.png", "still")
    run(file=peer, problem="shader bundle")
    claim("out/other.glb")
    jobs.remove(other)
    save()
    run("--plan", *subset)
    run(file=peer, problem="art.json/other")  # planning doesn't relinquish claims
    run(*subset)
    assert run(file=peer)["built"] == ["peer"]
    assert run(file=peer)["skipped"] == ["peer"]
    # Manifests using declared generated inputs can still protect
    # previously unknown files consumed by custom readers.
    (project/"triangle.ply").write_bytes((ROOT/"readers/triangle.ply").read_bytes())
    (project/"tint.txt").write_text("0.3 0.4 0.5")
    jobs.pop()
    jobs.append({"id":"painted", "film":str(ROOT/"examples/game/ply.goose"),
                 "input":"triangle.ply", "reader_options":{"color-file":"tint.txt"},
                 "inputs":["out/icon.png"], "depends_on":["icon"],
                 "outputs":[{"kind":"model", "path":"out/painted.glb"}]})
    save()
    assert run("--only", "painted")["built"] == ["painted"]
    assert run("--only", "painted")["skipped"] == ["mesh", "icon", "painted"]
    (project/"tint.txt").write_text("0.7 0.4 0.5")
    row = run("--plan", "--only", "painted")["plan"][-1]
    assert row["reason"] == "reader_input_changed" and row["path"] == "tint.txt"
    assert run("--only", "painted")["built"] == ["painted"]
    # Removing a peer releases that peer's claims without deleting its files.
    peer.unlink()
    jobs.append(other)
    save()
    assert run("--plan", "--only", "other")["plan"][0]["id"] == "other"


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="asset plan ") as directory:
        check(Path(directory))
    print("Asset planning, prerequisites, diagnostics, recovery and ownership passed")
