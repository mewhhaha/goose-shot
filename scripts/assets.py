"""Incremental, per-asset publication for compiled Goose films."""
import argparse
from contextlib import ExitStack
from dataclasses import dataclass
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path("build/.shot-assets")
BUILD = ROOT / "scripts/build"
KINDS = {"model": "--export", "animation": "--export-animation", "still": "--still", "atlas": "--atlas"}
FLAGS = {"fit", "transparent", "exact", "draft", "preview"}
OPTIONS = FLAGS | set("""
    at range size crop spp bounces jobs seed pass depth-range ortho aperture shutter temporal
    exposure denoise denoise-range denoise-passes curve clip clip-name columns padding extrude
    pivot atlas-limit env-rotation env-strength shade-block
""".split())


def require(test, message):
    if not test:
        raise ValueError(message)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate key {key}")
        result[key] = value
    return result


def fields(obj, keys, what):
    require(isinstance(obj, dict), f"{what} must be an object")
    extra = obj.keys() - set(keys.split())
    require(not extra, f"unknown {what} fields {sorted(extra)}")


def label(value, what):
    require(isinstance(value, str) and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]{0,95}", value),
            f"invalid {what} {value!r}")
    return value


def local(value):
    """Film file grants are relative to the manifest directory."""
    require(isinstance(value, str) and value and not Path(value).is_absolute() and ".." not in Path(value).parts,
            f"expected a project-relative path, got {value!r}")
    path = Path(value)
    resolved = path.resolve()
    require(path.parts and resolved.is_relative_to(Path.cwd()) and not resolved.is_relative_to(CACHE.resolve()),
            f"path outside the project or reserved for receipts: {value}")
    return path


def arguments(options):
    require(isinstance(options, dict), "options must be an object")
    args = []
    for key, value in sorted(options.items()):
        require(key in OPTIONS, f"unsupported film option {key}")
        if key in FLAGS:
            require(type(value) is bool, f"{key} must be a boolean")
            if value:
                args.append("--"+key)
        else:
            require(type(value) in (str, int, float) and str(value) and not str(value).startswith("--"),
                    f"invalid value for option {key}")
            args.extend(["--"+key, str(value)])
    return args


def external(path):
    """Follow local buffer and image URIs, including external images in GLBs."""
    if path.suffix.lower() not in (".gltf", ".glb"):
        return set()
    if path.suffix.lower() == ".glb":
        with path.open("rb") as stream:
            header = stream.read(20)
            require(len(header) == 20 and header[:4] == b"glTF" and header[16:] == b"JSON", f"bad GLB {path}")
            size, = struct.unpack_from("<I", header, 12)
            require(size <= path.stat().st_size-20, f"invalid GLB JSON size in {path}")
            doc = json.loads(stream.read(size))
    else:
        doc = json.loads(path.read_bytes())
    require(isinstance(doc, dict), f"expected glTF object in {path}")
    paths = set()
    for key in ("buffers", "images"):
        records = doc.get(key, [])
        require(isinstance(records, list), f"invalid glTF {key} in {path}")
        for item in records:
            require(isinstance(item, dict), f"invalid glTF {key} record")
            uri = item.get("uri")
            if uri is None:
                continue
            require(isinstance(uri, str), f"invalid URI in {path}")
            if uri.startswith("data:"):
                continue
            name = unquote(uri, errors="strict")
            require(not re.search(r"[:?#\\\x00-\x1f]", name) and not name.startswith("/") and
                    all(p and p != ".." for p in name.split("/")), f"unsupported glTF URI {uri}")
            paths.add(local(str(path.parent / name)))
    return paths


@dataclass
class Asset:
    name: str
    film: Path
    inputs: set
    outputs: list
    common: list
    target: dict
    custom: bool


def parse_asset(item, targets):
    fields(item, "id film target params options input environment inputs maps outputs reader_options require_input", "asset")
    name = label(item.get("id"), "asset id")
    film = item.get("film")
    require(isinstance(film, str) and film.endswith(".goose"), f"{name} needs a .goose film")
    film = Path(os.path.abspath(film))
    target_name = item.get("target")
    require(target_name is None or isinstance(target_name, str) and target_name in targets,
            f"{name} has unknown target {target_name}")
    target = targets.get(target_name, {})
    files = item.get("inputs", [])
    require(isinstance(files, list), "inputs must be a list")
    inputs = {local(value) for value in files}
    if target:
        inputs.add(local(target["budgets"]))
    args = []
    for key in ("input", "environment"):
        if key in item:
            path = local(item[key])
            inputs.add(path)
            args.extend(["--"+key, str(path)])
    custom = "input" in item and Path(item["input"]).suffix.lower() not in (".gltf", ".glb", ".obj")
    reader_options = item.get("reader_options", {})
    features = item.get("require_input", [])
    require(isinstance(reader_options, dict) and isinstance(features, list), "invalid reader settings")
    require(custom or not (reader_options or features), "reader settings need a custom input")
    for key, value in sorted(reader_options.items()):
        require(isinstance(value, str) and value, f"invalid reader option {key}")
        args.extend(["--reader-option", f"{label(key, 'reader option')}={value}"])
    for feature in features:
        args.extend(["--require-input", label(feature, "input feature")])
    maps = item.get("maps", {})
    require(isinstance(maps, dict), "maps must be an object")
    for slot, path in sorted(maps.items()):
        require(re.fullmatch(r"[0-9]+(\.[a-z-]+)?", slot), f"invalid map slot {slot}")
        inputs.add(local(path))
        args.extend(["--map", f"{slot}={path}"])
    params = item.get("params", {})
    require(isinstance(params, dict), "params must be an object")
    for key, value in sorted(params.items()):
        require(type(value) in (float, int) and math.isfinite(value), f"invalid parameter {key}")
        args.extend(["--set", f"{label(key,'parameter')}={value}"])
    outputs = item.get("outputs")
    require(isinstance(outputs, list) and outputs, f"{name} needs at least one output")
    jobs = []
    for output in outputs:
        fields(output, "kind path options report level", "output")
        kind = output.get("kind")
        require(isinstance(kind, str) and kind in KINDS, f"unsupported output kind {kind}")
        path = local(output.get("path"))
        files = [path]
        valid = {"model": (".gltf", ".glb", ".obj"), "animation": (".glb", ".gltf"),
                 "atlas": (".png",), "still": (".png", ".ppm", ".pfm", ".exr")}
        require(path.suffix.lower() in valid[kind], f"invalid {kind} destination {path}")
        if kind == "atlas":
            files.append(path.with_suffix(".json"))
        if "report" in output:
            report = local(output["report"])
            require(kind in ("model", "animation") and path.suffix.lower() != ".obj" and report.suffix == ".json", "reports require a glTF output")
            files.append(report)
        elif (kind in ("model", "animation") and target) or "level" in output:
            raise ValueError(f"{name} needs an asset report to check a profile or LOD")
        options = item.get("options", {})
        override = output.get("options", {})
        require(isinstance(options, dict) and isinstance(override, dict), "expected option objects")
        flags = arguments({**options, **override})
        if "level" in output:
            flags.extend(["--lod", label(output["level"], "level")])
        jobs.append((kind, files, flags))
    return Asset(name, film, inputs, jobs, args, target, custom)


def plan(file):
    doc = json.loads(file.read_bytes(), object_pairs_hook=unique)
    fields(doc, "version targets assets", "manifest")
    require(type(doc.get("version")) is int and doc["version"] == 1, "expected asset manifest version 1")
    targets = doc.get("targets", {})
    require(isinstance(targets, dict), "targets must be an object")
    for name, target in targets.items():
        label(name, "target")
        fields(target, "budgets profile strict", "target")
        local(target.get("budgets"))
        label(target.get("profile"), "profile")
        require(type(target.get("strict", True)) is bool, "strict must be boolean")
    require(isinstance(doc.get("assets"), list) and doc["assets"], "empty asset list")
    assets = [parse_asset(item, targets) for item in doc["assets"]]
    require(len({a.name for a in assets}) == len(assets), "duplicate asset id")
    destinations = set()
    protected = {file.resolve()}
    for asset in assets:
        protected.add(asset.film.resolve())
        protected.update(p.resolve() for p in asset.inputs)
        for _, files, _ in asset.outputs:
            for path in files:
                require(not path.is_symlink() and (not path.exists() or path.is_file()),
                        f"expected an output file at {path}")
                require(path.resolve() not in destinations, f"duplicate destination {path}")
                destinations.add(path.resolve())
    for path in destinations:
        require(path not in protected and not destinations.intersection(path.parents),
                f"output overlaps an input or another output directory: {path}")
    return assets, destinations


def encode(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_hash(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024*1024), b""):
            h.update(block)
    return h.hexdigest()


def snapshot(files):
    return {str(path): file_hash(path) for path in sorted(files)}


def read_cache(path):
    try:
        data = json.loads(path.read_bytes())
        if isinstance(data, dict):
            return data
    except (OSError, ValueError):
        pass
    return {}


def run(args, env=None):
    cmd = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env,
                         text=True, errors="replace")
    if cmd.returncode:
        raise ValueError((cmd.stderr or cmd.stdout).strip() or f"exit status {cmd.returncode}")
    if cmd.stderr:
        print(cmd.stderr, end="", file=sys.stderr)
    return cmd.stdout


def tools():
    """Fingerprint actual executables, including overrides and local builds."""
    env = os.environ.copy()
    search = os.pathsep.join([str(ROOT/".tools/goose-to-wasm-v2026.6-35/bin"),
                              str(ROOT/".tools/wtime-v0.18.59"), env["PATH"]])
    for key, name in (("GOOSEW", "goosew"), ("WTIME_AOT_BIN", "wtime-aot")):
        path = shutil.which(env.get(key, name), path=search)
        require(path, f"install {name} with ./goose-shot setup")
        env[key] = str(Path(path).absolute())
    identity = {key: env.get(key) for key in ("SHOT_DEBUG", "SHOT_CPU", "GOOSE_PATH", "GOOSE_HOME",
                                                "GOOSE_STDLIB", "HOME", "GOOSEW", "WTIME_AOT_BIN")}
    identity["files"] = snapshot([BUILD, Path(env["GOOSEW"]), Path(env["WTIME_AOT_BIN"])])
    return env, digest(encode(identity))


def source_hash(path, observed):
    if observed is None:
        return file_hash(path)
    # A film may be saved while wtime is compiling the previous version.
    # Never label that binary with a receipt for the newer source. In
    # --wasm-deps, goosew encodes each invalid UTF-8 byte in an embedded
    # binary as the Unicode code point with the same numeric value.
    data = path.read_bytes()
    text = data.decode("utf-8", "surrogateescape")
    if text != observed:
        text = text.translate({0xdc00 + i: i for i in range(128, 256)})
    require(text == observed, f"source changed during compilation: {path}")
    return digest(data)


def source_state(sources):
    # A new source or .build file can change module resolution before
    # a previously observed import changes. Also catch symlink retargets.
    directories = {Path(p).parent for p in sources}
    state = {"sources": sources, "listing": {}, "links": {}}
    for path in sources:
        resolved = str(Path(path).resolve())
        if resolved != str(path):
            state["links"][str(path)] = resolved
    for directory in directories:
        names = sorted(p.name for p in directory.iterdir() if p.suffix == ".goose" or p.name.endswith(".build"))
        state["listing"][str(directory)] = names
    return state


def compile_film(film, toolchain, clean):
    env, version = toolchain
    folder = CACHE / "films" / digest(os.fsencode(film))
    folder.mkdir(parents=True, exist_ok=True)
    exe = folder / "film"
    wasm = folder / "film.wasm"
    receipt = folder / "sources.json"
    old = read_cache(receipt)
    # The compiler lists transitive .goose sources and embedded binaries.
    # Check contents, including when a file has the old size and timestamp.
    if not clean and version == old.get("tools") and os.access(exe, os.X_OK) and wasm.is_file():
        try:
            state = old.get("inputs", {})
            if (isinstance(state, dict) and isinstance(state.get("sources"), dict)
                    and str(film) in state["sources"] and source_state(snapshot(state["sources"])) == state
                    and snapshot([exe, wasm]) == old.get("compiled")):
                return exe, digest(encode(old))
        except OSError:
            pass
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        deps = Path(tmp)/"inputs.json"
        run([BUILD, film, exe], {**env, "SHOT_DEPS_FILE": str(deps)})
        sources = {film: None}
        for entry in json.loads(deps.read_bytes()):
            if entry.get("path") and entry.get("exists", True) and entry.get("kind") != "probe":
                sources[Path(entry["path"]).absolute()] = entry.get("text")
        hashes = {str(p): source_hash(p, text) for p, text in sources.items()}
        data = {"tools": version, "inputs": source_state(hashes), "compiled": snapshot([exe, wasm])}
        deps.write_bytes(encode(data))
        deps.replace(receipt)
        return exe, digest(encode(data))


def publish(staged):
    """Keep the original files until every replacement has succeeded."""
    prior = {}
    try:
        for index, (dest, source) in enumerate(staged.items()):
            backup = None
            if dest.exists():
                backup = source.parent / f".previous-{index}"
                os.link(dest, backup)
            source.replace(dest)
            prior[dest] = backup
    except BaseException:
        for dest, backup in reversed(prior.items()):
            if backup is not None:
                backup.replace(dest)
            else:
                dest.unlink()
        raise


def build_asset(asset, exe, program, inputs, record, clean, destinations):
    files = [p for _, paths, _ in asset.outputs for p in paths]
    commands = [(kind, list(map(str, paths)), flags) for kind, paths, flags in asset.outputs]
    before = snapshot(inputs)
    key = digest(encode([file_hash(__file__), asset.name, program, before, asset.common, asset.target, commands]))
    old = read_cache(record)
    if not clean and old.get("key") == key and all(p.is_file() for p in files):
        extra = old.get("reader_inputs", {})
        if isinstance(extra, dict) and snapshot(files) == old.get("outputs"):
            # A changed source may remove a previous dependency, so a
            # missing file invalidates the receipt and lets the reader run.
            if all(local(p).is_file() for p in extra) and snapshot(extra) == extra:
                return "skipped"
    reader_inputs = set()
    with ExitStack() as stack:
        folders = {}
        staged = {}
        for dest in files + [record]:
            if dest.parent not in folders:
                dest.parent.mkdir(parents=True, exist_ok=True)
                name = stack.enter_context(tempfile.TemporaryDirectory(prefix=".goose-", dir=dest.parent))
                folders[dest.parent] = Path(os.path.relpath(name))
            staged[dest] = folders[dest.parent] / dest.name
        for kind, paths, flags in asset.outputs:
            command = [exe, "--allow-files", ".", "--allow-fork", "--", "--quiet",
                       *asset.common, *flags, KINDS[kind], staged[paths[0]]]
            if kind in ("model", "animation") and len(paths) == 2:
                command.extend(["--asset-report", staged[paths[1]]])
                if asset.target:
                    command.extend(["--budgets", asset.target["budgets"], "--profile", asset.target["profile"]])
                    if asset.target.get("strict", True):
                        command.append("--budget-strict")
            if asset.custom:
                doc = json.loads(run([*command, "--input-deps"]))
                require(isinstance(doc, dict) and doc.get("version") == 1 and isinstance(doc.get("files"), list),
                        "invalid input reader dependency record")
                for name in doc["files"]:
                    path = local(name)
                    require(path.resolve() not in destinations, f"output shadows reader input {name}")
                    reader_inputs.add(path)
            else:
                run(command)
        require(before == snapshot(inputs), f"inputs changed during {asset.name}")
        outputs = {str(path): file_hash(staged[path]) for path in files}
        staged[record].write_bytes(encode({"key": key, "outputs": outputs, "reader_inputs": snapshot(reader_inputs)}))
        publish(staged)
    return "built"


def build(file, clean, results):
    os.chdir(file.parent)
    assets, destinations = plan(file)
    dependencies = {}
    errors = results["errors"]
    for asset in assets:
        paths = set(asset.inputs)
        try:
            for src in asset.inputs:
                paths.update(external(src))
        except (OSError, ValueError) as error:
            errors[asset.name] = str(error)
        for src in paths:
            require(src.resolve() not in destinations, f"output shadows input {src}")
        dependencies[asset.name] = paths

    toolchain = tools()
    programs = {}
    records = CACHE / "assets" / digest(os.fsencode(file))
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "build.lock").open("a") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        for asset in assets:
            if asset.name not in errors:
                try:
                    if asset.film not in programs:
                        programs[asset.film] = compile_film(asset.film, toolchain, clean)
                    exe, program = programs[asset.film]
                    outcome = build_asset(asset, exe, program, dependencies[asset.name],
                                          records / (asset.name+".json"), clean, destinations)
                    results[outcome].append(asset.name)
                except (OSError, ValueError) as error:
                    errors[asset.name] = str(error)
            if asset.name in errors:
                results["failed"].append(asset.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--clean", action="store_true", help="ignore receipts and regenerate all assets")
    options = parser.parse_args()
    results = {"version": 1, "built": [], "skipped": [], "failed": [], "errors": {}}
    try:
        build(options.manifest.resolve(), options.clean, results)
    except (OSError, ValueError, OverflowError, RuntimeError) as error:
        results["errors"]["manifest"] = str(error)
    print(json.dumps(results))
    return 2 if results["errors"] else 0


if __name__ == "__main__":
    sys.exit(main())
