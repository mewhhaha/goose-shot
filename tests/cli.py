"""Public film commands, container formats, error exits and deterministic seeking."""

import json
import math
import os
import re
from pathlib import Path
import shutil
import statistics
import struct
import subprocess as sp
import tempfile


def run(*args, film="orbit", ok=True, allow_fork=True):
    cmd = ["build/tests/" + film, "--allow-files", "."]
    if allow_fork:
        cmd.append("--allow-fork")
    result = sp.run([*cmd, "--", *args], capture_output=True, text=True)
    if ok:
        assert result.returncode == 0, (args, result.stderr)
    else:
        assert result.returncode == 2, (args, result.stderr)
        if "--json" in args:
            assert json.loads(result.stderr)["type"] == "error", (args, result.stderr)
        else:
            assert "goose-shot:" in result.stderr, (args, result.stderr)
    return result.stdout


def check_catalog(tmp):
    # The catalog runs without a compiled film and resolves its own source tree.
    cmd = [Path("goose-shot").resolve(), "catalog"]

    def catalog(*args):
        return sp.check_output([*cmd, *args], cwd=tmp, text=True)

    def lookup(*args):
        return json.loads(catalog("--json", *args))

    overview = catalog()
    names = overview.split()
    assert "area_light" in names and "sim::cloth" in names
    assert "gloss::prepare" in names and "prepare" not in names
    panel = catalog("AREA", "light")
    assert panel.startswith("area_light ") and "two_sided: bool = false, cast_shadow: bool = false)" in panel
    assert "src/world.goose:" in panel and "docs/films.md" in panel
    material = lookup("Material.roughness", "--limit", "1")[0]
    assert material["name"] == "Material" and "roughness: f32 =" in material["signature"]
    assert lookup("add_material")[0]["signature"] == "fn add_material(s: Scene&, material: Material) -> i32"
    overloads = {row["signature"] for row in lookup("instance", "--kind", "fn") if row["name"] == "instance"}
    assert "fn instance(s: Scene&, mesh: i32, transform: Transform, material: i32)" in overloads
    assert "fn instance(s: Scene&, mesh: i32, transform: Transform, material: Material)" in overloads
    cloth = lookup("sim::cloth", "--kind", "fn")
    assert len(cloth) == 2 and len({row["signature"] for row in cloth}) == 2
    assert all(row["name"] == "sim::cloth" and row["namespace"] == "sim" for row in cloth)
    assert {row["namespace"] for row in lookup("rig::")} == {"rig"}
    assert lookup("action::overlay")[0]["example"]
    assert lookup("no_such_declaration") == []
    assert sp.run([*cmd, "--limit", "0"], cwd=tmp, capture_output=True).returncode == 2

    entries = lookup()
    signatures = {row["name"]: row["signature"] for row in entries}
    assert signatures["view"].endswith("lens: float2 = float2_0) -> View")
    assert signatures["track"].startswith("fn track<T>(")
    assert "Procedural { pattern: Pattern }" in signatures["Texture"]
    assert "clip: i64, time: f32" in signatures["load_scene_at"]
    assert "-> i64, i64, const u8[:]" in signatures["load_rgb"]
    files = {}
    for row in entries:
        source = row["source"]
        assert source == f"src/{row['module']}.goose" and Path(row["guide"]).is_file()
        if source not in files:
            files[source] = Path(source).read_text().splitlines()
        assert row["name"].split("::")[-1] in files[source][row["line"] - 1]
        if row["example"]:
            example, line = row["example"].rsplit(":", 1)
            assert row["name"] in Path(example).read_text().splitlines()[int(line) - 1]


def check_template(tmp):
    # The source can live in a nested directory with spaces. Build it
    # directly into this temporary directory to leave user films alone.
    src = tmp / "new films/desk.goose"
    sp.run(["./goose-shot", "new", src, "kinetic"], check=True, capture_output=True)
    lib = os.path.relpath("src", src.parent)
    initial = src.read_bytes()
    assert f'import shot from "{lib}";'.encode() in initial
    assert sp.run(["./goose-shot", "new", src], capture_output=True).returncode == 2
    assert src.read_bytes() == initial
    out = tmp / "desk"
    sp.run(["./scripts/build", src, out], check=True)
    assert json.loads(sp.check_output([out, "--", "--info"]))["title"] == "Kinetic"
    starter = tmp / "orbit-copy.goose"
    sp.run(["./goose-shot", "new", starter], check=True, capture_output=True)
    assert 'title: "Orbit"' in starter.read_text()
    for path, name in [(tmp / "missing.goose", "unknown"), (tmp / "wrong.ext", "orbit")]:
        result = sp.run(["./goose-shot", "new", path, name], capture_output=True)
        assert result.returncode == 2 and not path.exists()


def check_examples(tmp):
    launcher = Path("goose-shot").resolve()
    examples = Path("examples").resolve()
    names = sp.check_output([launcher, "list"], cwd=tmp, text=True).splitlines()
    assert names == sorted(p.relative_to(examples).with_suffix("").as_posix()
                           for p in examples.rglob("*.goose") if p.is_file() and not p.is_symlink())
    assert {"orbit", "bonbon", "jade", "game/wayfinder", "game/ply", "rig/postmark",
            "cloth/scarf", "fluid/pour"} <= set(names)
    pattern = re.compile(r'^(import \w+ from ")([^"]+)";', re.MULTILINE)
    for name in names:
        source = examples / (name + ".goose")
        relative = "films/banner.goose" if name == "game/wayfinder" else f"my films/{name}.goose"
        dest = tmp / relative
        sp.run([launcher, "new", relative, name], cwd=tmp, check=True, capture_output=True)

        def rebase(match):
            path = os.path.relpath(source.parent / match[2], dest.parent)
            return f'{match[1]}{path}";'

        expected, count = pattern.subn(rebase, source.read_text())
        assert count and dest.read_text() == expected, name
    info = sp.check_output([launcher, "films/banner.goose", "--info"], cwd=tmp)
    assert json.loads(info)["title"] == "Wayfinder"


def check_example_imports(tmp):
    # A miniature checkout lets us change a transitive dependency without
    # editing real example files or invalidating an existing user build.
    project = (tmp / "example checkout").resolve()
    for folder in ("scripts", "src", "studies", "examples/game"):
        (project / folder).mkdir(parents=True)
    for file in ("goose-shot", "scripts/build", "scripts/new", "scripts/examples", "scripts/renderer"):
        shutil.copy2(file, project / file)
    (project / ".tools").symlink_to(Path(".tools").resolve(), target_is_directory=True)
    (project / "src/shot.goose").write_text('fn title() -> const u8[:] { "Film" }\n')
    (project / "studies/preset.goose").write_text('import .values;\n')
    values = project / "studies/values.goose"
    values.write_text('fn value() -> const u8[:] { "one" }\n')
    examples = project / "examples"
    (examples / "simple.goose").write_text('import shot from "../src";\nfn main() { print(title()); }\n')
    for name, prefix in [("game/scene", "../.."), ("shared", "..")]:
        (examples / (name + ".goose")).write_text(
            f'import shot from "{prefix}/src";\nimport preset from "{prefix}/studies";\n'
            'fn main() { print(title(),value()); }\n')
    (examples / "outside.goose").symlink_to(values)
    (examples / "link").symlink_to(project / "studies", target_is_directory=True)

    defaults = os.environ.copy()
    defaults.pop("SHOT_WASM_CACHE", None)

    def launch(*args, env=defaults, **kwargs):
        return sp.run(["./goose-shot", *args], cwd=project, capture_output=True, env=env, **kwargs)

    assert launch("list", check=True).stdout.splitlines() == [b"game/scene", b"shared", b"simple"]
    for bad in ("", "../studies/values", "game/../simple", "game//scene", "game/./scene",
                "game/scene/", "/simple", "outside", "link/values", "game/*"):
        assert launch("run", bad).returncode == 2, bad
        assert launch("new", "out.goose", bad).returncode == 2, bad
        assert not (project / "out.goose").exists()
    assert launch("simple", check=True).stdout.strip() == b"Film"
    assert launch("simple", env=dict(os.environ, GOOSEW="no-compiler"), check=True).stdout.strip() == b"Film"
    for name in ("game/scene", "shared"):
        assert launch(name, check=True).stdout.strip() == b"Filmone"
    cache = project / "build/.goosew"
    assert cache.is_dir() and any(cache.iterdir())
    exe = project / "build/scene"
    native = exe.read_bytes()
    wasm = exe.with_suffix(".wasm").read_bytes()
    stamp = exe.stat().st_ino
    exe.with_suffix(".wasm").unlink()
    assert launch("game/scene", check=True).stdout.strip() == b"Filmone"
    assert exe.with_suffix(".wasm").read_bytes() == wasm and exe.stat().st_ino == stamp
    # Same size and timestamp, different contents in a transitive import.
    saved = values.stat().st_mtime_ns
    values.write_text('fn value() -> const u8[:] { "two" }\n')
    os.utime(values, ns=(saved, saved))
    for name in ("game/scene", "shared"):
        assert launch(name, check=True).stdout.strip() == b"Filmtwo"
    assert exe.read_bytes() != native
    # Verify both an embedded input and a cache path containing spaces.
    words = values.parent / "words.txt"
    words.write_text("red")
    values.write_text('let words = embed_file("words.txt");\nfn value() -> const u8[:] { words }\n')
    other = project / "second cache"
    env = dict(os.environ, SHOT_WASM_CACHE=str(other))
    assert launch("game/scene", env=env, check=True).stdout.strip() == b"Filmred"
    assert other.is_dir() and any(other.iterdir())
    words.write_text("tan")
    assert launch("game/scene", env=env, check=True).stdout.strip() == b"Filmtan"
    shutil.rmtree(cache)
    assert launch("game/scene", env=dict(defaults, SHOT_WASM_CACHE=""), check=True).stdout.strip() == b"Filmtan"
    assert not cache.exists()
    values.unlink()
    assert launch("game/scene", env=env).returncode != 0
    (project / "src/shot.goose").unlink()
    assert launch("simple").returncode != 0


def check_build(tmp):
    # A custom film can have dependencies outside src/. Check that a
    # cache hit, a changed import and a stale executable are distinguished.
    src = tmp / "check.goose"
    dep = tmp / "part.goose"
    src.write_text('import .part;\nfn main() { print(message()); }\n')
    dep.write_text('fn message() -> const u8[:] { "one" }\n')
    out = tmp / "check"
    cmd = ["./scripts/build", src, out]
    sp.run(cmd, check=True)
    assert sp.check_output([out]).strip() == b"one"
    stamp = out.stat().st_ino
    sp.run(cmd, check=True)
    assert out.stat().st_ino == stamp
    dep.write_text('fn message() -> const u8[:] { "two" }\n')
    sp.run(cmd, check=True)
    assert sp.check_output([out]).strip() == b"two"
    out.write_bytes(b"stale")
    sp.run(cmd, check=True)
    assert sp.check_output([out]).strip() == b"two"
    opts = dict(os.environ, SHOT_DEBUG="0" if os.environ.get("SHOT_DEBUG") == "1" else "1")
    sp.run(cmd, check=True, env=opts)
    assert (tmp / "check.src").read_text().startswith(opts["SHOT_DEBUG"] + " ")
    assert sp.check_output([out]).strip() == b"two"


def check_cpu(tmp):
    # The launcher caches examples before asking either compiler to run.
    # An explicit target change must also reach the native build cache.
    cmd = [Path("goose-shot").resolve(), "orbit", "--info"]
    out = tmp / "build/orbit"
    stamp = out.with_suffix(".src")
    signature = out.with_suffix(".aot")

    def build(cpu):
        env = dict(os.environ, SHOT_CPU=cpu)
        info = json.loads(sp.check_output(cmd, cwd=tmp, env=env))
        assert info["title"] == "Orbit"
        assert stamp.read_text().split(" ", 2)[1] == (cpu or "native")
        lines = signature.read_text().splitlines()
        assert lines[lines.index("--target-cpu")+1] == (cpu or "native")
        return out.stat().st_ino, out.with_suffix(".wasm").read_bytes()

    native, wasm = build("")
    assert build("native") == (native, wasm)
    generic, other = build("generic")
    assert native != generic and other == wasm
    assert build("generic") == (generic, wasm)
    bad = sp.run(cmd, cwd=tmp, env=dict(os.environ, SHOT_CPU="typo"), capture_output=True)
    assert bad.returncode == 2 and b"SHOT_CPU" in bad.stderr
    assert build("generic") == (generic, wasm)
    assert build("native")[1] == wasm


def check_fit(tmp):
    # This unscaled panel lies far behind Orbit's authored camera.
    source = tmp / "translated.obj"
    source.write_text("v 10000 20000 50000\nv 10800 20000 50000\n"
                      "v 10800 20600 50000\nv 10000 20600 50000\nf 1 2 3\nf 1 3 4\n")
    flags = ("--input", source, "--at", "f0", "--size", "97x65", "--jobs", "1")
    assert "--fit" in run("--help")
    run("--fit", "--scout", ok=False)
    assert "behind camera" in run(*flags, "--scout")
    assert run(*flags, "--pick", "48,32").strip() == "background"
    scout, pick = map(json.loads, run(*flags, "--scout", "--pick", "48,32", "--json").splitlines())
    assert scout["behind"] and scout["clipped"] and scout["bounds"] is scout["depth_range"] is None
    assert pick == {"type": "pick", "frame": 0, "width": 97, "height": 65, "x": 48, "y": 32, "hit": False}
    assert "clipped=false" in run("--fit", *flags, "--scout")
    assert "object=0 material=0" in run(*flags, "--fit", "--pick", "48,32")
    qa = run(*flags, "--fit", "--qa", "--qa-all", "--qa-margin", "3", "--qa-strict")
    assert json.loads(qa.splitlines()[-1])["issues"] == 0

    # Check actual raster coverage and that the fitted camera never
    # affects the world coordinates written by an export.
    image = tmp / "fit.ppm"
    run(*flags, "--fit", "--pass", "depth", "--depth-range", "5000", "--still", image)
    rgb = image.read_bytes().split(b"\n", 3)[-1]
    assert len(rgb) == 97 * 65 * 3 and rgb[0] == 0 and rgb[len(rgb) // 2] > 0
    run(*flags, "--export", tmp / "before.obj")
    run(*flags, "--fit", "--export", tmp / "after.obj")
    assert (tmp / "before.obj").read_bytes() == (tmp / "after.obj").read_bytes()

    # The fit suite exports triangles with unused accessor entries.
    # An outlier should have no effect on the camera or scout bounds.
    indexed = ("--at", "f0", "--size", "97x65", "--input")
    outlier = (*indexed, "build/fit-outlier.gltf", "--fit")
    assert "clipped=false" in run(*outlier, "--scout")
    assert "object=0 material=0" in run(*outlier, "--pick", "48,32")
    ghost = run(*indexed, "build/fit-ghost.gltf", "--qa", "--qa-all")
    assert json.loads(ghost.splitlines()[-1])["offscreen"] == 1

    # Each selected pose must fit independently, after clip sampling.
    poses = run("--input", "build/pose.glb", "--clip", "0", "--fit", "--at", "f0,f32,f47",
                "--size", "83x61", "--qa", "--qa-all", "--qa-margin", "3", "--qa-jump", "0",
                "--qa-strict")
    summary = json.loads(poses.splitlines()[-1])
    assert summary["checked"] == 6 and summary["issues"] == 0


def check_output_paths(tmp):
    # A model export captures only the selected pose. Losing the input
    # file would also discard its animation, skin and morph targets.
    src = tmp / "two poses.glb"
    original = Path("build/pose.glb").read_bytes()
    src.write_bytes(original)
    alias = tmp / "linked.glb"
    os.link(src, alias)
    for path in (src, f"./{tmp}//two poses.glb", alias):
        assert not run("--export", path, "--clip", "0", "--input", src, ok=False)
        assert src.read_bytes() == alias.read_bytes() == original
    dst = tmp / "one pose.glb"
    dst.write_bytes(original)
    run("--input", src, "--clip", "0", "--export", dst)
    assert src.read_bytes() == original and dst.read_bytes() != original
    run("--input", dst, "--lint", "--at", "f0")

    plate = tmp / "f000012.png"
    pixels = Path("build/slots.png").read_bytes()
    plate.write_bytes(pixels)
    for args in [("--environment", plate), ("--map", f"0={plate}")]:
        for output in [("--still", f"./{plate}"), ("--stills", tmp)]:
            assert not run(*args, "--at", "f12", *output, ok=False)
            assert plate.read_bytes() == pixels


def check_cutout(tmp):
    source = tmp / "fence.gltf"
    out = tmp / "round.gltf"
    doc = json.loads(Path("build/cutouts.gltf").read_text())
    fence = doc["materials"][0]
    del fence["alphaCutoff"]
    source.write_text(json.dumps(doc))
    args = ("--at", "f0", "--input", source, "--size", "33x33")
    solid = json.loads(run(*args, "--pick", "12,20", "--json"))
    assert solid["object"] == 0 and solid["alpha"] >= 0.5
    assert json.loads(run(*args, "--pick", "20,20", "--json"))["object"] == 1
    run(*args, "--export", out)
    assert json.loads(out.read_text())["materials"][0]["alphaCutoff"] == 0.5
    fence["alphaCutoff"] = 0.7
    fence["pbrMetallicRoughness"]["baseColorFactor"] = [0.4, 0.2, 0.6, 0.35]
    source.write_text(json.dumps(doc))
    run(*args, "--export", out)
    before = out.read_bytes()
    material = json.loads(before)["materials"][0]
    assert material["alphaCutoff"] == 0.7 and material["alphaMode"] == "MASK"
    assert material["pbrMetallicRoughness"]["baseColorFactor"] == [0.4, 0.2, 0.6, 0.35]
    fence["alphaMode"] = "BLEND"
    fence["doubleSided"] = True
    source.write_text(json.dumps(doc))
    run(*args, "--export", out)
    material = json.loads(out.read_bytes())["materials"][0]
    assert material["alphaMode"] == "BLEND" and material["doubleSided"] is True
    assert "alphaCutoff" not in material
    assert material["pbrMetallicRoughness"]["baseColorFactor"] == [0.4, 0.2, 0.6, 0.35]
    before = out.read_bytes()
    for mode, sides in [("MIX", True), ("BLEND", 1)]:
        fence.update(alphaMode=mode, doubleSided=sides)
        source.write_text(json.dumps(doc))
        run(*args, "--export", out, ok=False)
        assert out.read_bytes() == before
    del fence["doubleSided"]

    # Unlit puts RGB in emission, but alpha still belongs to the base map.
    # OPAQUE ignores it for coverage while retaining it through export.
    doc.setdefault("extensionsUsed", []).append("KHR_materials_unlit")
    fence["extensions"] = {"KHR_materials_unlit": {}}
    fence["alphaMode"] = "OPAQUE"
    source.write_text(json.dumps(doc))
    run(*args, "--export", out)
    for path in (source, out):
        picked = json.loads(run("--at", "f0", "--input", path, "--size", "33x33",
                                "--pick", "20,20", "--json"))
        assert picked["object"] == 0 and 0 < picked["alpha"] < 0.175
    fence["alphaMode"] = "MASK"
    fence["alphaCutoff"] = 0.175
    source.write_text(json.dumps(doc))
    assert json.loads(run(*args, "--pick", "20,20", "--json"))["object"] == 1
    assert json.loads(run(*args, "--pick", "12,20", "--json"))["object"] == 0


def check_unlit(tmp):
    # A black environment keeps the background identical to the data
    # pass. Linear plates also avoid the film's display transformation.
    result = tmp / "unlit.pfm"
    flags = ("--fit", "--at", "f12", "--size", "97x65", "--spp", "1",
             "--still", result, "--env-strength", "0")
    run(*flags, "--input", "build/unlit.gltf", "--pass", "emission")
    expected = result.read_bytes()
    assert len(set(struct.iter_unpack("<fff", expected.split(b"\n", 3)[3]))) > 100
    for model in ("unlit.gltf", "unlit-round.gltf", "unlit-round.glb"):
        for bounces in ("1", "5"):
            run(*flags, "--input", f"build/{model}", "--bounces", bounces)
            assert result.read_bytes() == expected


def check_pick_lights():
    query = ("--size", "97x65", "--pick", "48,32")
    plain = run(*query, "--lights", film="flags")
    assert plain.startswith("object=1") and "light=0 kind=point slot=0 visibility=0" in plain
    assert not run("--lights", "--scout", film="flags", ok=False)
    flags = (*query, "--range", "0:3", "--json")
    hits = list(map(json.loads, run(*flags, film="flags").splitlines()))
    lit = run("--lights", *flags, film="flags")
    assert lit == run(*flags, "--spp", "4", "--bounces", "5", "--lights", film="flags")
    rows = list(map(json.loads, lit.splitlines()))
    dark, miss, mixed, cards = (row.pop("lights") for row in rows)
    assert rows == hits and not miss  # The query leaves all ordinary pick fields intact.

    blocked, clear, panel, beam, disk = mixed
    assert [r["index"] for r in mixed] == list(range(5))
    assert [r["slot"] for r in mixed] == [0, 1, 2, 0, 1]
    assert [r["kind"] for r in mixed] == ["point", "point", "panel", "sun", "sun"]
    assert dark == [blocked] and blocked["occluded"] and blocked["visibility"] == 0
    assert blocked["rgb"] == [0, 0, 0] and blocked["unoccluded_luma"] > 0
    assert clear["rgb"] == clear["unoccluded_rgb"] and clear["visibility"] == 1
    # Lambertian receiver. The point is sqrt(8) away and 45 degrees off axis.
    expected = [c * 20 / (8 * math.pi * math.sqrt(2)) for c in hits[2]["albedo"]]
    assert math.dist(clear["rgb"], expected) < 1e-6
    assert math.isclose(clear["angle_from_reflect_deg"], 45, abs_tol=1e-5)
    assert panel["visible"] == 32 and panel["tested"] == panel["samples"] == 64
    assert panel["visibility"] == 0.5 and panel["partially_occluded"] and not panel["in_reflection"]
    assert 0 < panel["luma"] < panel["unoccluded_luma"]
    assert beam["samples"] == beam["visible"] == 1 and disk["samples"] == 64 and disk["occluded"]

    # A shadow-casting panel replaces the hidden flag. It can reflect
    # in the receiver and must never intercept its own direct samples.
    point, card, back, sun = cards
    assert point["occluded"] and sun["occluded"] and not sun["in_reflection"]
    assert card["in_reflection"] and card["visibility"] == 1 and card["luma"] > 0
    assert back["tested"] == 0 and not back["occluded"] and not back["in_reflection"]


def check_inspection(tmp):
    flags = ("--at", "f0,f1", "--size", "97x65", "--json")
    front, empty = map(json.loads, run(*flags, "--pick", "48,32", film="flags").splitlines())
    assert front["object"] == 1 and front["material"] == 1 and front["depth"] == 3 and not empty["hit"]
    assert json.loads(run(*flags, "--scout", film="flags"))["object"] == 1
    qa = run("--at", "f0", "--qa", "--qa-object", "0", film="flags")
    assert json.loads(qa.splitlines()[0])["findings"][0]["reason"] == "hidden"

    size = ("--size", "97x65")
    assert "--json" in run("--help")
    misses = run(*size, "--range", "1:2", "--quiet", "--pick", "0,0", "--json")
    assert [(r["frame"], r["hit"]) for r in map(json.loads, misses.splitlines())] == [(1, False), (2, False)]
    lines = run(*size, "--json", "--at", "f0,0.5s,f32", "--scout", "--pick", "48,32").splitlines()
    assert len(lines) == 12
    for i, frame in enumerate((0, 12, 32)):
        rows = [json.loads(line) for line in lines[4 * i:4 * i + 4]]
        assert all((r["frame"], r["width"], r["height"]) == (frame, 97, 65) for r in rows)
        assert [(r["type"], r["object"]) for r in rows] == [
            ("scout", 0), ("scout", 1), ("scout", 2), ("pick", 1)]
        sphere, floor, hit = rows[1:]
        assert floor["clipped"] and not sphere["clipped"] and not sphere["behind"]
        (x0, y0), (x1, y1) = sphere["bounds"]
        assert x0 < 48 < x1 and y0 < 32 < y1
        assert hit["hit"] and hit["front"] and (hit["x"], hit["y"]) == (48, 32)
        assert hit["mesh"] == hit["material"] == 1 and hit["triangle"] >= 0
        assert hit["face"] == hit["triangle"] - 96 * 24 * 2  # Orbit's hoop precedes the sphere.
        assert min(hit["weights"]) >= 0 and math.isclose(sum(hit["weights"]), 1, abs_tol=1e-6)
        assert sphere["depth_range"][0] <= hit["depth"] <= sphere["depth_range"][1]
        assert math.isclose(hit["distance"], hit["depth"], rel_tol=1e-6)
        assert hit["albedo"] == [0.95, 0.38, 0.095] and hit["uv"] == hit["texture_uv"]
        assert hit["emission"] == [0, 0, 0] and hit["roughness"] == 0.4
        assert hit["clearcoat"] == hit["metallic"] == hit["transmission"] == 0 and hit["ior"] == 1.5

    # A mapped glTF triangle, away from the optical axis. Its source UV
    # uses scale, rotation, then offset. Keep negative UVs before wrapping.
    flags = (*size, "--input", "build/slots.glb", "--fit", "--pick", "43,53", "--json")
    hit = json.loads(run(*flags))
    assert hit["distance"] > hit["depth"] and abs(hit["position"][2] - 2) < 1e-5
    scale = hit["depth"] * 2 * math.tan(math.radians(33 / 2)) / 65
    assert math.isclose(hit["units_per_pixel"], scale, rel_tol=1e-5)
    u, v = hit["uv"]
    c, s = math.cos(0.36), math.sin(0.36)
    assert math.dist(hit["texture_uv"], [2*u*c - 0.5*v*s - 0.4, 2*u*s + 0.5*v*c + 0.2]) < 1e-6
    assert hit["geometric_normal"] == [0, 0, 1] and hit["normal_scale"] == -0.75
    normal, view = hit["normal"], hit["view_dir"]
    assert normal != hit["geometric_normal"] and hit["emission"][0] > 1
    for direction in (normal, view, hit["reflect_dir"]):
        assert math.isclose(math.hypot(*direction), 1, rel_tol=1e-6)
    cosine = sum(n*v for n, v in zip(normal, view))
    assert math.dist(hit["reflect_dir"], [2*cosine*n - v for n, v in zip(normal, view)]) < 1e-6
    override = json.loads(run(*flags, "--map", "0.metallic-roughness=build/slots.png"))
    assert math.isclose(override["roughness"], 0.4 * 64/255, rel_tol=1e-6)
    assert override["metallic"] == 0.9 and hit["metallic"] != override["metallic"]
    occluded = json.loads(run(*flags, "--map", "0.occlusion=build/slots.png"))
    assert hit["occlusion"] == 1 and math.isclose(occluded["occlusion"], 128/255, rel_tol=1e-6)
    # The fixture uses a shared packed ramp. Red is one minus green.
    green = hit["roughness"] / 0.4
    assert math.isclose(hit["clearcoat"], 0.75 * (1 - green), abs_tol=1e-6)
    assert math.isclose(hit["coat_roughness"], 0.5 * green, abs_tol=1e-6)
    layers = ("--map", "0.clearcoat=build/slots.png", "--map", "0.coat-roughness=build/slots.png",
              "--map", "0.transmission=build/slots.png")
    changed = json.loads(run(*flags, *layers))
    for key, value in (("clearcoat", 0.75 * 128/255), ("coat_roughness", 0.5 * 64/255),
                       ("transmission", 0.375 * 128/255)):
        assert math.isclose(changed[key], value, rel_tol=1e-6) and changed[key] != hit[key]
    # The Orbit rig has one point light. At one sample the pinhole
    # estimate plus emission should reproduce the linear beauty pixel.
    lit = json.loads(run(*flags, *layers, "--lights"))
    light, = lit.pop("lights")
    assert lit == changed and light["kind"] == "point"
    expected = [a + b for a, b in zip(light["rgb"], lit["emission"])]
    plate = tmp / "picked.pfm"
    run(*size, "--input", "build/slots.glb", "--fit", *layers, "--spp", "1",
        "--bounces", "1", "--exact", "--jobs", "1", "--still", plate)
    data = plate.read_bytes().split(b"\n", 3)[-1]
    pixel = (lit["height"] - 1 - lit["y"]) * lit["width"] + lit["x"]  # PFM rows start at the bottom.
    assert math.dist(expected, struct.unpack_from("<fff", data, 12 * pixel)) < 1e-5
    saved = tmp / "layers.gltf"
    run("--input", "build/slots.glb", *layers, "--export", saved)
    extensions = json.loads(saved.read_text())["materials"][0]["extensions"]
    coat = extensions["KHR_materials_clearcoat"]
    maps = [coat["clearcoatTexture"], coat["clearcoatRoughnessTexture"],
            extensions["KHR_materials_transmission"]["transmissionTexture"]]
    assert all(info["extensions"]["KHR_texture_transform"]["rotation"] == 0.36 for info in maps)
    restored = json.loads(run(*size, "--input", saved, "--fit", "--pick", "43,53", "--json"))
    assert all(restored[key] == changed[key] for key in ("clearcoat", "coat_roughness", "transmission"))

    # A collapsed face precedes two triangles. Mirroring the second
    # instance moves the ray to the other side of their common edge.
    src = tmp / "coords.goose"
    src.write_text(f'import shot from "{os.path.relpath("src", tmp)}";\n' + """
fn draw(s: Scene&, f: Frame) {
    var m = Mesh {};
    panel(m);
    m.faces.push(m.faces[1]);
    m.faces[1] = m.faces[0];
    m.faces[0] = int3 { 0,0,0 };
    let id = add_mesh(s,m);
    instance(s,id,at(v(5,0,0)),Material {});
    let sx: f32 = if f.number == 0 { 2.0 } else { -2.0 };
    instance(s,id,Transform { scale: v(sx,1,1) },Material {});
    s.camera = Camera { eye: v(-0.25,-0.05,3), aim: v(-0.25,-0.05,0) };
}
fn main() { film(Film { title: "Coordinates", frames: 2 },draw); }
""")
    exe = tmp / "coords"
    sp.run(["./scripts/build", src, exe], check=True)
    lines = sp.check_output([exe, "--", *size, "--range", "0:1", "--pick", "48,32", "--json"]).splitlines()
    assert len(lines) == 2
    for i, hit in enumerate(map(json.loads, lines)):
        assert hit["front"] and (hit["object"], hit["triangle"], hit["face"]) == (1, 2+i, 1+i)
        assert math.dist(hit["position"], [-0.25, -0.05, 0]) < 1e-5
        weights = [0.175, 0.375, 0.45] if i == 0 else [0.375, 0.55, 0.075]
        assert math.dist(hit["weights"], weights) < 1e-6

    assert not run("--json", ok=False)
    for args in [("--info",), ("--params",), ("--lint",), ("--pipe",), ("--qa",),
                 ("--export", "no.obj"), ("--still", "no.png"), ("--stills", "build"),
                 ("--measure", "1"), ("--shutter", "180"), ("--temporal", "2")]:
        assert not run(*args, "--scout", "--json", ok=False)
    for xy in ("-1,0", "0,-1", "97,0", "0,65", "1,", "1,2,3", "0.5,1", "left"):
        assert not run("--json", *size, "--pick", xy, ok=False)


def check_crop(tmp):
    size = ("--size", "251x151")
    crop = ("--crop", "87,63,51,29")
    for opts in [(*size, *crop), (*crop, *size)]:
        info = json.loads(run(*opts, "--info"))
        assert info["crop"] == [87, 63, 51, 29] and (info["width"], info["height"]) == (251, 151)
    stats = json.loads(run(*size, *crop, "--measure", "1"))
    assert stats["crop"] == info["crop"] and stats["width"] == 251
    for value in ["-1,0,1,1", "1,2,3", "1,,3,4", "1,2,3,", "1,2,3,4,5", "1,2,3,0",
                  "0,0,0,3", "0,0,252,1", "0,150,1,2", "0,1,1.5,2"]:
        run(*size, "--crop", value, "--info", ok=False)
    run(*size, *crop, "--scout", ok=False)

    def frame(name, ext, *flags, **kwargs):
        dst = tmp / f"detail.{ext}"
        run(*size, *flags, "--still", dst, film=name, **kwargs)
        return dst.read_bytes()

    # Include the spatial grade's footprint around an unaligned interior
    # crop. Linear plates are bottom-up and bypass the display transform.
    for film, ext, flags in [
        ("celadon", "ppm", ["--preview", "--at", "f57"]),
        ("orbit", "pfm", ["--map", "1=build/slots.png", "--shutter", "180", "--temporal", "2"]),
        ("orbit", "ppm", ["--pass", "depth"]),
    ]:
        full = frame(film, ext, *flags).split(b"\n", 3)[-1]
        part = frame(film, ext, *flags, *crop, allow_fork=False).split(b"\n", 3)
        assert part[1] == b"51 29"
        top, stride = (63, 3) if ext == "ppm" else (151 - 63 - 29, 12)
        assert part[-1] == b"".join(full[(y*251+87)*stride:(y*251+138)*stride] for y in range(top, top+29))
    flags = (*size, "--at", "f12", *crop)
    stream = sp.check_output(["build/tests/orbit", "--allow-fork", "--", *flags, "--pipe"])
    assert stream == frame("orbit", "ppm", "--at", "f12", *crop)
    pixel = frame("orbit", "png", "--crop", "250,150,1,1")
    assert struct.unpack_from(">II", pixel, 16) == (1, 1)


def check_resume(tmp):
    base = ("--size", "61x35", "--spp", "1", "--crop", "4,3,44,31", "--temporal", "2")
    for ext in ("png", "ppm", "exr", "pfm"):
        folder = tmp / f"sequence {ext}"
        flags = (*base, "--stills", folder, "--format", ext, "--resume")
        one = (*flags, "--at", "f0")
        run(*flags, "--range", "0:1", "--jobs", "1")
        path = folder / f"f000000.{ext}"
        stamp = folder / f".{path.name}.shot"
        image, receipt = path.read_bytes(), stamp.read_bytes()
        before = path.stat(), stamp.stat()
        log = run(*flags, "--at", "f0,f1,f3", "--jobs", "4")
        assert log.count("reused") == 2 and (folder / f"f000003.{ext}").exists()
        for info, old in zip((path.stat(), stamp.stat()), before):
            assert (info.st_ino, info.st_mtime_ns) == (old.st_ino, old.st_mtime_ns)
        assert not run(*one, "--quiet")
        path.unlink()  # Interrupted after writing the receipt.
        assert "reused" not in run(*one) and path.read_bytes() == image
        assert stamp.read_bytes() == receipt
        for changed in (("--seed", "77"), ("--exposure", "3"), ("--spp", "2"),
                        ("--crop", "5,3,44,31"), ("--shutter", "270"), ("--pass", "normal")):
            run(*one, *changed, ok=False)
        assert path.read_bytes() == image and stamp.read_bytes() == receipt
        for broken in (image[:-1], image[:-1] + bytes([image[-1] ^ 1])):
            path.write_bytes(broken)
            run(*one, ok=False)
            assert path.read_bytes() == broken
        path.write_bytes(image)
        stamp.write_bytes(receipt[1:])
        run(*one, ok=False)
        stamp.unlink()
        run(*one, ok=False)
        assert path.read_bytes() == image and not stamp.exists()

    flags = (*base, "--at", "f3", "--resume", "--stills", tmp / "cup")
    run(*flags, film="celadon")
    assert "reused" in run(*flags, film="celadon")
    run(*flags, "--set", "glaze=0.25", film="celadon", ok=False)
    run(*flags, ok=False)  # Different film
    for slot in ("--environment", "--map"):
        texture = tmp / "external.ppm"
        texture.write_bytes(b"P6\n2 1\n255\nABCDEF")
        destination = tmp / slot[2:]
        args = (*base, "--at", "f36", "--input", "build/pose.glb", "--fit", "--clip", "0",
                "--resume", "--stills", destination, slot, f"0={texture}" if slot == "--map" else texture)
        run(*args)
        assert "reused" in run(*args)
        texture.write_bytes(b"P6\n2 1\n255\nABCDEG")
        run(*args, ok=False)
    run("--resume", ok=False)
    run("--pipe", "--resume", "--stills", tmp / "pipe", "--format", "png", ok=False)
    for extra in (("--lint",), ("--pick", "0,0"), ("--scout",), ("--qa",), ("--measure", "1"),
                  ("--export", tmp / "model.glb"), ("--still", tmp / "frame.png")):
        run("--at", "f0", "--stills", tmp / "extra", "--resume", *extra, ok=False)

    # Mix old and fresh PPM frames in a single pipe. Progress and reuse
    # messages belong on stderr, including after a complete restart.
    frames = tmp / "streamed frames"
    keep = ("--stills", frames, "--resume")
    run(*base, *keep, "--at", "f1,f5", "--format", "ppm")
    stream = ["build/tests/orbit", "--allow-files", ".", "--allow-fork", "--",
              *base, "--at", "f1,f3,f5", "--pipe"]
    fresh = sp.check_output(stream)
    result = sp.run([*stream, *keep, "--progress"], check=True, capture_output=True)
    assert result.stderr.count(b"reused") == 2 and result.stdout == fresh
    assert fresh == b"".join(p.read_bytes() for p in sorted(frames.glob("*.ppm")))
    result = sp.run([*stream, *keep, "--progress", "--quiet"], check=True, capture_output=True)
    assert not result.stderr and result.stdout == fresh


def check_draft(tmp):
    info = json.loads(run("--info"))
    draft = json.loads(run("--draft", "--info"))
    assert draft == dict(info, width=320, height=180, bounces=1, spp=1)
    custom = ["--spp", "3", "--size", "481x301", "--bounces", "2"]
    for args in (["--draft", *custom], [*custom, "--draft"]):
        assert json.loads(run(*args, "--info")) == dict(info, width=481, height=301, bounces=2, spp=3)
    run("--draft", "--at", "f7", "--still", tmp / "draft.png")
    run("--size", "320x180", "--spp", "1", "--bounces", "1", "--at", "f7", "--still", tmp / "manual.png")
    assert (tmp / "draft.png").read_bytes() == (tmp / "manual.png").read_bytes()


def check_endgame(tmp):
    # Mapping slot zero should change all 32 light tiles. Inspect the exported
    # GLB directly so a reader that merges duplicates cannot mask regressions.
    tile = tmp / "tile.ppm"
    tile.write_bytes(b"P6\n1 1\n255\n\xff\0\0")
    dst = tmp / "endgame.glb"
    run("--at", "f29", "--map", f"0={tile}", "--export", dst, film="endgame")
    data = dst.read_bytes()
    doc = json.loads(data[20:20 + int.from_bytes(data[12:16], "little")])
    materials = doc["materials"]
    assert len(materials) == 6 and "baseColorTexture" in materials[0]["pbrMetallicRoughness"]
    assert "baseColorTexture" not in materials[1]["pbrMetallicRoughness"]
    nodes = [node["mesh"] for node in doc["nodes"]]
    primitives = [mesh["primitives"][0] for mesh in doc["meshes"]]
    assert len(nodes) == 84 and len(primitives) == 12
    squares = [primitives[i] for i in nodes[:64]]
    assert len(set(nodes[:64])) == 2 and len({p["attributes"]["POSITION"] for p in squares}) == 1
    assert [p["material"] for p in squares] == [(r + c) % 2 for r in range(8) for c in range(8)]
    # The kings share body geometry but use different finishes and identical trim.
    white, black = primitives[nodes[66]], primitives[nodes[71]]
    assert white["attributes"] == black["attributes"] and white["indices"] == black["indices"]
    assert white["material"] != black["material"] and nodes[67:71] == nodes[72:76]


def check_shutter(tmp):
    # This one-pixel film has known radiance and exposure at every time.
    # Four samples of a 180-degree shutter land on 1,3,5,7 sixteenths.
    src = tmp / "shutter.goose"
    signal = tmp / "gain.bin"
    src.write_text(f'import shot from "{os.path.relpath("src", tmp)}";\nimport os;\n' +
                   f'let signal = "{signal}";\n' + """
fn draw(s: Scene&, f: Frame) {
    let u = f.time*f.fps - f.number;
    s.camera = Camera { eye: v(0,0,1), aim: float3_0 };
    if f.number < 2 { s.exposure = 1.0 + u; }
    if f.number == 2 { s.exposure = if u < 0.25 { 0.0 } else { 2.0 }; }
    if f.number == 3 { s.exposure = 1.25; }
    if f.number == 4 && u >= 0.3125 { s.exposure = -1.0; }
    if f.number == 6 { s.exposure = if u < 0.25 { 1.5 } else { 0.5 }; }
    if f.number == 5 && u > 0.4 {
        var gain: u8[>..] = [];
        if read_file(signal,gain) { s.exposure = gain[0]; }
    }
    let light = if f.number == 1 { u } else { 0.25 };
    var wall = Mesh {};
    panel(wall);
    instance(s,add_mesh(s,wall),Transform {},Material { emission: rgb(light) });
}
fn main() {
    film(Film { title: "Shutter", frames: 7, fps: 8,
                render: Render { width: 1, height: 1, spp: 1 } },draw);
}
""")
    exe = tmp / "shutter"
    sp.run(["./scripts/build", src, exe], check=True)
    cmd = [exe, "--allow-files", ".", "--", "--curve", "linear", "--shutter", "180"]

    def frame(n, *flags, ext="ppm"):
        out = tmp / f"gain.{ext}"
        sp.run([*cmd, "--at", f"f{n}", "--still", out, "--quiet", *flags], check=True)
        return out.read_bytes()

    fixed = frame(3)
    assert fixed.endswith(bytes([80] * 3))  # 0.25 * 1.25
    assert fixed == frame(0) == frame(0, "--temporal", "1") == frame(5, "--exposure", "1.25")
    assert fixed == sp.check_output([*cmd, "--at", "f0", "--pipe"])
    assert frame(0, "--exposure", "2").endswith(bytes([159] * 3))
    # Mean of u*(1+u) is 85/256. Multiplying the means gives 80/256.
    assert frame(1).endswith(bytes([85] * 3))
    pick = [*cmd, "--at", "f1", "--pick", "0,0", "--quiet"]
    first = sp.check_output(pick)
    assert b"0.0625" in first and first == sp.check_output([*pick, "--still", tmp / "pick.png"])
    assert frame(2) == frame(5) == frame(6)  # Zero and late exposure changes.
    for ext in ("pfm", "exr"):
        assert frame(0, "--exposure", "3", ext=ext) == frame(5, ext=ext)
    assert frame(0, "--pass", "emission", "--exposure", "3") == frame(5)

    # Changing only the final shutter sample must invalidate the receipt.
    resume = [*cmd, "--at", "f5", "--stills", tmp / "shutter frames", "--resume"]
    sp.run(resume, check=True, capture_output=True)
    assert b"reused" in sp.check_output(resume)
    signal.write_bytes(bytes([2]))
    result = sp.run(resume, capture_output=True)
    assert result.returncode == 2 and b"pose changed" in result.stderr

    # The nominal pose and first two shutter samples pass validation.
    lint = [*cmd, "--at", "f4", "--lint", "--quiet"]
    sp.run([*lint, "--shutter", "0"], check=True)
    result = sp.run(lint, capture_output=True)
    assert result.returncode == 2 and b"f4 shutter sample 3/4" in result.stderr

    # Both the exported mesh and the camera query use the first midpoint.
    # A companion still must not move either of them to a different time.
    for ext in ("gltf", "glb"):
        out = tmp / "timed.obj"
        flags = ("--at", "f36", "--input", f"build/pose.{ext}", "--clip", "0", "--fit",
                 "--spp", "1", "--size", "67x37", "--export", out, "--scout", "--quiet")
        for count in (1, 4):
            args = (*flags, "--temporal", str(count), "--shutter", "180")
            bounds = run(*args)
            mesh = out.read_bytes()
            vertices = [line.split()[1:] for line in mesh.splitlines() if line.startswith(b"v ")]
            x, y, _ = map(float, vertices[3])
            t = (36 + 0.25 / count) / 24 - 1
            assert abs(x - (2 + 2*t + math.cos(math.pi*t/3))) < 1e-5
            assert abs(y - math.sin(math.pi*t/3)) < 1e-5
            assert bounds and run(*args, "--still", tmp / "timed.png") == bounds
            assert out.read_bytes() == mesh


def check_preview(tmp):
    info = json.loads(run("--info"))
    assert not info["balanced_preview"]
    assert json.loads(run("--preview", "--info")) == dict(
        info, spp=4, bounces=5, shade_block=4, balanced_preview=True)
    for flags in (["--draft", "--preview"], ["--preview", "--draft"]):
        run(*flags, "--info", ok=False)
    for flags in ([], ["--spp", "5"], ["--pass", "normal"], ["--exact"], ["--shade-block", "2"]):
        timed = json.loads(run("--size", "67x39", "--preview", *flags, "--measure", "1", film="celadon"))
        assert timed["balanced_preview"] is (not flags)
    path = tmp / "preview.png"

    def image(*flags, fork=True):
        run("--size", "131x75", "--at", "f57", *flags, "--still", path, film="celadon", allow_fork=fork)
        return path.read_bytes()

    base = ["--spp", "4", "--bounces", "5", "--denoise", "0.95", "--denoise-range", "0.65",
            "--denoise-passes", "4"]
    preview = image("--preview", "--jobs", "1")
    assert preview == image("--preview", "--jobs", "4") == image("--preview", fork=False)
    assert preview != image(*base, "--shade-block", "4")
    assert image("--preview", "--exact") == image("--exact", *base)
    assert image("--preview", "--pass", "normal") == image("--pass", "normal", *base)
    manual = ["--bounces", "2", "--spp", "3", "--shade-block", "2", "--denoise", "0.42",
              "--denoise-range", "0.23", "--denoise-passes", "2"]
    assert image(*manual) == image("--preview", *manual) == image(*manual, "--preview")
    assert image("--preview", "--denoise", "0") != preview


def check_shared_shading(tmp):
    args = ["--size", "101x53", "--spp", "4", "--bounces", "3", "--at", "f57"]
    assert json.loads(run("--info"))["shade_block"] == 1
    assert json.loads(run("--shade-block", "2", "--info"))["shade_block"] == 2
    for flags in ([], ["--pass", "normal"], ["--exact"]):
        timed = json.loads(run(*args, *flags, "--shade-block", "4", "--measure", "1", film="celadon"))
        assert timed["shade_block"] == (1 if flags else 4)

    def image(*flags, fork=True):
        target = tmp / "cup.png"
        run(*args, *flags, "--denoise", "0.95", "--denoise-range", "0.65", "--denoise-passes", "4",
            "--still", target, film="celadon", allow_fork=fork)
        return target.read_bytes()

    normal = image()
    assert normal == image("--shade-block", "1")
    assert normal == image("--shade-block", "4", "--exact") == image("--exact", "--shade-block", "2")
    preview = image("--shade-block", "4", "--jobs", "1")
    assert preview != normal
    assert preview == image("--shade-block", "4", "--jobs", "4")
    assert preview == image("--shade-block", "4", "--jobs", "4", fork=False)
    for n in ("0", "3", "5", "2.5"):
        run("--shade-block", n, "--info", ok=False)


def check_movie_color(tmp):
    for name in "depth normal geometric position roughness metallic emission object uv".split():
        assert run("--movie-info", "--pass", name, "--curve", "aces") == "24 linear\n"
    # A saturated field exposes a wrong YUV matrix without edge losses
    # from chroma subsampling. Albedo overrides even an authored linear grade.
    src = tmp / "swatch.goose"
    src.write_text(f'import shot from "{os.path.relpath("src", tmp)}";\n' + """
fn draw(s: Scene&, f: Frame) {
    s.camera = Camera { eye: v(0,0,1), aim: float3_0, fov: 32 };
    var wall = Mesh {};
    panel(wall);
    instance(s,add_mesh(s,wall),Transform {},Material {
        albedo: v(0.01,0.82,0.04), emission: v(0.9,0.02,0.05)
    });
}
fn main() {
    film(Film { title: "Swatch", frames: 1, fps: 25, grade: Grade { curve: Curve.Linear },
                render: Render { width: 32, height: 24, spp: 1, pass: Pass.Albedo } },draw);
}
""")
    launcher = Path("goose-shot").resolve()
    srgb = "iec61966-2-1"
    cases = [("mov", srgb, []), ("mp4", "linear", ["--pass", "beauty"]),
             ("mov", "linear", ["--curve", "aces", "--pass", "emission"]),
             ("mp4", srgb, ["--pass", "beauty", "--curve", "srgb"])]
    for i, (ext, trc, flags) in enumerate(cases):
        out = tmp / f"swatch-{i}.{ext}"
        sp.run([launcher, "movie", src.name, out.name, "--quiet", *flags], cwd=tmp, check=True)
        meta = sp.check_output(["ffprobe", "-loglevel", "error", "-show_streams", "-show_frames",
                                "-of", "json", out])
        info = json.loads(meta)
        video, = info["streams"]
        frame, = info["frames"]
        assert video["avg_frame_rate"] == "25/1" and frame["color_range"] == "tv"
        for item in (video, frame):
            assert item["color_primaries"] == item["color_space"] == "bt709"
            assert item["color_transfer"] == trc
        ppm = sp.check_output([tmp / "build/swatch", "--", "--pipe", *flags]).split(b"\n", 3)[-1]
        rgb = sp.check_output(["ffmpeg", "-loglevel", "error", "-i", out,
                               "-pix_fmt", "rgb24", "-f", "rawvideo", "-"])
        assert len(rgb) == len(ppm) == 32*24*3
        assert max(abs(a - b) for a, b in zip(rgb, ppm)) <= 5

    # A missing input fails during the render, after staging has begun.
    cmd = [launcher, "movie", src.name, "failed.mp4", "--input", "missing.obj"]
    assert sp.run(cmd, cwd=tmp, capture_output=True).returncode != 0
    assert not (tmp / "failed.mp4").exists() and not list(tmp.glob(".goose-shot.*"))


def check(tmp):
    info = json.loads(run("--info"))
    assert (info["frames"], info["fps"], info["title"]) == (48, 24, "Orbit")
    assert "--stills" in run("--help")
    assert "glaze=" in run("--params", film="celadon")
    assert "checked 48 frames" in run("--lint")
    lines = run("--qa", "--qa-object", "1", "--qa-strict").splitlines()
    frames, summary = [json.loads(v) for v in lines[:-1]], json.loads(lines[-1])
    assert len(frames) == 48 and summary["type"] == "qa_summary"
    assert summary["issues"] == 0 and summary["checked"] == 48
    for i, frame in enumerate(frames):
        assert frame["type"] == "qa_frame" and frame["frame"] == i and frame["checked"] == 1
    scoped = run("--qa", "--range", "2:4", "--qa-all", "--qa-jump", "0").splitlines()
    assert len(scoped) == 4 and json.loads(scoped[-1])["frames"] == 3
    assert json.loads(scoped[-1])["issues"] > 0  # The floor crosses the near plane.
    strict = sp.run(["build/tests/orbit", "--", "--qa", "--qa-object", "1", "--qa-margin",
                     "179", "--qa-strict", "--at", "f7"], capture_output=True, text=True)
    assert strict.returncode == 3 and json.loads(strict.stdout.splitlines()[-1])["issues"] > 0
    assert "object 0 bounds" in run("--scout")
    assert " material=" in run("--size", "97x65", "--pick", "48,32")
    results = run("--measure", "4", "--range", "10:11", "--size", "99x63", "--jobs", "2",
                  "--spp", "4", "--pass", "depth")
    assert len(results.splitlines()) == 2
    for frame, line in enumerate(results.splitlines(), start=10):
        data = json.loads(line)
        assert (data["frame"], data["spp"], data["mode"]) == (frame, 1, "depth")
        assert data["triangles"] > 0 and data["jobs_requested"] == 2
        assert len(data["times_ms"]) == 4 and min(data["times_ms"]) > 0
        assert abs(statistics.median(data["times_ms"]) - data["median_ms"]) < 1e-8
        assert abs(data["setup_ms"] + data["warmup_ms"] - data["first_frame_ms"]) < 1e-8
    timed = json.loads(run("--measure", "3", "--size", "65x55", "--spp", "1", "--exact"))
    assert timed["mode"] == "beauty" and len(timed["times_ms"]) == 3
    run("--at", "0.5s", "--set", "glaze=0.05", "--lint", film="celadon")

    args = ("--size", "97x83", "--spp", "4", "--bounces", "2")
    run("--range", "10:12", "--stills", tmp, "--jobs", "4", *args)
    assert sorted(p.name for p in tmp.iterdir()) == [f"f{n:06}.png" for n in range(10, 13)]
    expected = (tmp / "f000012.png").read_bytes()
    assert expected.startswith(b"\x89PNG\r\n\x1a\n")
    assert expected != (tmp / "f000010.png").read_bytes()
    review = tmp / "review"
    run("--stills", review, "--at", "f10,0.5s,14", *args)
    assert sorted(p.name for p in review.iterdir()) == [f"f{n:06}.png" for n in (10, 12, 14)]
    assert (review / "f000012.png").read_bytes() == expected
    assert "checked 3 frames" in run("--at", "0s,f9,1s", "--lint")
    sparse = json.loads(run("--qa", "--at", "f1,f6,f20").splitlines()[-1])
    assert sparse["frames"] == 3
    for jobs, fork in [(1, True), (4, False)]:
        path = tmp / f"seek-{jobs}.png"
        run("--at", "0.5s", "--still", path, "--jobs", str(jobs), *args, allow_fork=fork)
        assert path.read_bytes() == expected
    blurred = tmp / "blur.png"
    run(*args, "--at", "f12", "--still", blurred, "--temporal", "3", "--shutter", "270")
    assert blurred.read_bytes() != expected
    def exposure(*opts):
        run(*args, "--at", "f12", "--still", blurred, *opts)
        return blurred.read_bytes()

    assert exposure("--temporal", "3", "--shutter", "0") == expected
    assert exposure("--shutter", "0", "--temporal", "3") == expected
    assert exposure("--temporal", "1") == expected
    default_blur = exposure("--shutter", "180")
    assert default_blur == exposure("--temporal", "4")
    assert default_blur == exposure("--temporal", "4", "--shutter", "180")
    assert exposure("--shutter", "180", "--temporal", "1") not in (default_blur, expected)
    denoise = ("--denoise", "0.95", "--denoise-range", "0.3", "--denoise-passes", "3")
    assert exposure(*denoise, "--denoise-range", "0") == expected
    assert exposure(*denoise, "--denoise", "0") == expected
    assert exposure(*denoise) != exposure(*denoise, "--denoise-passes", "1")
    # Use enough pixels to split the filter into several bands.
    settings = (*denoise, "--size", "512x384", "--spp", "1")
    reference = exposure(*settings, "--jobs", "1")
    assert exposure(*settings, "--jobs", "4") == reference
    run(*args, "--at", "f12", "--still", blurred, *settings, "--jobs", "4", allow_fork=False)
    assert blurred.read_bytes() == reference
    assert expected[37:41] == b"sRGB"
    assert exposure("--pass", "albedo")[37:41] == b"sRGB"
    assert exposure("--curve", "linear")[37:41] == b"IDAT"
    for channel in ("normal", "uv", "depth", "metallic", "roughness", "position"):
        assert exposure("--pass", channel)[37:41] == b"IDAT"

    for suffix in ["glb", "gltf", "obj"]:
        model = tmp / ("model." + suffix)
        run("--at", "f12", "--export", model)
        run("--input", model, "--lint", "--at", "f12")
        run("--input", model, "--clip", "0", "--lint", "--at", "f12", ok=False)

    # The asset animation suite writes the same two-node animation in
    # both containers. Clip 0 moves the parent between seconds 1 and 3.
    run("--clip", "0", "--lint", ok=False)
    for ext in ("gltf", "glb"):
        source = f"build/pose.{ext}"
        for index in ("-1", "99"):
            run("--input", source, "--clip", index, "--lint", "--at", "f0", ok=False)

        def pose(frame, *args):
            dst = tmp / f"posed-{ext}.obj"
            run(*args, "--input", source, "--at", frame, "--export", dst)
            vertices = [line.split()[1:] for line in dst.read_text().splitlines() if line.startswith("v ")]
            return tuple(map(float, vertices[3]))

        assert pose("f12") == (10, 0, 0)
        assert pose("f0", "--clip", "0") == (3, 0, 0)
        xyz = pose("f36", "--clip", "0")
        assert abs(xyz[0] - 3.8660254) < 1e-5 and abs(xyz[1] - 0.5) < 1e-5

        # Seek across clip keys and compare with independent shutter exposures.
        flags = ("--input", source, "--clip", "0", "--temporal", "2", "--shutter", "270",
                 "--size", "88x57", "--spp", "1")
        sequence = tmp / f"clip-{ext}"
        run(*flags, "--stills", sequence, "--at", "f0,f32,f36")
        for frame in (0, 32, 36):
            target = tmp / f"single-{frame}.png"
            run(*flags, "--at", f"f{frame}", "--still", target)
            assert target.read_bytes() == (sequence / f"f{frame:06}.png").read_bytes()

    for ext, header in [("exr", b"v/1\x01"), ("pfm", b"PF\n97 83\n"), ("ppm", b"P6\n97 83\n")]:
        directory = tmp / ext
        run("--at", "f12", "--size", "97x83", "--pass", "depth", "--format", ext,
            "--stills", directory)
        assert (directory / ("f000012." + ext)).read_bytes().startswith(header)
    run("--at", "f12", "--environment", tmp / "pfm/f000012.pfm", "--env-strength", "0.2",
        "--env-rotation", "123", "--map", f"0={tmp}/f000012.png", "--size", "33x21",
        "--bounces", "2", "--still", tmp / "mapped.png")
    # File maps are decoded once. The second frame still needs the
    # right slots after the film and the model have loaded their maps.
    settings = ("--input", "build/paint.glb", "--environment", tmp / "pfm/f000012.pfm",
                "--map", f"0={tmp}/f000012.png", "--map", f"1.normal={tmp}/f000012.png",
                "--size", "69x43", "--spp", "1")
    repeated = tmp / "mapped-input"
    run(*settings, "--at", "f0,f12", "--stills", repeated)
    run(*settings, "--at", "f12", "--still", tmp / "mapped-input.png")
    assert (repeated / "f000012.png").read_bytes() == (tmp / "mapped-input.png").read_bytes()
    maps = ["--map", f"0.normal={tmp}/f000012.png", "--map", f"0.emission={tmp}/f000012.png",
            "--map", f"0.metallic-roughness={tmp}/f000012.png"]
    for channel in ("roughness", "metallic", "emission", "geometric", "position", "normal"):
        output = tmp / f"{channel}.exr"
        run("--at", "f12", "--size", "31x17", *maps, "--pass", channel, "--still", output)
        assert output.read_bytes().startswith(b"v/1\x01")
    # Each frame exceeds a standard 64 KiB pipe buffer. Compare the full
    # binary stream, including zeros, with independently saved files.
    frames = tmp / "stream"
    clip = ("--range", "1:3", "--size", "293x105", "--spp", "1", "--jobs", "4")
    run("--stills", frames, "--format", "ppm", *clip)
    stream = sp.run(["build/tests/orbit", "--allow-fork", "--", "--pipe", "--progress", *clip],
                    capture_output=True, check=True)
    assert stream.stdout == b"".join(p.read_bytes() for p in sorted(frames.glob("*.ppm")))
    assert b"3/3  f3 " in stream.stderr

    for bad in [("--size", "999999x999999"), ("--spp", "0"), ("--jobs", "65"),
                ("--at", "f48"), ("--at", "2s"), ("--at", "0s", "--range", "0:1"),
                ("--range", "3:1"), ("--pick", "640,359"), ("--pass", "flat"),
                ("--range", "1:2"), ("--format", "exr"), ("--format", "ppm", "--still", "no.png"),
                ("--at", "f0,"), ("--at", ",f2"), ("--at", "1,,3"), ("--at", "f9,f8", "--lint"),
                ("--at", "0.5s,f12", "--lint"), ("--at", "0,2", "--still", "no.png"),
                ("--at", "0,2"), ("--at", "0,2", "--export", "no.obj"),
                ("--qa", "--shutter", "180", "--temporal", "1"),
                ("--measure", "1", "--shutter", "180", "--temporal", "1"),
                ("--set", "missing=1"), ("--map", "521=bad.png"), ("--format", "mp4"),
                ("--map", "0.unknown=bad.png"), ("--pipe", "--scout"), ("--pipe", "--format", "png"),
                ("--qa", "--measure", "3"), ("--qa", "--pipe"), ("--qa", "--still", "no.png"),
                ("--qa-all",), ("--qa-jump", "1"), ("--qa", "--qa-margin", "180"),
                ("--qa", "--qa-object", "-1"), ("--qa", "--qa-all", "--qa-object", "1"),
                ("--measure", "0"), ("--measure", "1", "--pipe"), ("--measure", "1", "--shutter", "60"),
                ("--denoise-passes", "0"), ("--denoise-passes", "6"), ("--denoise-range", "-1"),
                ("--denoise-range", "inf"), ("--exposure", "NaN"), ("--still",), ("--unknown", "1")]:
        run(*bad, ok=False)
    run("--set", "glaze=0.01", "--lint", film="celadon", ok=False)

    if shutil.which("ffmpeg") and shutil.which("ffprobe"):
        check_movie_color(tmp)
        path = tmp / "clip.mp4"
        sp.run(["./goose-shot", "movie", "orbit", path, "--quiet", "--size", "91x61",
                "--range", "18:21", "--spp", "1"], check=True)
        meta = sp.check_output(["ffprobe", "-loglevel", "error", "-show_streams", "-of", "json", path])
        video, = json.loads(meta)["streams"]
        assert video["nb_frames"] == "4" and video["avg_frame_rate"] == "24/1"
        assert video["codec_name"] == "h264" and video["width"] == 92 and video["height"] == 62
        assert video["color_transfer"] == "iec61966-2-1"  # Default ACES display
        # A movie can restart the encoder with its verified PPM sequence.
        cache = tmp / "movie frames"
        flags = ["--size", "91x61", "--range", "18:21", "--spp", "1", "--stills", cache, "--resume"]
        replay = tmp / "replay.mp4"
        command = ["./goose-shot", "movie", "orbit"]
        sp.run([*command, tmp / "first.mp4", *flags, "--quiet"], check=True)
        (cache / "f000019.ppm").unlink()
        resumed = sp.run([*command, replay, *flags], check=True, capture_output=True)
        assert resumed.stderr.count(b"reused") == 3
        assert replay.read_bytes() == path.read_bytes()
        (cache / "f000020.ppm").write_bytes(b"bad")
        failed = tmp / "bad-frame.mp4"
        result = sp.run([*command, failed, *flags], capture_output=True)
        assert result.returncode != 0 and not failed.exists() and b"unreadable frame" in result.stderr
        # Isolate the render shortcut's default name from any user movie.
        launcher = Path("goose-shot").resolve()
        render = [launcher, "render", "orbit", "--quiet", "--size", "64x48",
                  "--range", "0:2", "--spp", "1"]
        sp.run(render, cwd=tmp, check=True)
        rendered = tmp / "build/orbit.mp4"
        stream = sp.check_output(["ffprobe", "-loglevel", "error", "-show_streams", "-of", "json", rendered])
        assert json.loads(stream)["streams"][0]["nb_frames"] == "3"
        assert sp.run(render, cwd=tmp, capture_output=True).returncode == 2
        # A failed film must not publish a partial movie, and an existing
        # movie must survive a repeat command.
        original = path.read_bytes()
        for out in (path, tmp / "failed.mov"):
            cmd = ["./goose-shot", "movie", "orbit", out, "--at", "f99"]
            assert sp.run(cmd, capture_output=True).returncode != 0
        assert path.read_bytes() == original and not (tmp / "failed.mov").exists()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as directory:
        tmp = Path(directory).resolve().relative_to(Path.cwd())
        check_catalog(tmp)
        check(tmp)
        check_shutter(tmp)
        check_fit(tmp)
        check_output_paths(tmp)
        check_cutout(tmp)
        check_unlit(tmp)
        check_pick_lights()
        check_inspection(tmp)
        check_draft(tmp)
        check_crop(tmp)
        check_resume(tmp)
        check_preview(tmp)
        check_shared_shading(tmp)
        check_endgame(tmp)
        check_template(tmp)
        check_examples(tmp)
        check_example_imports(tmp)
        check_build(tmp)
        check_cpu(tmp)
    print("film CLI tests passed")
