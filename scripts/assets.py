"""Incremental, per-asset publication for compiled Goose films."""
import argparse
from contextlib import ExitStack, contextmanager, nullcontext
from dataclasses import dataclass
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import unquote

if __name__ == "__main__":
    # A cold --plan must also work in a read-only checkout.
    sys.dont_write_bytecode = True
import asset_bundle
from asset_graph import Graph
from asset_files import KINDS, SIDECARS, file_hash, gltf_document, require, shader_suffixes, unique

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path("build/.shot-assets")
BUILD = ROOT / "scripts/build"
HOST = ROOT / "engine/host.py"
IMAGE_KINDS = {"still", "atlas"}
GPU_FILES = (
    "engine/host.py",
    "engine/webgpu/device.py",
    "engine/webgpu/preview.wgsl",
    "engine/opengl/device.py",
    "engine/opengl/preview.vert",
    "engine/opengl/preview.frag",
)
FLAGS = {"fit", "transparent", "exact", "draft", "preview", "filter-gloss",
         "input-lights", "export-camera", "export-lights"}
OPTIONS = FLAGS | set("""
    at range size crop spp bounces jobs seed pass depth-range ortho aperture shutter temporal
    exposure denoise denoise-range denoise-passes curve clip clip-name columns padding extrude
    pivot atlas-limit env-rotation env-strength shade-block layers matte-pairs variant input-camera
    vat-instance vat-substeps vat-limit vat-mib animation-substeps animate-material
""".split())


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
        elif key == "animate-material":
            tracks = value if isinstance(value, list) else [value]
            require(tracks and all(isinstance(track, str) and re.fullmatch(
                r"[0-9]+\.(emission|base-color)", track) for track in tracks), "invalid material tracks")
            for track in tracks:
                args.extend(["--animate-material", track])
        else:
            require(type(value) in (str, int, float) and str(value) and not str(value).startswith("--"),
                    f"invalid value for option {key}")
            args.extend(["--"+key, str(value)])
    return args


def external(path):
    """Follow local buffer and image URIs, including external images in GLBs."""
    if path.suffix.lower() not in (".gltf", ".glb"):
        return set()
    doc = gltf_document(path)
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
    depends_on: list


class OutputError(ValueError):
    def __init__(self, name, index, path, flags, error):
        self.detail = {"asset":name, "output_index":index, "path":path, "arguments":flags,
                       "message":str(error)}
        args = " ".join(flags)
        super().__init__(f"{name} outputs[{index}] {path} {args}: {error}")


@contextmanager
def output_context(name, index, path, flags):
    try:
        yield
    except (ValueError, OSError) as error:
        raise OutputError(name, index, path, flags, error) from error


def parse_asset(item, targets):
    fields(item, "id film target params options input environment inputs maps outputs reader_options require_input depends_on", "asset")
    name = label(item.get("id"), "asset id")
    deps = item.get("depends_on", [])
    require(isinstance(deps, list), f"{name} depends_on must be an array of asset IDs")
    deps = [label(dep, f"{name} dependency") for dep in deps]
    require(len(deps) == len(set(deps)), f"{name} has duplicate dependencies")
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
    for i, output in enumerate(outputs):
        name_hint = output.get("path") if isinstance(output, dict) else None
        with output_context(name, i, name_hint, []):
            fields(output, "kind path options report level", "output")
            kind = output.get("kind")
            require(isinstance(kind, str) and kind in KINDS, f"unsupported output kind {kind}")
            path = local(output.get("path"))
            files = [path]
            suffix = path.suffix if kind in ("decals", "godot") else path.suffix.lower()
            require(suffix in KINDS[kind][1], f"invalid {kind} destination {path}")
            if kind in SIDECARS:
                files.append(local(str(path.with_suffix(SIDECARS[kind]))))
            if kind in ("decals", "godot"):
                require(not target, f"{kind} bundles do not support budget profiles")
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
    return Asset(name, film, inputs, jobs, args, target, custom, deps)


def plan(file, contents, only=None):
    doc = json.loads(contents, object_pairs_hook=unique)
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
    assets = []
    for i, item in enumerate(doc["assets"]):
        try:
            assets.append(parse_asset(item, targets))
        except OutputError:
            raise
        except ValueError as error:
            name = item.get("id") if isinstance(item, dict) else None
            raise ValueError(f"assets[{i}] {name}: {error}") from error
    return Graph(file, assets, only)


def encode(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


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


def run(args, env=None, observe=None):
    cmd = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env,
                         text=True, errors="replace")
    if observe and (not cmd.returncode or cmd.stdout.strip()):
        # A reader can report dependencies before a later export fails.
        observe(cmd.stdout)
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


def compiler_sources(film, deps):
    sources = {film: None}
    for entry in json.loads(deps.read_bytes()):
        if entry.get("path") and entry.get("exists", True) and entry.get("kind") != "probe":
            sources[Path(entry["path"]).absolute()] = entry.get("text")
    return sources


def inspect_film(film, version, clean):
    """Read the compiler receipt without launching tools or touching the cache."""
    folder = CACHE / "films" / digest(os.fsencode(film))
    exe = folder / "film"
    wasm = folder / "film.wasm"
    old = read_cache(folder / "sources.json")
    state = old.get("inputs", {})
    prior = state.get("sources") if isinstance(state, dict) else None

    def stale(reason, path=None):
        return exe, prior, None, reason, path

    if clean:
        return stale("clean")
    if version is None:
        return stale("toolchain_unavailable")
    if not isinstance(prior, dict) or str(film) not in prior:
        return stale("film_not_cached", film)
    if version != old.get("tools"):
        return stale("toolchain_changed")
    if not os.access(exe, os.X_OK) or not wasm.is_file():
        return stale("compiled_film_missing")
    try:
        # Content, including embedded binaries, wins over file timestamps.
        current = snapshot(prior)
        for path, value in current.items():
            if prior[path] != value:
                return stale("source_changed", path)
        if source_state(current) != state:
            return stale("module_listing_changed")
        if snapshot([exe, wasm]) != old.get("compiled"):
            return stale("compiled_film_changed")
    except OSError as error:
        return stale("compiler_input_unreadable", error.filename)
    return exe, prior, digest(encode(old)), "cached", None


def compile_film(film, toolchain, clean, protect):
    env, version = toolchain
    exe, prior, program, _, _ = inspect_film(film, version, clean)
    if program is not None:
        protect(prior)
        return exe, program
    folder = exe.parent
    folder.mkdir(parents=True, exist_ok=True)
    wasm = folder / "film.wasm"
    receipt = folder / "sources.json"
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        deps = Path(tmp)/"inputs.json"
        sources = None
        try:
            run([BUILD, film, exe], {**env, "SHOT_DEPS_FILE": str(deps)})
            sources = compiler_sources(film, deps)
            protect(sources)
            hashes = {str(p): source_hash(p, text) for p, text in sources.items()}
            data = {"tools": version, "inputs": source_state(hashes), "compiled": snapshot([exe, wasm])}
            deps.write_bytes(encode(data))
            deps.replace(receipt)
            return exe, digest(encode(data))
        except (OSError, ValueError):
            # A syntax error may prevent a new dependency report entirely.
            if isinstance(prior, dict):
                protect(prior)
            # goosew can finish collecting dependencies before wtime fails.
            if sources is None and deps.is_file():
                protect(compiler_sources(film, deps))
            raise


def publish(staged, reader_inputs=None, *, no_overwrite=False):
    """Keep the original files until every replacement has succeeded."""
    def check_inputs():
        for path, expected in (reader_inputs or {}).items():
            require(file_hash(path) == expected, f"reader input changed during publication: {path}")

    check_inputs()
    if not staged:
        return
    prior = {}
    try:
        for index, (dest, source) in enumerate(staged.items()):
            if no_overwrite and not dest.is_relative_to(CACHE):
                # Another writer can create an output after the client's
                # plan. Publish new files atomically, including shader files
                # that only become known after rendering the selected pose.
                try:
                    os.link(source, dest)
                except FileExistsError:
                    raise ValueError(f"output already exists: {dest}. Review the plan before rebuilding.") from None
                prior[dest] = None
                continue
            backup = None
            if dest.exists():
                backup = source.parent / f".previous-{index}"
                os.link(dest, backup)
            source.replace(dest)
            prior[dest] = backup
        # A later reader can hold this group in staging. Recheck while
        # the previous receipt and every file can still be rolled back.
        check_inputs()
    except BaseException:
        for dest, backup in reversed(prior.items()):
            if backup is not None:
                backup.replace(dest)
            else:
                dest.unlink()
        raise


def shader_files(asset, staged=None):
    """Discover the extra files of each bundle from its actual bindings."""
    files = {}
    for kind, paths, _ in asset.outputs:
        if kind != "godot":
            continue
        model, metadata = paths
        table = metadata if staged is None else staged[metadata]
        for suffix in shader_suffixes(table):
            path = model.with_suffix(suffix)
            require(not path.is_symlink() and (not path.exists() or path.is_file()),
                    f"expected a shader file at {path}")
            files[path] = table.parent / path.name
    return files


def reader_paths(names, reserved):
    paths = {local(name) for name in names}
    for path in paths:
        if reserved(path.resolve()):
            # The conflict affects the whole manifest, including assets
            # listed before this one. Stop before publishing any group.
            raise RuntimeError(f"output shadows reader input {path}")
    return paths


def gpu_python():
    """Resolve the GPU host Python before chdir without dereferencing venv symlinks."""
    explicit = os.environ.get("SHOT_GPU_PYTHON")
    if explicit:
        found = shutil.which(explicit)
        return os.path.abspath(found) if found else None
    bundled = ROOT / "build/wgpu-env/bin/python"
    if bundled.is_file() and os.access(bundled, os.X_OK):
        return str(bundled)
    return sys.executable


def gpu_eligible(asset, kind, flags):
    return kind in IMAGE_KINDS and not asset.custom and "--layers" not in flags


def gpu_revision():
    return {rel: file_hash(ROOT / rel) for rel in GPU_FILES if (ROOT / rel).is_file()}


def render_key(asset, renderer):
    if not any(kind in IMAGE_KINDS for kind, _, _ in asset.outputs):
        return None
    key = {"mode": renderer}
    if renderer != "cpu" and any(gpu_eligible(asset, kind, flags) for kind, _, flags in asset.outputs):
        key["gpu"] = gpu_revision()
    return key


def film_command(exe, asset, kind, flags, renderer, gpu_py):
    native = [exe, "--allow-files", ".", "--allow-fork", "--"]
    if kind not in IMAGE_KINDS or renderer == "cpu":
        return native
    if not gpu_eligible(asset, kind, flags):
        reason = "multilayer --layers"
        if asset.custom:
            reason = "custom reader --input-deps"
        require(renderer != "gpu", f"{kind} output with {reason} cannot use --gpu")
        return native
    if not gpu_py or not HOST.is_file():
        require(renderer != "gpu", "GPU rendering requires Python 3 and engine/host.py. Run ./goose-shot gpu --setup.")
        return native
    command = [gpu_py, HOST, exe, "--film-settings"]
    if renderer == "gpu":
        command.append("--gpu")
    return command


def asset_key(asset, program, before, renderer="auto"):
    commands = [(kind, list(map(str, paths)), flags) for kind, paths, flags in asset.outputs]
    builder = [file_hash(ROOT/"scripts"/name) for name in ("assets.py", "asset_files.py", "asset_graph.py")]
    return digest(encode([builder, asset.name, program, before, asset.common,
                          asset.target, commands, asset.depends_on, render_key(asset, renderer)]))


def cache_reason(asset, files, key, program, before, old, reserved):
    """Use exactly the same hit criteria for inspection and publication."""
    if not old:
        return "no_receipt", None
    if old.get("key") != key:
        if old.get("program") != program:
            return "program_changed", None
        previous = old.get("inputs", {})
        for path, value in before.items():
            if not isinstance(previous, dict) or previous.get(path) != value:
                return "input_changed", path
        return "settings_changed", None
    extra = old.get("reader_inputs")
    expected = old.get("outputs")
    if not isinstance(extra, dict) or not isinstance(expected, dict):
        return "invalid_receipt", None
    # Check static bindings before trusting them to identify dynamic files.
    def check(paths):
        for path in paths:
            if not path.is_file():
                return "output_missing", path
            if file_hash(path) != expected.get(str(path)):
                return "output_changed", path
        return None

    reason = check(files)
    if reason:
        return reason
    dynamic = shader_files(asset)
    reason = check(dynamic)
    if reason:
        return reason
    if set(expected) != {str(p) for p in [*files, *dynamic]}:
        return "invalid_receipt", None
    for name in extra:
        if not local(name).is_file() or file_hash(name) != extra[name]:
            return "reader_input_changed", name
    reader_paths(extra, reserved)
    return "cached", None


@contextmanager
def stage_asset(asset, exe, program, inputs, record, clean, reserved, renderer="auto", gpu_py=None):
    files = [p for _, paths, _ in asset.outputs for p in paths]
    before = snapshot(inputs)
    key = asset_key(asset, program, before, renderer)
    old = read_cache(record)
    if not clean and cache_reason(asset, files, key, program, before, old, reserved)[0] == "cached":
        yield None, ({**before, **old["reader_inputs"]} if asset.custom else None)
        return
    reader_inputs = {}
    replay = False

    def observe(output):
        nonlocal replay
        doc = json.loads(output)
        require(isinstance(doc, dict) and doc.get("version") == 1 and isinstance(doc.get("files"), list),
                "invalid input reader dependency record")
        names = doc["files"]
        reader_paths(names, reserved)
        observations = doc.get("observed", [None]*len(names))
        require(isinstance(observations, list) and len(observations) == len(names),
                "invalid input reader observations")
        for raw, observed in zip(names, observations):
            path = str(local(raw))
            actual = file_hash(path, observed)
            prior = reader_inputs.get(path, before.get(path))
            require(prior is None or prior == actual, f"reader input changed during export: {path}")
            if observed is None and prior is None:
                # A path-only callback cannot prove what it read. Treat
                # this output as discovery and rerun against a known hash.
                replay = True
            reader_inputs[path] = actual

    with ExitStack() as stack:
        folders = {}
        staged = {}
        for dest in files + [record]:
            if dest.parent not in folders:
                dest.parent.mkdir(parents=True, exist_ok=True)
                name = stack.enter_context(tempfile.TemporaryDirectory(prefix=".goose-", dir=dest.parent))
                folders[dest.parent] = Path(os.path.relpath(name))
            staged[dest] = folders[dest.parent] / dest.name
        for i, (kind, paths, flags) in enumerate(asset.outputs):
            with output_context(asset.name, i, str(paths[0]), [*asset.common, *flags]):
                command = film_command(exe, asset, kind, flags, renderer, gpu_py)
                command.extend(["--quiet", *asset.common, *flags, KINDS[kind][0], staged[paths[0]]])
                if kind in ("model", "animation") and len(paths) == 2:
                    command.extend(["--asset-report", staged[paths[1]]])
                    if asset.target:
                        command.extend(["--budgets", asset.target["budgets"], "--profile", asset.target["profile"]])
                        if asset.target.get("strict", True):
                            command.append("--budget-strict")
                if asset.custom:
                    replay = False
                    run([*command, "--input-deps"], observe=observe)
                    if replay:
                        replay = False
                        run([*command, "--input-deps"], observe=observe)
                        require(not replay, "reader discovered new inputs during replay")
                else:
                    run(command)
        require(before == snapshot(inputs), f"inputs changed during {asset.name}")
        receipt = staged.pop(record)
        staged.update(shader_files(asset, staged))
        outputs = {str(path): file_hash(source) for path, source in staged.items()}
        staged[record] = receipt
        receipt.write_bytes(encode({"key": key, "program": program, "inputs": before,
                                    "outputs": outputs, "reader_inputs": reader_inputs}))
        yield staged, ({**before, **reader_inputs} if asset.custom else None)


def failure(results, name, error):
    results["errors"][name] = str(error)
    if isinstance(error, OutputError):
        results.setdefault("diagnostics", []).append(error.detail)


def dependencies(graph, results):
    """Check all declared paths, including those outside a requested subset."""
    paths = {}
    selected = {a.name for a in graph.selected}
    for asset in graph.assets:
        generated = graph.generated[asset.name]
        current = paths[asset.name] = set(asset.inputs)
        try:
            # Generated GLBs and glTFs are self-contained. In particular,
            # don't parse an old or damaged product before its owner runs.
            for src in sorted(asset.inputs - generated):
                current.update(external(src))
            for src in sorted(current - generated):
                require(src.is_file(), f"missing input {src}")
            require(asset.film.is_file(), f"missing film {asset.film}")
        except (OSError, ValueError) as error:
            if asset.name in selected:
                failure(results, asset.name, error)
        for src in current - generated:
            require(not graph.reserved(src.resolve()), f"{asset.name}: output shadows input {src}")
    return paths


def protect_sources(graph, sources):
    if isinstance(sources, dict):
        for source in sources:
            if graph.reserved(Path(source).resolve()):
                raise RuntimeError(f"output shadows compiler input {source}")


def protect_unselected(graph, records):
    # Protect all known sources. Unselected films and readers must not
    # run just to rediscover their dependencies.
    selected = {a.name for a in graph.selected}
    for asset in graph.assets:
        if asset.name not in selected:
            folder = CACHE / "films" / digest(os.fsencode(asset.film))
            inputs = read_cache(folder / "sources.json").get("inputs")
            if isinstance(inputs, dict):
                protect_sources(graph, inputs.get("sources"))
            extra = read_cache(records / (asset.name+".json")).get("reader_inputs")
            if isinstance(extra, dict):
                reader_paths(extra, graph.reserved)


def blocked(asset, results):
    failed = [name for name in asset.depends_on if name in results["errors"]]
    if failed:
        results.setdefault("blocked", {})[asset.name] = failed
        failure(results, asset.name, "blocked by " + ", ".join(failed))
    return bool(failed)


def inspect_plan(graph, clean, results, paths, records, version, renderer="auto"):
    """Use prior discovery data only. No compiler, reader or exporter runs."""
    rows = results["plan"] = []
    actions = {}
    films = {}
    for asset in graph.selected:
        name = asset.name
        files = [p for _, outputs, _ in asset.outputs for p in outputs]
        old = read_cache(records / (name+".json"))
        if asset.film not in films:
            films[asset.film] = inspect_film(asset.film, version, clean)
        _, prior, program, reason, detail = films[asset.film]
        protect_sources(graph, prior)
        sources = set(prior) if isinstance(prior, dict) else set()
        sources.add(str(asset.film))
        extra = old.get("reader_inputs", {})
        inputs = set(paths[name])
        if isinstance(extra, dict):
            inputs.update(reader_paths(extra, graph.reserved))
        action = "build"
        if blocked(asset, results):
            action, reason, detail = "blocked", "prerequisite_failed", None
        elif name in results["errors"]:
            action, reason, detail = "failed", "invalid_input", None
        elif not clean and any(actions[dep] != "skip" for dep in asset.depends_on):
            # Rebuilding an upstream GLB can reproduce the same bytes.
            # Only the actual build can tell whether a downstream key changes.
            action, reason, detail = "check", "prerequisite_pending", None
        elif program:
            try:
                before = snapshot(paths[name])
                key = asset_key(asset, program, before, renderer)
                reason, detail = cache_reason(asset, files, key, program, before, old, graph.reserved)
                if reason == "cached":
                    action = "skip"
                    files.extend(shader_files(asset))
            except (OSError, ValueError) as error:
                failure(results, name, error)
                action, reason, detail = "failed", "cache_check_failed", None
        actions[name] = action
        rows.append({"id":name, "film":os.path.relpath(asset.film),
                     "sources":sorted(os.path.relpath(p) for p in sources),
                     "inputs":sorted(map(str, inputs)), "outputs":list(map(str, files)),
                     "depends_on":asset.depends_on, "generated_inputs":sorted(map(str, graph.generated[name])),
                     "action":action, "reason":reason,
                     "path":os.path.relpath(detail) if detail else None})
        if name in results["errors"]:
            results["failed"].append(name)


def discover_reader(asset, exe, reserved):
    # A generated map or environment is not yet available. Decode just
    # the source with its reader options to protect hidden inputs before
    # its prerequisites publish. The later export checks the bytes again.
    args = []
    for key, value in zip(asset.common[::2], asset.common[1::2]):
        if key in ("--input", "--reader-option", "--require-input"):
            args.extend((key, value))

    def observe(output):
        doc = json.loads(output)
        require(isinstance(doc, dict) and isinstance(doc.get("files"), list),
                "invalid input reader dependency record")
        reader_paths(doc["files"], reserved)

    with tempfile.TemporaryDirectory(dir=CACHE) as folder:
        run([exe, "--allow-files", ".", "--allow-fork", "--", "--quiet", *args,
             "--input-deps", "--export", Path(folder)/"discovery.glb"], observe=observe)


def execute(graph, clean, results, paths, records, toolchain, no_overwrite=False, renderer="auto", gpu_py=None):
    programs = {}
    errors = results["errors"]

    def prepare(asset):
        exe, program = programs[asset.film]
        return stage_asset(asset, exe, program, paths[asset.name],
                           records / (asset.name+".json"), clean, graph.reserved, renderer, gpu_py)

    def protect(sources):
        protect_sources(graph, sources)

    with ExitStack() as pending:
        failures = {}
        for film in dict.fromkeys(asset.film for asset in graph.selected):
            try:
                programs[film] = compile_film(film, toolchain, clean, protect)
            except (OSError, ValueError) as error:
                failures[film] = str(error)
        for asset in graph.selected:
            if asset.film in failures:
                errors.setdefault(asset.name, failures[asset.film])

        readers = {}
        for asset in graph.selected:
            if asset.custom and asset.name not in errors:
                try:
                    if graph.generated[asset.name]:
                        # A matching cached receipt already protects hidden inputs.
                        old = read_cache(records / (asset.name+".json"))
                        exe, program = programs[asset.film]
                        known = False
                        if not clean and old and all(p.is_file() for p in paths[asset.name]):
                            before = snapshot(paths[asset.name])
                            key = asset_key(asset, program, before, renderer)
                            files = [p for _, outputs, _ in asset.outputs for p in outputs]
                            known = cache_reason(asset, files, key, program, before, old, graph.reserved)[0] == "cached"
                        if not known:
                            discover_reader(asset, exe, graph.reserved)
                    else:
                        readers[asset.name] = pending.enter_context(prepare(asset))
                except (OSError, ValueError) as error:
                    failure(results, asset.name, error)
            if asset.custom and asset.name in errors:
                prior = read_cache(records / (asset.name+".json")).get("reader_inputs")
                if isinstance(prior, dict):
                    reader_paths(prior, graph.reserved)

        for asset in graph.selected:
            if not blocked(asset, results) and asset.name not in errors:
                try:
                    group = nullcontext(readers[asset.name]) if asset.name in readers else prepare(asset)
                    with group as (staged, inputs):
                        publish(staged, inputs, no_overwrite=no_overwrite)
                        results["skipped" if staged is None else "built"].append(asset.name)
                except (OSError, ValueError) as error:
                    failure(results, asset.name, error)
            if asset.name in errors:
                results["failed"].append(asset.name)


def build(file, clean, results, only=None, dry_run=False, package=None, expected=None,
          no_overwrite=False, renderer="auto"):
    gpu_py = None
    if not dry_run and renderer != "cpu":
        gpu_py = gpu_python()
    os.chdir(file.parent)
    contents = file.read_bytes()
    # Check and parse the same bytes. An agent may have approved an earlier
    # plan before a collaborator edited the declared outputs.
    signature = digest(contents)
    require(expected is None or expected == signature, "manifest changed, request a fresh plan")
    if dry_run:
        results["manifest_sha256"] = signature
    graph = plan(file, contents, only)
    if package is not None:
        package = asset_bundle.destination(package, graph, CACHE)
    records = CACHE / "assets" / digest(os.fsencode(file))
    lockfile = CACHE / "build.lock"
    with ExitStack() as stack:
        if not dry_run:
            CACHE.mkdir(parents=True, exist_ok=True)
        if not dry_run or lockfile.is_file():
            lock = stack.enter_context(lockfile.open("rb" if dry_run else "a"))
            fcntl.flock(lock.fileno(), fcntl.LOCK_SH if dry_run else fcntl.LOCK_EX)
        paths = dependencies(graph, results)
        protect_unselected(graph, records)
        graph.ownership(CACHE, register=not dry_run)
        if dry_run:
            try:
                version = tools()[1]
            except ValueError:
                version = None
            inspect_plan(graph, clean, results, paths, records, version, renderer)
        else:
            toolchain = tools()
            execute(graph, clean, results, paths, records, toolchain, no_overwrite, renderer, gpu_py)
            if package is not None and not results["errors"]:
                results["bundle"] = asset_bundle.package(package, graph, records, toolchain[0], shader_files)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", nargs="?", type=Path)
    parser.add_argument("--package", type=Path, metavar="DIR", help="copy successful outputs and adapters to a new directory")
    parser.add_argument("--verify", type=Path, metavar="DIR", help="check a relocated bundle without building")
    parser.add_argument("--godot", action="store_true", help="exercise the verified bundle in headless Godot")
    parser.add_argument("--expect-manifest", metavar="SHA256", help="require the manifest bytes from a previous plan")
    parser.add_argument("--no-overwrite", action="store_true", help="reuse cache hits but never replace existing outputs")
    parser.add_argument("--clean", action="store_true", help="ignore receipts and regenerate selected assets")
    parser.add_argument("--plan", "--dry-run", action="store_true", help="report dependencies and cache decisions without writing")
    parser.add_argument("--only", nargs="+", action="extend", metavar="ID", help="build selected assets and their prerequisites")
    mode = parser.add_mutually_exclusive_group()
    parser.set_defaults(renderer="auto")
    mode.add_argument("--gpu", dest="renderer", action="store_const", const="gpu", help="require hardware GPU for image outputs")
    mode.add_argument("--cpu", dest="renderer", action="store_const", const="cpu", help="render image outputs on CPU")
    options = parser.parse_args()
    results = {"version": 1, "built": [], "skipped": [], "failed": [], "errors": {}}
    try:
        if options.verify is not None:
            require(not (options.manifest or options.package or options.only or options.plan or options.clean or
                         options.expect_manifest is not None or options.no_overwrite or options.renderer != "auto"),
                    "use --verify DIR [--godot] without build options or a manifest")
            results["verified"] = asset_bundle.verify(options.verify, options.godot)
        else:
            require(options.manifest, "choose a manifest or use --verify DIR")
            require(not options.godot, "--godot requires --verify DIR")
            require(not (options.plan and options.package), "choose --plan or --package DIR")
            build(options.manifest.resolve(), options.clean, results, options.only, options.plan, options.package,
                  options.expect_manifest, options.no_overwrite, options.renderer)
    except (OSError, ValueError, OverflowError, RuntimeError) as error:
        failure(results, "bundle" if options.verify is not None else "manifest", error)
    print(json.dumps(results))
    return 2 if results["errors"] else 0


if __name__ == "__main__":
    sys.exit(main())
