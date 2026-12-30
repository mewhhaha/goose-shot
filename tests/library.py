"""Check the searchable library, exported geometry and real incremental recipe."""
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def geometry(file):
    """Read the actual indexed positions, including interleaved vertex data."""
    data = file.read_bytes()
    size, = struct.unpack_from("<I", data, 12)
    model = json.loads(data[20:20+size])

    def stream(index, fmt):
        accessor = model["accessors"][index]
        view = model["bufferViews"][accessor["bufferView"]]
        base = 28+size+view.get("byteOffset", 0)+accessor.get("byteOffset", 0)
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, data, base+i*stride) for i in range(accessor["count"])]

    geometry = []
    for mesh in model["meshes"]:
        for primitive in mesh["primitives"]:
            positions = stream(primitive["attributes"]["POSITION"], "<3f")
            i = primitive["indices"]
            indices = stream(i, {5123: "<H", 5125: "<I"}[model["accessors"][i]["componentType"]])
            assert indices and len(indices) % 3 == 0
            assert all(math.isfinite(x) for p in positions for x in p)
            for k in range(0, len(indices), 3):
                a, b, c = [positions[j] for j, in indices[k:k+3]]
                x, y, z = (p-q for p, q in zip(b, a))
                u, v, w = (p-q for p, q in zip(c, a))
                assert (y*w-z*v, z*u-x*w, x*v-y*u) != (0, 0, 0), (file, k)
            geometry.append(positions)
    return model, geometry


def check(project):
    def run(*argv):
        proc = subprocess.run([ROOT/"goose-shot", *argv], cwd=project, text=True, capture_output=True)
        assert not proc.returncode, (argv, proc)
        return proc.stdout

    def search(*terms):
        return json.loads(run("library", *terms, "--json"))

    def framing(film, *args):
        lines = run(film, *args, "--qa", "--qa-margin", "4", "--qa-strict")
        summary = json.loads(lines.splitlines()[-1])
        assert summary["frames"] == 48 and summary["issues"] == 0 and summary["checked"]

    catalog = search()
    assert catalog["version"] == 1
    assert {a["category"] for a in catalog["assets"]} == {"rock", "crafted", "vegetation"}
    assert search("absent")["assets"] == []
    assert search("BRASS", "posts") == search("brass posts") == search("lantern")
    assert "headland::rosette" in run("library", "plant")
    # Keep outputs in our own project and use the exact shipped recipe.
    manifest = catalog["manifest"]
    recipe = json.loads((ROOT/manifest).read_bytes())
    for item in recipe["assets"]:
        item["film"] = str(ROOT/item["film"])
    (project/manifest).write_text(json.dumps(recipe))
    (project/"library").mkdir()
    shutil.copy(ROOT/"library/budgets.json", project/"library")
    ids = [a["id"] for a in catalog["assets"]]
    assert json.loads(run("assets", manifest))["built"] == ids
    assert json.loads(run("assets", manifest))["skipped"] == ids

    for asset in catalog["assets"]:
        name, film = asset["id"], asset["film"]
        assert search(asset["category"], name)["assets"] == [asset]
        for field in ("module", "source", "preview"):
            assert (ROOT/asset[field]).is_file()
        params = json.loads(run(film, "--params", "--json"))["params"]
        assert [{k: p[k] for k in ("name", "default", "min", "max")} for p in params] == [
            {k: v for k, v in p.items() if k != "kind"} for p in asset["controls"]]
        framing(film)
        path = project/"build/library"/(name+".glb")
        assert path.with_suffix(".png").read_bytes()[:8] == b"\x89PNG\r\n\x1a\n"
        report = json.loads(path.with_name(name+"-cost.json").read_bytes())
        assert report["strict"] and report["within_budget"] and report["profile"] == "prop"
        assert report["totals"]["encoded_bytes"] == path.stat().st_size
        assert all(0 < report["totals"][k] <= n for k, n in report["limits"].items())
        model, positions = geometry(path)
        root = model["nodes"][0]
        assert root["name"] == name.title() and len(root["children"]) == report["totals"]["instances"]
        assert all(node["name"] for node in model["nodes"])
        assert all(m["name"].startswith(root["name"]) for m in model["materials"])
        assert json.loads(run(film, "--input", path.relative_to(project), "--lint", "--json", "--at", "f0"))["ok"]

        # The camera orbits, but the same seed must export exactly the same bytes.
        command = asset["commands"]["export"]
        exported = project/command[command.index("--export")+1]
        run(*command[1:], "--at", "f12")
        assert exported.read_bytes() == path.read_bytes()
        run(*command[1:], "--set", "seed=37")
        assert geometry(exported)[1] != positions
        for limit in ("min", "max"):
            args = [v for p in params for v in ("--set", f"{p['name']}={p[limit]}")]
            run(*command[1:], *args)
            geometry(exported)
        run(*asset["commands"]["preview"][1:])
        assert (project/asset["commands"]["preview"][-1]).is_file()

    framing(catalog["composition"])
    run(catalog["composition"], "--export", "shoal.glb")
    model, _ = geometry(project/"shoal.glb")
    nodes = model["nodes"]
    assert {nodes[i]["name"] for i in nodes[0]["children"]} == {
        "Shoal", "Beacon", "Lamp", "Plant1", "Plant2", "Plant3"}


with tempfile.TemporaryDirectory() as folder:
    check(Path(folder))
