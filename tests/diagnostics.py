"""Check machine-readable settings and failures from real standalone films and their compiler."""

import json
import os
from pathlib import Path
import subprocess
import tempfile


def check(project):
    launcher = Path("goose-shot").resolve()

    def run(film, *args, status=0):
        proc = subprocess.run([launcher, film, *args], cwd=project, text=True, capture_output=True)
        assert proc.returncode == status, (film, args, proc)
        if status:
            assert not proc.stdout, (film, args, proc)
            return proc.stderr
        assert not proc.stderr, (film, args, proc)
        return proc.stdout

    def error(film, *args, status=2):
        data = json.loads(run(film, *args, status=status))
        assert data["type"] == "error" and data["version"] == 1 and data["message"], data
        return data

    base = json.loads(run("celadon", "--params", "--json"))
    assert base["version"] == 1 and base["type"] == "params" and base["title"] == "Celadon"
    assert all(p["min"] <= p["default"] == p["value"] <= p["max"] for p in base["params"])
    override = ("--set", "glaze=0.25", "--set", "glaze=0.16")
    params = json.loads(run("celadon", "--json", "--params", *override))
    assert params == json.loads(run("celadon", *override, "--params", "--json"))
    glaze, = [p for p in params["params"] if p["name"] == "glaze"]
    assert glaze == dict(name="glaze", default=0.215, value=0.16, min=0.05, max=0.8)
    assert "glaze=0.16 " in run("celadon", "--params", *override)
    assert not json.loads(run("orbit", "--params", "--json"))["params"]

    for value, code in [("glaze=4", "out_of_range"), ("glaze=NaN", "invalid_number"),
                        ("glaze=bad", "invalid_number"), ("glaze=", "malformed_parameter"),
                        ('missing"\\\n=1', "unknown_parameter")]:
        result = error("celadon", "--set", value, "--params", "--json")
        assert result == error("celadon", "--json", "--lint", "--set", value)
        assert (result["option"], result["value"], result["code"]) == ("--set", value, code)
        assert result["parameter"] == value.split("=")[0]
        if code in ("out_of_range", "invalid_number"):
            assert (result["min"], result["max"]) == (0.05, 0.8)
    for key, value, low, high in [("--jobs", "65", 1, 64), ("--spp", "bad", 1, 65536),
                                   ("--at", "f48", 0, 47), ("--range", "0:48", 0, 47),
                                   ("--size", "0x12", 1, 32768)]:
        result = error("orbit", "--info", key, value, "--json")
        assert (result["option"], result["value"], result["min"], result["max"]) == (key, value, low, high)
    for value in ("0:48", "48:49"):
        assert "invalid frame range" in run("orbit", "--range", value, "--lint", status=2)
        result = error("orbit", "--range", value, "--lint", "--json")
        assert result["message"] == "invalid frame range" and result["code"] == "out_of_range"
        assert result["option"] == "--range" and result["value"] == value and result["max"] == 47
    assert error("orbit", "--lint", "--json", "--spp")["option"] == "--spp"
    assert error("orbit", "--params", "--set", "", "--json")["value"] == ""
    assert error("orbit", "--lint", "--json", "--at", "2s")["max_exclusive"] == 2
    assert error("orbit", "--lint", "--bad", "42", "--json")["code"] == "unknown_option"
    missing = error("orbit", "--input", "missing.glb", "--lint", "--json")
    assert missing["option"] == "--input" and missing["value"] == "missing.glb"
    missing_ply = error("game/ply", "--lint", "--json", "--input", "missing.ply")
    assert (missing_ply["code"], missing_ply["option"], missing_ply["value"]) == (
        "input_error", "--input", "missing.ply")
    (project / "triangle.ply").write_bytes(Path("readers/triangle.ply").read_bytes())
    for key, value in [("--variant", "unknown"), ("--input-camera", "7")]:
        result = error("game/ply", "--input", "triangle.ply", key, value, "--at", "f2", "--lint", "--json")
        assert (result["code"], result["frame"], result["option"], result["value"]) == (
            "invalid_pose", 2, key, value)
    maps = error("orbit", "--lint", "--json", "--map", "0=missing.png", "--map", "1=unused.png")
    assert (maps["option"], maps["value"]) == ("--map", "0=missing.png")
    for extra in [("--still", "no.png"), ("--stills", "no"), ("--export", "no.glb"),
                  ("--scout",), ("--pick", "0,0"), ("--params",), ("--pipe",)]:
        error("orbit", "--lint", "--json", *extra)
    assert not any(project.glob("no*"))

    assert json.loads(run("orbit", "--lint", "--json", "--range", "4:7")) == dict(
        version=1, type="lint", ok=True, frames=4, first=4, last=7, samples_per_frame=1)
    assert json.loads(run("orbit", "--json", "--at", "f0,0.5s,40", "--shutter", "180", "--lint", "--quiet")) == dict(
        version=1, type="lint", ok=True, frames=3, first=0, last=40, selection=[0, 12, 40], samples_per_frame=4)
    assert "checked 48 frames" in run("orbit", "--lint")
    assert not run("orbit", "--lint", "--quiet")

    # Recompile the same path after each edit. A broken source must never
    # run the last working binary or emit any partial success records.
    film = project / "diagnostic film.goose"
    source = f'import shot from "{os.path.relpath("src", project)}";\n' + r'''
fn draw(s: Scene&, f: Frame) {
    var m = Mesh {};
    sphere(m,f.param("size"),1);
    instance(s,add_mesh(s,m),Transform {},Material { roughness: 0.6 });
    if f.number == 2 && f.time > 2.25/24.0 { s.camera.fov = 0; }
}
fn main() {
    film(Film { title:"A \"quoted\" title", frames:4, fps:24,
                params:[Param {"size",0.5,0.1,1}] },draw);
}
'''
    film.write_text(source)
    assert json.loads(run(film.name, "--params", "--json"))["title"] == 'A "quoted" title'
    assert json.loads(run(film.name, "--lint", "--json"))["frames"] == 4
    invalid = error(film.name, "--lint", "--json", "--shutter", "180")
    assert (invalid["code"], invalid["frame"], invalid["sample"], invalid["samples"]) == ("invalid_pose", 2, 3, 4)
    assert "f2 shutter sample 3/4" in run(film.name, "--lint", "--shutter", "180", status=2)

    film.write_text(source.replace('f.param("size")', 'f.param("sie")'))
    typo = error(film.name, "--json", "--at", "f1", "--lint", status=1)
    assert (typo["code"], typo["frame"], typo["parameter"]) == ("unknown_parameter", 1, "sie")
    assert "unknown film parameter" in run(film.name, "--lint", status=1)

    film.write_text(source.replace("roughness", "roughnes"))
    failed = error(film.name, "--lint", "--json", status=1)
    assert failed["code"] == "compile"
    first = failed["diagnostics"][0]
    assert Path(first["file"]).name == film.name and first["line"] == 6 and first["column"] > 0
    assert "roughness" in first["message"] and first["severity"] == "error"
    assert ":6:" in run(film.name, "--lint", status=1)


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory).resolve())
    print("JSON controls, lint, option errors, authored poses and compiler diagnostics passed")
