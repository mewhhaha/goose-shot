"""Integration tests for ./goose-shot assets, including publication rollback."""
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from unittest.mock import patch
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import assets


def png(color):
    def chunk(name, body):
        return struct.pack(">I", len(body))+name+body+struct.pack(">I", zlib.crc32(name+body))
    header = struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) +
            chunk(b"IDAT", zlib.compress(bytes([0, *color]))) + chunk(b"IEND", b""))


def external_gltf(folder):
    # Three positions, normals, UVs and indices. The image is shared with
    # a second job that assigns the same file through a material override.
    positions = [0,0,0, 1,0,0, 0,1,0]
    (folder/"body.bin").write_bytes(struct.pack("<24f3H", *positions, *([0,0,1]*3), 0,0,1,0,0,1, 0,1,2))
    doc = {"asset":{"version":"2.0"}, "scene":0, "scenes":[{"nodes":[0]}],
           "nodes":[{"mesh":0}], "buffers":[{"uri":"body.bin", "byteLength":102}],
           "bufferViews":[{"buffer":0, "byteOffset":i, "byteLength":n}
                          for i,n in [(0,36),(36,36),(72,24),(96,6)]],
           "accessors":[{"bufferView":i, "componentType":5123 if i==3 else 5126, "count":3, "type":kind}
                        for i,kind in enumerate(["VEC3","VEC3","VEC2","SCALAR"])],
           "images":[{"uri":"red%20paint.png"}], "textures":[{"source":0}],
           "materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}],
           "meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2},
                                      "indices":3,"material":0}]}]}
    doc["accessors"][0].update(min=[0,0,0], max=[1,1,0])
    (folder/"part.gltf").write_text(json.dumps(doc))


def rollback(folder):
    # A sidecar may appear after planning, while its model is still being
    # rendered. Reject the whole group and preserve the other writer's file.
    model, table = folder / "guard.glb", folder / "guard.shaders.json"
    group = {model:folder / "new-model", table:folder / "new-table"}
    for source in group.values():
        source.write_text("generated")
    table.write_text("edited")
    try:
        assets.publish(group, no_overwrite=True)
        raise AssertionError("publication should preserve an existing sidecar")
    except ValueError as error:
        assert "output already exists" in str(error)
    assert not model.exists() and table.read_text() == "edited"

    pairs = {}
    for i in range(3):
        path = folder / f"prior-{i}"
        path.write_text(f"good-{i}")
        new = folder / f"next-{i}"
        new.write_text(f"new-{i}")
        pairs[path] = new
    replace = Path.replace

    def fail(source, dest):
        if source.name == "next-2":
            raise OSError("test interrupted replacement")
        return replace(source, dest)
    with patch.object(Path, "replace", fail):
        try:
            assets.publish(pairs)
            raise AssertionError("replacement should fail")
        except OSError as error:
            assert "test interrupted" in str(error)
    assert [p.read_text() for p in pairs] == ["good-0", "good-1", "good-2"]

    palette = folder / "palette"
    palette.write_bytes(b"old")
    inputs = assets.snapshot([palette])
    stage = folder / "second-stage"
    stage.mkdir()
    pairs = {dest:stage / source.name for dest, source in pairs.items()}
    for source in pairs.values():
        source.write_bytes(b"new")

    def change_palette(source, dest):
        if source.name == "next-2":
            palette.write_bytes(b"changed")
        return replace(source, dest)

    with patch.object(Path, "replace", change_palette):
        try:
            assets.publish(pairs, inputs)
            raise AssertionError("an edit during publication should trigger rollback")
        except ValueError as error:
            assert "changed during publication" in str(error)
    assert [p.read_text() for p in pairs] == ["good-0", "good-1", "good-2"]


def check(project):
    manifest = project/"game.json"
    shared = project/"red paint.png"
    shared.write_bytes(png([210,42,12]))
    external_gltf(project)
    sources = []
    for name in ("orbit","cascade"):
        path = project / name / "prop.goose"
        path.parent.mkdir()
        relative = os.path.relpath(ROOT/"src", path.parent)
        path.write_text((ROOT/"examples"/(name+".goose")).read_text().replace("../src",relative))
        sources.append(path)
    budgets = project/"profiles.json"
    budgets.write_text('{"version":1,"profiles":{"desktop":{"instance_triangles":12464}}}')
    entry = {"version":1, "targets":{"game":{"budgets":"profiles.json","profile":"desktop"}},
             "assets":[
                 {"id":"A", "film":"orbit/prop.goose", "input":"part.gltf",
                  "outputs":[{"kind":"model","path":"out/a.glb"}]},
                 {"id":"B", "film":"orbit/prop.goose","maps":{"0":"red paint.png"},
                  "outputs":[{"kind":"model","path":"out/b.glb"},
                             {"kind":"atlas","path":"out/b.png","options":{"size":"80x64","range":"0:2","spp":1}}]},
                 {"id":"C", "film":"cascade/prop.goose","target":"game", "params":{"push":0.55},
                  "outputs":[{"kind":"animation","path":"out/c.glb","report":"out/c.json","level":"LOD2"}]}]}
    group = entry["assets"]

    def invoke(built="", skipped="", failed="", problem="", clean=False):
        manifest.write_text(json.dumps(entry))
        cmd = [ROOT / "goose-shot", "assets", manifest]
        if clean:
            cmd.append("--clean")
        result = subprocess.run(cmd, text=True, capture_output=True)
        doc = json.loads(result.stdout)
        assert result.returncode == (2 if failed or problem else 0), (doc, result.stderr)
        assert (doc["built"],doc["skipped"],doc["failed"]) == (list(built),list(skipped),list(failed)), doc
        if problem:
            assert problem in str(doc["errors"]), doc
        return doc

    def contents():
        return {p.name:p.read_bytes() for p in (project/"out").iterdir()}

    # Aliased output paths and implicit atlas sidecars must be reserved
    # before the cache or any destinations are created.
    group[2]["outputs"][0]["report"] = "out/./b.json"
    invoke(problem="duplicate destination")
    assert not (project/"build").exists() and not (project/"out").exists()
    group[2]["outputs"][0]["report"] = "out/c.json"
    group[1]["outputs"][1]["options"]["pipe"] = True
    invoke(problem="unsupported film option")
    del group[1]["outputs"][1]["options"]["pipe"]
    invoke("ABC")
    first = contents()
    assert len(first) == 6 and json.loads(first["c.json"])["level"] == "LOD2"
    assert first["a.glb"] != first["b.glb"] != first["c.glb"]
    cache = project/"build/.shot-assets/films"

    def times():
        return {p:p.stat().st_mtime_ns for p in cache.glob("*/sources.json")}

    compiled = times()
    assert len(compiled) == 2  # two distinct prop.goose paths, one reused
    invoke(skipped="ABC")
    group[2]["outputs"][0]["options"] = {"animation-substeps":2}
    invoke("C", "AB")
    assert contents()["c.glb"] != first["c.glb"]
    del group[2]["outputs"][0]["options"]
    invoke("C", "AB")
    assert contents() == first
    stamp = shared.stat().st_mtime_ns
    shared.write_bytes(png([42,210,12]))
    os.utime(shared, ns=(stamp,stamp))
    invoke("AB","C")
    assert times() == compiled
    second = contents()
    for name in ["a.glb","b.glb","b.png"]:
        assert first[name] != second[name], name
    assert first["c.glb"] == second["c.glb"]
    invoke("ABC",clean=True)
    assert second == contents()
    binary = project/"body.bin"
    binary.write_bytes(binary.read_bytes()[:12]+struct.pack("<f",0.9)+binary.read_bytes()[16:])
    invoke("A","BC")
    assert contents()["a.glb"] != second["a.glb"]
    (project/"out/b.json").unlink()
    (project/"out/c.glb").write_bytes(b"damage")
    invoke("BC","A")
    good = contents()
    assert good["b.json"] == second["b.json"] and good["c.glb"] == second["c.glb"]

    # A model is staged successfully before the sprite export fails.
    group[1]["outputs"][0]["options"] = {"at":"f4"}
    group[1]["outputs"][1]["options"]["range"] = "0:900"
    invoke(skipped="AC", failed="B", problem="frame range")
    assert contents() == good
    group[1]["outputs"][1]["options"]["range"] = "0:2"
    invoke("B","AC")
    assert contents()["b.glb"] != good["b.glb"]
    good = contents()
    budgets.write_text(budgets.read_text().replace("12464","12463"))
    invoke(skipped="AB", failed="C", problem="LOD2 instance_triangles")
    assert contents() == good
    budgets.write_text(budgets.read_text().replace("12463","13000"))
    invoke("C","AB")
    compiled = times()
    helper = sources[0].parent/"radius.goose"
    helper.write_text("fn tube_radius() -> f32 { 0.165 }\n")
    sources[0].write_text("import .radius;\n"+sources[0].read_text().replace("0.155","tube_radius()"))
    invoke("AB","C")
    assert sum(t != compiled[p] for p,t in times().items()) == 1
    invoke(skipped="ABC")
    prior = contents()
    observed = helper.read_text()
    stamp = helper.stat().st_mtime_ns
    helper.write_text(observed.replace("0.165","0.195"))
    os.utime(helper, ns=(stamp,stamp))
    # A source saved during compilation must invalidate the result even
    # if the bytes on disk still have the previous size and timestamp.
    try:
        assets.source_hash(helper, observed)
        raise AssertionError("accepted a stale compiler input")
    except ValueError as error:
        assert "source changed during compilation" in str(error)
    invoke("AB","C")
    assert contents()["b.glb"] != prior["b.glb"]
    prior = contents()
    helper.unlink()
    (project/"out/c.glb").unlink()
    invoke("C",failed="AB")
    assert contents() == prior
    helper.write_text(observed)
    invoke("AB","C")
    invoke(skipped="ABC")
    # Later films can embed art even if no runtime reader opens it.
    # An earlier asset must not replace that input before compilation.
    original = sources[1].read_text()
    embedded = project / "stamp.png"
    data = png([28, 64, 201])
    embedded.write_bytes(data)
    sidecar = project / "notes.json"
    sidecar.write_text('{"author":"Goose"}')
    sources[1].write_text(original + '\nlet stamp = embed_file("../stamp.png");\n'
                                     'let notes = embed_file("../notes.json");\n')
    path = group[1]["outputs"][1]
    path["path"] = "stamp.png"
    good = contents()
    # Fail the native compilation only for the film that embeds the PNG.
    # Its fresh goosew dependency report must still protect the original.
    fail_aot = project / "fail-aot"
    fail_aot.write_text('#!/bin/sh\nif grep -q "stamp.png" "$SHOT_DEPS_FILE"; then exit 7; fi\n'
                        'exec "$REAL_AOT" "$@"\n')
    fail_aot.chmod(0o755)
    with patch.dict(os.environ, WTIME_AOT_BIN=str(fail_aot.resolve()), REAL_AOT=assets.tools()[0]["WTIME_AOT_BIN"]):
        invoke(problem="output shadows compiler input", clean=True)
    assert contents() == good and embedded.read_bytes() == data
    invoke(problem="output shadows compiler input")
    assert contents() == good and embedded.read_bytes() == data
    path["path"] = "out/b.png"
    invoke("C", "AB")
    invoke(skipped="ABC")
    # Repeat from the compiled-film cache and through an implicit sidecar.
    path["path"] = "stamp.png"
    invoke(problem="output shadows compiler input")
    assert embedded.read_bytes() == data
    path["path"] = "notes.png"
    invoke(problem="output shadows compiler input")
    # A parser error can stop goosew before it emits a new report.
    # The last good receipt still protects the embedded document.
    valid = sources[1].read_text()
    sources[1].write_text(valid + "fn broken(")
    invoke(problem="output shadows compiler input")
    sources[1].write_text(valid)
    assert sidecar.read_text() == '{"author":"Goose"}' and not (project/"notes.png").exists()
    path["path"] = "out/b.png"
    invoke(skipped="ABC")
    rollback(project)


with tempfile.TemporaryDirectory(dir="build", prefix="art project ") as folder:
    check(Path(folder))
print("manifest builds, duplicate paths, glTF dependencies, cache, failure recovery and rollback passed")
