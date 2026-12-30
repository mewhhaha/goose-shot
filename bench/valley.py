"""Build the Alder Ford game, verify a trail edit and walk the collision route."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "tests" / "engine"
sys.path.insert(0, str(ENGINE))
sys.path.insert(0, str(ROOT / "scripts"))
from check import VALIDATOR
from godot_zip import check_archive, play_command, write_project

GODOT = os.environ.get("GODOT", "godot")
BASE = ROOT / "build" / "valley"
GAME = BASE / "game"
EXE = ROOT / "build" / "engine" / "valley"
FRAMES = BASE / "frames"
RUNTIME = ("project.godot", "valley.tscn", "play.gd", "valley.gd", "river.gdshader", "README.txt")
SHARED = ("goose_wind.gd", "goose_wind.gdshader", "goose_daylight.gd",
          "goose_daylight.gdshader", "goose_chunks.gd")


def run(*args, timeout=120):
    if args[0] != GODOT:
        subprocess.run(args, cwd=ROOT, timeout=timeout, check=True)
        return
    # Godot may exit successfully after an error in the project's _ready
    # callback, especially with --quit-after during the startup smoke test.
    result = subprocess.run(args, cwd=ROOT, timeout=timeout, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    print(result.stdout, end="")
    result.check_returncode()
    if "ERROR:" in result.stdout:
        raise RuntimeError("Godot reported a valley runtime error")


def document(path):
    return json.loads(path.read_text())


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def distance(point, route):
    """Minimum horizontal distance to a piecewise linear centerline."""
    x, z = point
    best = math.inf
    for (x0, _, z0), (x1, _, z1) in zip(route, route[1:]):
        dx, dz = x1 - x0, z1 - z0
        t = ((x - x0) * dx + (z - z0) * dz) / (dx * dx + dz * dz)
        t = min(1.0, max(0.0, t))
        best = min(best, (x - (x0 + t * dx)) ** 2 + (z - (z0 + t * dz)) ** 2)
    return math.sqrt(best)


def placements(folder):
    manifest = document(folder / "chunks.json")
    route = document(folder / "route.json")
    assert (manifest["columns"], manifest["rows"], route["seed"]) == (2, 2, 6347)
    assert min(p[2] for p in route["stream"]) < 0 < max(p[2] for p in route["stream"])
    result = {}
    for tile in manifest["tiles"]:
        dx, dy, dz = tile["origin"]
        items = document(folder / tile["instances"])["instances"]
        assert tile["count"] == len(items)
        for item in items:
            key = item["id"]
            assert key not in result, f"duplicate placement {key}"
            x, y, z = item["translation"]
            item["position"] = (x + dx, y + dy, z + dz)
            root = x + dx, z + dz
            for line in ("trail", "stream"):
                gap = distance(root, route[line]) - route[line + "_radius"]
                assert gap > 0.05, f"{key} encroaches on {line} at {root}"
            result[key] = item
    return result


def compare(first, repeat, edited):
    all_files = {p.name: digest(p) for p in first.iterdir()}
    assert all_files == {p.name: digest(p) for p in repeat.iterdir()}, "nondeterministic output"
    assert set(all_files) == {p.name for p in edited.iterdir()}
    changed = sorted(name for name, value in all_files.items() if digest(edited / name) != value)
    assert changed == ["chunks.json", "path-mask.png", "route.json", "tile-0-1-0.glb",
                       "tile-0-1-1.glb", "tile-0-1.json"], changed
    initial = placements(first)
    assert initial == placements(repeat)
    variant = placements(edited)
    trees = {k for k, item in initial.items() if item["prototype"] in ("1", "2")}
    assert trees == {k for k, item in variant.items() if item["prototype"] in ("1", "2")}
    moved = []
    for key in sorted(trees):
        a, b = initial[key], variant[key]
        if a == b:
            continue
        x, y, z = a["position"]
        assert -22 < x < -5 and 3.5 < z < 12, f"distant tree {key} moved"
        assert a["position"][::2] == b["position"][::2]
        assert all(a[k] == b[k] for k in ("rotation", "scale", "prototype"))
        moved.append({"id": key, "height_delta": b["position"][1] - y})
    report = {"files": all_files, "placements": len(initial), "trees": len(trees),
              "added": len(variant.keys() - initial.keys()),
              "removed": len(initial.keys() - variant.keys()),
              "changed": changed, "trees_regrounded": moved}
    (BASE / "rebuild.json").write_text(json.dumps(report, indent=2, sort_keys=True))
    print(f"Two identical builds, {len(all_files)} files, {len(initial)} placements")
    print(f"Trail edit kept {len(trees)} tree IDs. Local height adjustments", moved)
    print("Changed outputs", ", ".join(changed))


def publish(source, target):
    """Leave a byte-identical asset and its timestamp alone."""
    if target.exists() and digest(source) == digest(target):
        return False
    temporary = target.with_name(target.name + ".tmp")
    shutil.copyfile(source, temporary)
    temporary.replace(target)
    return True


def game_files(data):
    """Include just the runtime dependencies from the current chunk manifest."""
    names = {"chunks.json", "route.json", "bridge.glb", "water.glb", "valley.exr", "valley.sky.json"}
    chunks = document(data / "chunks.json")
    for item in chunks["prototypes"]:
        names.add(item["model"])
        if item["wind"]:
            stem = Path(item["model"]).stem
            names.update((stem + ".wind.bin", stem + ".wind.json"))
        if "card" in item:
            names.add(item["card"]["image"])
    for tile in chunks["tiles"]:
        names.add(tile["instances"])
        names.add(tile["collision"]["file"])
        names.update(lod["file"] for lod in tile["lod"])
    result = {name: GAME / name for name in (*RUNTIME, *SHARED, "LICENSE")}
    result.update({f"data/{name}": data / name for name in names})
    return result


def build(edit, archive=None):
    sources = [ROOT / "bench/valley" / name for name in (*RUNTIME, "walk.gd", "profile.gd", "compare.gd")]
    sources.extend(ROOT / "engine/godot" / name for name in SHARED)
    sources.append(ROOT / "LICENSE")
    check_archive(archive, [ROOT / "bench/valley.goose", BASE / "rebuild.json", *sources,
                            *(GAME / p.name for p in sources)], executable=EXE)
    EXE.parent.mkdir(parents=True, exist_ok=True)
    data = GAME / "data"
    data.mkdir(parents=True, exist_ok=True)
    run("scripts/build", "bench/valley.goose", EXE)
    with tempfile.TemporaryDirectory(dir=BASE) as root:
        first, repeat, edited = (Path(root) / name for name in ("first", "repeat", "edit"))
        for path in (first, repeat, edited):
            run(EXE, "--allow-files", ".", "--allow-fork", "--", path,
                *(["edit"] if path == edited else []))
        active = edited if edit else first
        check_archive(archive, (data / p.name for p in active.iterdir()))
        compare(first, repeat, edited)
        run("node", ENGINE / "validate.cjs", VALIDATOR, *sorted(active.glob("*.glb")))
        written = [p.name for p in sorted(active.iterdir()) if p.name != "chunks.json"
                   and publish(p, data / p.name)]
        if publish(active / "chunks.json", data / "chunks.json"):
            written.append("chunks.json")
        print(f"Published {len(written)} changed assets to {data}", ", ".join(written))
    for source in sources:
        publish(source, GAME / source.name)
    run(GODOT, "--headless", "--fixed-fps", "60", "--path", GAME, "--quit-after", "12")
    run(GODOT, "--headless", "--fixed-fps", "60", "--path", GAME, "--script", "res://walk.gd")
    if archive:
        write_project(archive, game_files(data))


def profile(frames):
    FRAMES.mkdir(parents=True, exist_ok=True)
    for view in ("near", "far"):
        settings = []
        for mode in ("full", "stream"):
            # Isolate caches and memory high-water marks between variants.
            run(GODOT, "--audio-driver", "Dummy", "--path", GAME, "--script", "res://profile.gd",
                "--", mode, view, str(frames), FRAMES, timeout=300)
            stats = document(FRAMES / f"{view}-{mode}.json")
            settings.append((stats["eye"], stats["aim"], stats["fov"], stats["resolution"]))
            assert len(stats["frame_ms"]) == frames and not stats["missing"]
            assert (stats["cards"] > 0) == (mode == "stream")
            print("%s %s %.2f MiB peak, %.2f ms median" %
                  (view, mode, stats["peak_bytes"] / 2**20, statistics.median(stats["frame_ms"])))
        assert settings[0] == settings[1]
    run(GODOT, "--headless", "--path", GAME, "--script", "res://compare.gd", "--", FRAMES)
    differences = document(FRAMES / "differences.json")
    for key, values in differences.items():
        assert 0 < values["changed_ratio"] < 1
        print(key, values)
    print("Comparison", FRAMES / "valley.jpg")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--edit", action="store_true", help="publish the local trail edit")
    parser.add_argument("--render", action="store_true", help="measure matching frames with a display")
    parser.add_argument("--frames", type=int, default=12, help="timed frames per view after six warmups")
    parser.add_argument("--zip", type=Path, metavar="PATH", help="write the playable Godot source project")
    options = parser.parse_args()
    if options.frames < 1:
        parser.error("--frames must be positive")
    build(options.edit, options.zip)
    if options.render:
        profile(options.frames)
    print("Play with", play_command(GAME))
