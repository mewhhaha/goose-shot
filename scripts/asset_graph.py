"""Declared runtime dependencies and per-project output reservations."""
from graphlib import CycleError, TopologicalSorter
import json
from pathlib import Path
import re
import tempfile


def shader_owner(path, outputs):
    # Reserve the shader namespace even before a pose determines its files.
    for part in (path, *path.parents):
        match = re.fullmatch(r"(.+)\.(node-[0-9]+\.gdshader|tex-[0-9]+\.png)", part.name)
        if match:
            source = outputs.get(part.with_name(match[1]+".glb"))
            if source and source[1]:
                return source[0]
    return None


def check_destinations(outputs):
    for path, (owner, _) in outputs.items():
        shader = shader_owner(path, outputs)
        if shader:
            raise ValueError(f"duplicate destination in shader bundle: {path} ({shader} and {owner})")
        for parent in path.parents:
            if parent in outputs:
                raise ValueError(f"output overlaps another output directory: {path} "
                                 f"({owner} and {outputs[parent][0]})")


class Graph:
    def __init__(self, file, assets, only):
        self.file = file
        self.assets = assets
        self.outputs = {}
        self.generated = {}
        by_id = {}
        for asset in assets:
            if asset.name in by_id:
                raise ValueError(f"duplicate asset id {asset.name}")
            by_id[asset.name] = asset
        for asset in assets:
            for dep in asset.depends_on:
                if dep not in by_id:
                    raise ValueError(f"{asset.name} depends on unknown asset {dep}")
            for kind, files, _ in asset.outputs:
                for path in files:
                    if path.is_symlink() or path.exists() and not path.is_file():
                        raise ValueError(f"{asset.name}: expected an output file at {path}")
                    dest = path.resolve()
                    if dest in self.outputs:
                        raise ValueError(f"duplicate destination {path} ({self.outputs[dest][0]} and {asset.name})")
                    self.outputs[dest] = (asset.name, kind == "godot" and path == files[0])
        check_destinations(self.outputs)
        for path in [file, *(a.film for a in assets)]:
            if self.reserved(path.resolve()):
                raise ValueError(f"output overlaps an input: {path}")
        for asset in assets:
            generated = self.generated[asset.name] = set()
            for src in sorted(asset.inputs):
                resolved = src.resolve()
                if not self.reserved(resolved):
                    continue
                owner = self.outputs.get(resolved)
                if not owner or owner[0] not in asset.depends_on:
                    tip = (f"add {owner[0]} to depends_on" if owner else
                           "a pose-dependent shader file is reserved")
                    raise ValueError(f"{asset.name}: output overlaps an input: {src} ({tip})")
                generated.add(src)
        try:
            order = list(TopologicalSorter({a.name:a.depends_on for a in assets}).static_order())
        except CycleError as error:
            raise ValueError("asset dependency cycle: " + " -> ".join(error.args[1])) from None
        needed = set()
        queue = list(only or by_id)
        while queue:
            name = queue.pop()
            if name not in by_id:
                raise ValueError(f"unknown asset selected by --only: {name}")
            if name not in needed:
                needed.add(name)
                queue.extend(by_id[name].depends_on)
        self.selected = [by_id[name] for name in order if name in needed]

    def reserved(self, path):
        return path in self.outputs or shader_owner(path, self.outputs) is not None

    def ownership(self, cache, *, register):
        """Check claims under the same lock as publication. Never delete output files."""
        table = cache / "owners.json"
        registry = {"version":1, "manifests":{}}
        if table.exists():
            registry = json.loads(table.read_bytes())
        if not isinstance(registry, dict) or registry.get("version") != 1 or not isinstance(registry.get("manifests"), dict):
            raise ValueError(f"invalid ownership registry {table}")
        manifests = registry["manifests"]
        for name in list(manifests):
            if Path(name).name != name or not isinstance(manifests[name], dict):
                raise ValueError(f"invalid manifest in {table}")
            if not Path(name).exists():
                del manifests[name]
        manifests[self.file.name] = {str(p.relative_to(Path.cwd())):claim for p, claim in self.outputs.items()}
        outputs = {}
        for name, entries in manifests.items():
            for value, claim in entries.items():
                if not isinstance(claim, (list, tuple)) or len(claim) != 2 or not isinstance(claim[1], bool):
                    raise ValueError(f"invalid owner for {value} in {table}")
                path = Path(value)
                owner = f"{name}/{claim[0]}"
                if str(path) in manifests:
                    raise ValueError(f"{owner}: output overlaps a project manifest: {path}")
                if path in outputs:
                    raise ValueError(f"output {path} claimed by both {outputs[path][0]} and {owner}. "
                                     "Change one path or rebuild the previous manifest after removing its claim.")
                outputs[path] = owner, claim[1]
        check_destinations(outputs)
        if register:
            data = json.dumps(registry, sort_keys=True)
            if table.exists() and table.read_text() == data:
                return
            with tempfile.TemporaryDirectory(dir=cache) as folder:
                staged = Path(folder)/table.name
                staged.write_text(data)
                staged.replace(table)
