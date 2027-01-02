"""MCP handoff operations. The launcher owns validation, compilation and packaging."""

import json
import os
from pathlib import Path
import tempfile

from asset_files import KINDS
from asset_graph import shader_owner


def inside(path, folder):
    if not path.is_relative_to(folder):
        raise ValueError(f"{path} must be inside the manifest directory {folder}")
    return str(path.relative_to(folder))


def ensure_outputs(plan, manifest, path_for, update=False):
    folder = manifest.parent
    for row in plan["plan"]:
        # The CLI also accepts arbitrary external films. Project tools only
        # accept files within the project and never follow a directory link.
        film = (folder / row["film"]).absolute()
        if not film.resolve().is_relative_to(Path.cwd()):
            raise ValueError(f"{row['id']}: film is outside the project")
        path_for(os.path.relpath(film), [".goose"])
        replacing = update or row["action"] == "skip"
        outputs = [folder / p for p in row["outputs"]]
        for path in outputs:
            # The dry run sees a temporary name when creating a manifest.
            # Reserve the final name too, including generated sidecars.
            if path.is_relative_to(manifest):
                raise ValueError(f"{row['id']}: output {path} overlaps manifest {manifest}")
            exists = path.exists()
            path_for(str(path), new=not exists)
            if not replacing and exists:
                raise ValueError(f"{path} already exists. Review shot_plan and set update to rebuild it.")
        if not replacing:
            for path in outputs:
                if path.name.endswith(".shaders.json") and path.parent.is_dir():
                    main = path.with_name(path.name[:-len(".shaders.json")] + ".glb")
                    for child in path.parent.iterdir():
                        if shader_owner(child, {main: (row["id"], True)}):
                            raise ValueError(f"Existing shader file {child}. Use a fresh path or request an update.")


def create_manifest(args, run, path_for):
    target = path_for(args["manifest"], [".json"], new=True)
    folder = target.parent
    assets = []
    for item in args["assets"]:
        film = path_for(item["film"], [".goose"])
        kind = item["kind"]
        output = path_for(item["output"], KINDS[kind][1], new=True)
        frame = item.get("frame", 0)
        options = {}
        if kind == "animation":
            if ("frame" in item) != ("end" in item):
                raise ValueError("Include both frame and end or omit both for the entire animation")
            if "end" in item:
                if not frame < item["end"]:
                    raise ValueError("An animation needs at least two frames")
                options["range"] = f"{frame}:{item['end']}"
        else:
            if "end" in item:
                raise ValueError("Use end only with animation")
            options["at"] = f"f{frame}"
        if "variant" in item:
            options["variant"] = item["variant"]
        inputs = [inside(path_for(value), folder) for value in item.get("inputs", [])]
        assets.append({"id": item["id"], "film": inside(film, folder), "inputs": inputs,
                       "options": options, "params": item.get("settings", {}),
                       "outputs": [{"kind": kind, "path": inside(output, folder)}]})

    # Use a sibling manifest so validation resolves the identical working
    # directory and runtime paths. Dry runs don't register output ownership.
    raw = json.dumps({"version": 1, "assets": assets}, ensure_ascii=False, indent=2, allow_nan=False)
    with tempfile.NamedTemporaryFile(dir=folder, prefix="shot_plan_", suffix=".json") as stage:
        stage.write((raw + "\n").encode())
        stage.flush()
        plan = json.loads(run("assets", stage.name, "--plan"))
        ensure_outputs(plan, target, path_for)
        os.link(stage.name, target)
    return {"manifest": str(target), "manifest_sha256": plan["manifest_sha256"],
            "assets": [a["id"] for a in assets]}


def operate(name, args, run, path_for):
    if name == "verify":
        bundle = path_for(args["bundle"], directory=True)
        flags = ["--godot"] if args.get("godot") else []
        return json.loads(run("assets", "--verify", bundle, *flags))
    if name == "manifest":
        return create_manifest(args, run, path_for)
    manifest = path_for(args["manifest"], [".json"])
    flags = []
    if "only" in args:
        if any(value.startswith("-") for value in args["only"]):
            raise ValueError("Expected an asset ID")
        flags = ["--only", *args["only"]]
    if args.get("renderer", "auto") != "auto":
        flags.append("--" + args["renderer"])
    guard = ["--expect-manifest", args["manifest_sha256"]] if "manifest_sha256" in args else []
    report = json.loads(run("assets", manifest, "--plan", *flags, *guard))
    if name == "plan":
        return report
    folder = manifest.parent
    destination = path_for(args["output"], new=True)
    relative = inside(destination, folder)
    if (folder / "build").is_symlink() or (folder / "build/.shot-assets").is_symlink():
        raise ValueError("Use real project directories for the asset cache")
    update = args.get("update", False)
    ensure_outputs(report, manifest, path_for, update)
    if not update:
        flags.append("--no-overwrite")
    result = json.loads(run("assets", manifest, "--package", relative,
                            "--expect-manifest", report["manifest_sha256"], *flags))
    result["manifest_sha256"] = report["manifest_sha256"]
    result["output"] = str(destination)
    result["bundle"]["manifest"] = str(folder / result["bundle"]["manifest"])
    return result
