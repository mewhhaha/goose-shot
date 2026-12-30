"""Portable, closed lists of published files. Verification never invokes a film."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from asset_files import KINDS, SIDECARS, file_hash, gltf_document, require, shader_suffixes, unique

ROOT = Path(__file__).resolve().parents[1]
FORMAT = "goose-shot.bundle"
ADAPTERS = {
    "godot": ("goose_shader.gd",),
    "decals": ("goose_decals.gd", "goose_decals.gdshader"),
    "vat": ("goose_vat.gd", "goose_vat.gdshader"),
    "atlas": ("sprite_sheet.gd",),
}
METADATA = {"godot":"shader_bindings", "decals":"decal_bindings", "atlas":"atlas_frames"}


def document(path):
    doc = json.loads(path.read_bytes(), object_pairs_hook=unique)
    require(isinstance(doc, dict), f"expected JSON object in {path}")
    return doc


def relative(value):
    """Use a single spelling for every file across Linux and Godot."""
    require(isinstance(value, str) and value and not re.search(r"[:\\\x00-\x1f]", value),
            f"invalid bundle path {value!r}")
    path = Path(value)
    require(path.parts and not path.is_absolute() and ".." not in path.parts and str(path) == value,
            f"expected a relative bundle path: {value}")
    return path


def adapter_source(name):
    if name == "sprite_sheet.gd":
        return ROOT / "examples/game" / name
    return ROOT / "engine/godot" / name


def gltf_adapters(path, animated):
    doc = gltf_document(path)
    require(isinstance(doc.get("asset"), dict) and doc["asset"].get("version") == "2.0",
            f"expected glTF 2.0 in {path}")
    for key in ("buffers", "images", "nodes"):
        require(isinstance(doc.get(key, []), list), f"invalid glTF {key} in {path}")
        for item in doc.get(key, []):
            require(isinstance(item, dict), f"invalid glTF {key} entry in {path}")
            if key != "nodes" and "uri" in item:
                require(isinstance(item["uri"], str) and item["uri"].startswith("data:"),
                        f"external URI in bundled model {path}")
    if animated:
        require(isinstance(doc.get("animations"), list) and doc["animations"], f"missing animation in {path}")
    extensions = doc.get("extensionsUsed", [])
    require(isinstance(extensions, list), f"invalid extensions in {path}")
    adapters = []
    if "KHR_animation_pointer" in extensions:
        adapters.append("goose_material_keys.gd")
    if "KHR_materials_variants" in extensions:
        adapters.append("goose_variants.gd")
    if any(isinstance(n.get("extras"), dict) and "goose_body" in n["extras"] for n in doc.get("nodes", [])):
        adapters.append("goose_bodies.gd")
    return adapters


def valid_arguments(args):
    return isinstance(args, list) and all(isinstance(s, str) for s in args)


def layout(root, assets, writing=False):
    """Derive the required files from the actual output roots and bindings.

    An omitted texture must fail even when someone also removed its hash row.
    """
    require(isinstance(assets, list) and assets, "expected a nonempty asset list")
    roles = {}
    seen = set()
    runtime = set()

    def add(path, role, owner):
        require(path.parts[0] == "files" and len(path.parts) > 1, f"invalid asset path {path}")
        require(path not in roles, f"duplicate output {path}")
        roles[path] = {"role":role, "asset":owner}

    for asset in assets:
        require(isinstance(asset, dict), "expected an asset record")
        name = asset.get("id")
        require(isinstance(name, str) and name and name not in seen, f"invalid or duplicate asset {name}")
        require(isinstance(asset.get("film"), str) and valid_arguments(asset.get("arguments"))
                and isinstance(asset.get("target"), dict), f"{name}: missing build settings")
        deps = asset.get("depends_on")
        require(isinstance(deps, list) and all(isinstance(d, str) and d in seen for d in deps),
                f"{name}: missing prerequisite")
        seen.add(name)
        require(isinstance(asset.get("outputs"), list) and asset["outputs"], f"{name}: missing outputs")
        for out in asset["outputs"]:
            require(isinstance(out, dict), f"{name}: expected an output record")
            kind = out.get("kind")
            path = relative(out.get("path"))
            require(isinstance(kind, str) and kind in KINDS and path.suffix.lower() in KINDS[kind][1],
                    f"{name}: invalid {kind} output {path}")
            require(valid_arguments(out.get("arguments")), f"missing output settings for {path}")
            if asset["target"] and kind in ("model", "animation"):
                require("report" in out, f"missing budget report for {path}")
            add(path, kind, name)
            adapters = list(ADAPTERS.get(kind, ()))
            if path.suffix.lower() in (".glb", ".gltf"):
                adapters.extend(gltf_adapters(root/path, kind == "animation"))
            if "report" in out:
                report = relative(out["report"])
                require(kind in ("model", "animation") and report.suffix == ".json",
                        f"invalid report {report}")
                add(report, "asset_report", name)
            if kind in SIDECARS:
                table = path.with_suffix(SIDECARS[kind])
                add(table, METADATA[kind], name)
                if kind == "godot":
                    for suffix in sorted(set(shader_suffixes(root/table))):
                        add(path.with_suffix(suffix), "shader" if suffix.endswith(".gdshader") else "texture", name)
                elif kind == "atlas":
                    meta = document(root/table)
                    require(meta.get("version") == 1 and meta.get("image") == path.name and meta.get("frames"),
                            f"atlas does not reference {path}")
                else:
                    meta = document(root/table)
                    require(meta.get("version") == 1 and meta.get("format") == "goose-shot.decals"
                            and meta.get("receivers"), f"invalid decals in {table}")
            required = sorted("godot/"+file for file in adapters)
            if writing:
                out["adapters"] = required
            require(out.get("adapters") == required, f"{name}: wrong adapters for {path}, expected {required}")
            runtime.update(required)
    for path in sorted(runtime):
        roles[Path(path)] = {"role":"adapter" if path.endswith(".gd") else "adapter_shader"}
    if runtime:
        roles[Path("godot/LICENSE")] = {"role":"license"}
    return roles


def destination(path, graph, cache):
    require(not path.exists() and not path.is_symlink(), f"package destination already exists: {path}")
    target = path.resolve()
    require(not target.is_relative_to(cache.resolve()) and not cache.resolve().is_relative_to(target),
            "keep the package separate from the build cache")
    require(not graph.reserved(target), f"package destination overlaps an output: {path}")
    for file in graph.outputs:
        require(not file.is_relative_to(target) and not target.is_relative_to(file),
                f"package destination overlaps an output: {file}")
    return target


def package(target, graph, records, env, shader_files):
    """Hold the project lock while copying only this invocation's outputs."""
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent, prefix=".shot-package-") as tmp:
        root = Path(tmp)/"bundle"
        root.mkdir()
        entries = []
        expected = {}
        for asset in graph.selected:
            receipt = document(records / (asset.name + ".json"))
            outputs = []
            paths = set(shader_files(asset))
            for kind, members, flags in asset.outputs:
                paths.update(members)
                row = {"kind":kind, "path":str(Path("files")/members[0]), "arguments":flags}
                if kind in ("animation", "model") and len(members) == 2:
                    row["report"] = str(Path("files")/members[1])
                outputs.append(row)
            hashes = receipt.get("outputs")
            require(isinstance(hashes, dict) and set(hashes) == set(map(str, paths)),
                    f"{asset.name}: outputs do not match the current receipt")
            for src in sorted(paths):
                dest = Path("files") / relative(str(src))
                require(not src.is_symlink() and src.resolve().is_relative_to(Path.cwd()),
                        f"unexpected output link {src}")
                (root/dest).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, root/dest)
                expected[dest] = hashes[str(src)]
            film = asset.film
            source = str(film.relative_to(Path.cwd())) if film.is_relative_to(Path.cwd()) else film.name
            entries.append({"id":asset.name, "film":source, "depends_on":asset.depends_on,
                            "arguments":asset.common, "target":asset.target, "outputs":outputs})

        roles = layout(root, entries, writing=True)
        require(set(expected) == {path for path in roles if path.parts[0] == "files"},
                "the current bindings and receipts disagree")
        files = []
        for path, role in sorted(roles.items()):
            if path.parts[0] == "godot":
                source = ROOT/"LICENSE" if path.name == "LICENSE" else adapter_source(path.name)
                (root/path).parent.mkdir(exist_ok=True)
                shutil.copyfile(source, root/path)
            sha = file_hash(root/path)
            if path.parts[0] == "files":
                require(sha == expected.get(path), f"output changed during packaging: {path}")
            files.append({"path":str(path), **role, "bytes":(root/path).stat().st_size, "sha256":sha})
        build = {"cpu":env.get("SHOT_CPU") or "native", "debug":env.get("SHOT_DEBUG") == "1",
                 "goosew_sha256":file_hash(env["GOOSEW"]), "wtime_aot_sha256":file_hash(env["WTIME_AOT_BIN"])}
        doc = {"format":FORMAT, "version":1, "build":build, "assets":entries, "files":files}
        (root/"bundle.json").write_text(json.dumps(doc, sort_keys=True, indent=2, allow_nan=False)+"\n")
        require(not target.exists() and not target.is_symlink(), f"destination appeared during packaging: {target}")
        root.rename(target)
    return {"manifest":os.path.relpath(target/"bundle.json"), "files":len(files), "assets":[a["id"] for a in entries]}


def verify(directory, godot=False):
    """Check all paths and bytes before allowing an optional engine run."""
    root = directory.resolve()
    require(root.is_dir(), f"missing bundle directory {directory}")
    actual = set()
    for path in root.rglob("*"):
        require(not path.is_symlink(), f"symlink in bundle: {path}")
        if not path.is_dir():
            require(path.is_file(), f"unexpected file type in bundle: {path}")
            actual.add(path.relative_to(root))
    doc = document(root/"bundle.json")
    require(doc.get("format") == FORMAT and type(doc.get("version")) is int and doc["version"] == 1,
            "expected Goose Shot asset bundle version 1")
    build = doc.get("build")
    require(isinstance(build, dict) and isinstance(build.get("cpu"), str) and type(build.get("debug")) is bool
            and all(isinstance(build.get(key), str) and re.fullmatch("[0-9a-f]{64}", build[key])
                    for key in ("goosew_sha256", "wtime_aot_sha256")), "invalid bundle build settings")
    require(isinstance(doc.get("files"), list), "invalid bundle index")
    listed = {}
    total = 0
    for entry in doc["files"]:
        require(isinstance(entry, dict), "expected a file entry")
        path = relative(entry.get("path"))
        require(path not in listed and path != Path("bundle.json"), f"duplicate bundle file {path}")
        require(path in actual, f"missing bundle file {path}")
        size = (root/path).stat().st_size
        require(type(entry.get("bytes")) is int and size == entry["bytes"] and
                file_hash(root/path) == entry.get("sha256"), f"size or SHA-256 mismatch: {path}")
        total += size
        listed[path] = entry
    unexpected = actual - listed.keys() - {Path("bundle.json")}
    if unexpected:
        raise ValueError(f"unlisted bundle file {min(unexpected)}")
    roles = layout(root, doc.get("assets"))
    for path, spec in roles.items():
        require(path in listed, f"missing required file {path}")
        require(spec.items() <= listed[path].items(), f"wrong role or asset for {path}")
    extra = listed.keys() - roles.keys()
    if extra:
        raise ValueError(f"unreferenced bundle file {min(extra)}")
    result = {"assets":[a["id"] for a in doc["assets"]], "files":len(listed), "bytes":total}
    if godot:
        result["godot"] = check_godot(root, doc["assets"], listed)
    return result


def check_godot(root, assets, listed):
    jobs = []
    file_only = []
    for asset in assets:
        for output in asset["outputs"]:
            path = output["path"]
            if Path(path).suffix.lower() not in (".glb", ".gltf", ".png", ".gsvat"):
                file_only.append(path)
                continue
            jobs.append({"asset":asset["id"], "kind":output["kind"], "path":path, "adapters":output["adapters"]})
    require(jobs, "the bundle has no outputs supported by the Godot check")
    with tempfile.TemporaryDirectory(prefix="shot-check-") as directory:
        project = Path(directory)
        # Keep editor and import state out of the bundle. Only feed Godot
        # copies of the files just verified, never generated sample content.
        for path, entry in listed.items():
            dest = project/path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(root/path, dest)
            require(file_hash(dest) == entry["sha256"], f"file changed during Godot check: {path}")
            if entry["role"] in ("adapter", "adapter_shader"):
                # Executable scripts require an independent trust decision.
                require(file_hash(dest) == file_hash(adapter_source(path.name)),
                        f"unrecognized runtime script {path}, use the matching Goose Shot checkout")
        (project/"project.godot").write_text('config_version=5\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n')
        (project/"checks.json").write_text(json.dumps(jobs))
        shutil.copyfile(ROOT/"scripts/verify_bundle.gd", project/"verify_bundle.gd")
        try:
            run = subprocess.run([os.environ.get("GODOT", "godot"), "--headless", "--path", project,
                                  "--script", "res://verify_bundle.gd"], stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True, errors="replace", timeout=120)
        except subprocess.TimeoutExpired as error:
            raise ValueError("Godot bundle check timed out") from error
        marker = "GOOSE_BUNDLE "
        messages = [s[len(marker):] for s in run.stdout.splitlines() if s.startswith(marker)]
        require(not run.returncode and "ERROR:" not in run.stdout and len(messages) == 1,
                "Godot bundle check failed: " + run.stdout.strip()[-3000:])
        checks = json.loads(messages[0])
        require(isinstance(checks, list) and len(checks) == len(jobs) and
                all(isinstance(row, dict) and row.get("path") == job["path"] for row, job in zip(checks, jobs)),
                "incomplete Godot bundle check")
        return {"checked":checks, "file_only":file_only}
