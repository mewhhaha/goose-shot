"""Build the ASCII PLY reader in an independent project with one decode per film."""
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SHOT = ROOT / "goose-shot"


def check(project):
    source = (ROOT / "examples/game/ply.goose").read_text()
    source = source.replace("../../src", os.path.relpath(ROOT/"src", project))
    source = source.replace("../../readers", ".")
    source = source.replace("draw,ply::read", "draw,counted")
    source += '''
fn counted(s: Scene&, file: const importer::File&, log: importer::Result&) -> const u8[:] {
    write_stderr("read PLY once\\n");
    return ply::read(s,file,log);
}
'''
    (project/"preview.goose").write_text(source)
    reader = (ROOT / "readers/ply.goose").read_text().replace("../src",os.path.relpath(ROOT/"src",project))
    (project/"ply.goose").write_text(reader)
    data = (ROOT / "readers/triangle.ply").read_bytes()
    path = project / "sample.PLY"
    path.write_bytes(data)
    # This project stores a text tint where another asset might later
    # request a shader image. PLY discovers it only while decoding.
    color = project / "guard colors.tex-0.png"
    color.write_text("0.3 0.6 0.9\n")
    subprocess.run([SHOT, "build", "preview.goose"], cwd=project, check=True)

    def run(*args, expected="", reads=1):
        command = ["build/preview", "--allow-files", ".", "--allow-fork", "--", "--input", path.name, *args]
        result = subprocess.run(command, cwd=project, capture_output=True, text=True)
        assert result.returncode == (2 if expected else 0), (result.stderr, args)
        assert expected in result.stderr and result.stderr.count("read PLY once") == reads, (args, result.stderr)
        return result.stdout

    reader, = json.loads(run("--readers",reads=0))["readers"]
    assert reader["suffixes"] == [".ply"] and "units" in reader["options"] and "triangles" in reader["features"]
    frames = [json.loads(row) for row in run("--fit","--qa","--qa-strict").splitlines()]
    assert frames[-1]["frames"] == 4 and frames[-1]["issues"] == 0
    run("--range","0:3","--shutter","180","--temporal","3","--lint")
    settings = ["--reader-option","units=cm","--reader-option","color-file="+color.name,"--require-input","positions"]
    output = project / "preview.glb"
    record = json.loads(run(*settings,"--quiet","--input-deps","--fit","--export",output.name))
    assert record["files"] == [color.name]
    glb = output.read_bytes()
    n, = struct.unpack_from("<I",glb,12)
    model = json.loads(glb[20:20+n])
    assert abs(model["accessors"][0]["max"][1] - .01) < 1e-6
    assert model["materials"][0]["pbrMetallicRoughness"]["baseColorFactor"][:3] == [.3,.6,.9]
    run("--require-input","joints",expected="sample.PLY [ascii-ply] required input feature",reads=0)
    run("--reader-option","bogus=yes",expected="sample.PLY [ascii-ply] unknown reader option",reads=0)
    run(*settings,"--reader-option","units=m",expected="duplicate reader option",reads=0)
    run("--clip","0",expected="static models only",reads=0)
    for bad in (b"nothing", data.replace(b"ascii",b"binary"), data.replace(b"3 0 1 2",b"3 0 1 3"),
                data.replace(b"-0.7",b"1e500"),data.replace(b"3 0 1 2",b"3 0 0 2"),data + b"oops"):
        path.write_bytes(bad)
        run("--export",output.name,expected="sample.PLY [ascii-ply] line ")
        assert output.read_bytes() == glb
    path.write_bytes(data)
    item = {"id":"painted","film":"preview.goose","input":path.name,
            "reader_options":{"color-file": color.name},"require_input":["positions"],
            "outputs":[{"kind":"model","path":"out/sample.glb"}]}
    manifest = project/"models.json"

    def build(status):
        manifest.write_text(json.dumps({"version":1,"assets":[item]}))
        result = subprocess.run([SHOT,"assets",manifest], cwd=project, capture_output=True, text=True)
        assert result.returncode == (2 if status == "failed" else 0), (result.stdout, result.stderr)
        assert json.loads(result.stdout)[status] == ["painted"], result.stdout

    build("built")
    build("skipped")
    original = (project/"out/sample.glb").read_bytes()
    guard = {"id":"guard", "film":str(ROOT/"examples/game/aegis.goose"),
             "outputs":[{"kind":"godot","path":"guard colors.glb"}]}
    late = dict(item, outputs=[{"kind":"godot","path":"out/sample.glb"}])
    for group, tint in [([item, guard], "0.3 0.6 0.9\n"), ([guard, item], "0.6 0.5 0.4\n"),
                        ([guard, late], "0.7 0.2 0.3\n")]:
        # Exercise a cached dependency, a fresh decode with the writer
        # listed first and a decode before a missing-shader export error.
        color.write_text(tint)
        manifest.write_text(json.dumps({"version":1,"assets":group}))
        result = subprocess.run([SHOT,"assets",manifest], cwd=project, capture_output=True, text=True)
        report = json.loads(result.stdout)
        assert result.returncode == 2 and "shadows reader input" in report["errors"]["manifest"], report
        assert not report["built"] and not (project/"guard colors.glb").exists()
        assert color.read_text() == tint and (project/"out/sample.glb").read_bytes() == original
    # A broken film or PLY can fail before the reader reports the tint.
    for broken in (project/"preview.goose", path):
        valid = broken.read_bytes()
        broken.write_bytes(b"fn broken(")
        result = subprocess.run([SHOT,"assets",manifest], cwd=project, capture_output=True, text=True)
        report = json.loads(result.stdout)
        assert result.returncode == 2 and "shadows reader input" in report["errors"]["manifest"], report
        assert not report["built"] and color.read_text() == tint and not (project/"guard colors.glb").exists()
        broken.write_bytes(valid)
    color.write_text("0.9 0.2 0.1")
    build("built")
    latest = (project/"out/sample.glb").read_bytes()
    assert latest != original
    color.unlink()
    build("failed")
    assert latest == (project/"out/sample.glb").read_bytes()
    item.pop("reader_options")
    build("built")
    build("skipped")


with tempfile.TemporaryDirectory(prefix="ply project ") as folder:
    check(Path(folder))
print("external reader, one decode, fit, QA, GLB, dependency tracking and failure recovery passed")
