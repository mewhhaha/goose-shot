"""Project-scoped MCP operations backed by the same launcher as a local build."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import stat
import subprocess as sp
import tempfile

import agent_assets
import sandbox
from agent_schema import tools

ROOT = Path(__file__).resolve().parents[1]
SHOT = ROOT / "goose-shot"
MAX_CAPTURE = 8 * 1024 * 1024
MAX_SOURCE = 1024 * 1024


class ToolError(Exception):
    def __init__(self, status, message, details=None):
        super().__init__(message)
        self.status = status
        self.details = details


def path_for(name, suffix=None, *, new=False, directory=False, optional=False):
    """Use only project-relative file arguments. Reject symbolic links even inside the root."""
    path = Path(name)
    if (path.is_absolute() or not path.parts or path.parts[0].startswith("-") or
            any(part.startswith(".") or "\n" in part for part in path.parts)):
        raise ValueError(f"Expected a relative project path without dot components: {name}")
    if any(p.is_symlink() for p in (path, *path.parents)):
        raise ValueError(f"Symbolic links are not allowed in project paths: {name}")
    if suffix and path.suffix not in suffix:
        raise ValueError(f"Choose a path ending in {' or '.join(suffix)}")
    if new:
        if path.exists():
            raise ValueError(f"Destination exists: {name}. Choose a new path.")
    elif directory:
        if not path.is_dir():
            raise ValueError(f"No directory at {name}")
    elif not path.is_file() and (not optional or path.exists()):
        raise ValueError(f"No regular file at {name}")
    return path


def film_id(name):
    if name.endswith(".goose"):
        return str(path_for(name, [".goose"]))
    if not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_-]*(/[a-zA-Z0-9_][a-zA-Z0-9_-]*)*", name):
        raise ValueError("Use a template ID from shot_examples or a project .goose path")
    return name


def parameters(args):
    flags = []
    for name, value in args.get("settings", {}).items():
        if not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*", name):
            raise ValueError(f"Invalid parameter name: {name!r}")
        flags.extend(["--set", f"{name}={value}"])
    if "variant" in args:
        flags.extend(["--variant", args["variant"]])
    return flags


def frames(args):
    if "frames" not in args:
        return []
    return ["--at", ",".join(f"f{n}" for n in args["frames"])]


def options(args, *names):
    return [v for k in names if k in args for v in ("--" + k.replace("_", "-"), str(args[k]))]


def digest(contents):
    return hashlib.sha256(contents).hexdigest()


def read_source(path):
    if path.stat().st_size > MAX_SOURCE:
        raise ValueError("Choose a film of at most 1 MiB")
    return path.read_bytes()


def lint_ok(raw):
    report = json.loads(raw)
    if not isinstance(report, dict) or report.get("type") != "lint" or report.get("ok") is not True:
        raise ValueError("Film did not return a successful lint report")
    return report


class Project:
    def __init__(self, allow_edits, timeout):
        searches = {"library": "Discover procedural assets, controls, previews and export commands.",
                    "recipes": "Find a tested sequence of project commands by task."}
        self.tools = tools(allow_edits, {k: v for k, v in searches.items() if (ROOT / "scripts" / (k + ".py")).is_file()})
        self.timeout = timeout
        self.workspace = None

    def close(self):
        if self.workspace:
            self.workspace.cleanup()

    def worker(self):
        if self.workspace is None:
            parent = Path("build/workers")
            if parent.is_symlink() or parent.parent.is_symlink():
                raise ValueError("Use real project directories for build/workers")
            parent.mkdir(parents=True, exist_ok=True)
            self.workspace = tempfile.TemporaryDirectory(prefix="mcp-", dir=parent)
        return Path(self.workspace.name).name

    def run(self, *args, accept=(0,)):
        env = os.environ.copy()
        if args[0] in ("run", "contacts", "visibility", "match", "motion", "carve", "bind", "footage", "beside"):
            env["SHOT_WORKER"] = self.worker()
            env.pop("SHOT_WASM_CACHE", None)
            env.pop("SHOT_DEPS_FILE", None)
        with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
            with sp.Popen([SHOT, *args], stdin=sp.DEVNULL, stdout=out, stderr=err,
                          start_new_session=True, env=env) as child:
                try:
                    code = child.wait(timeout=self.timeout)
                except sp.TimeoutExpired:
                    try:
                        os.killpg(child.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    raise ToolError(None, f"Command exceeded {self.timeout}s. Use fewer frames or increase --timeout.")
            out.seek(0)
            data = out.read(MAX_CAPTURE + 1)
            if code not in accept:
                err.seek(0)
                message = (err.read(65536) or data[:65536]).decode("utf-8", "replace").strip()
                details = None
                try:
                    details = json.loads(message)
                except ValueError:
                    pass
                if isinstance(details, dict):
                    message = details.get("message", message)
                    if args[0] == "assets" and isinstance(details.get("errors"), dict) and details["errors"]:
                        # The CLI returns an errors map rather than a top-level
                        # message. Keep the full diagnostics in ToolError.details.
                        message = "\n".join(str(reason) for reason in details["errors"].values())
                raise ToolError(code, message or f"Film exited with code {code}", details)
            if len(data) > MAX_CAPTURE:
                raise ValueError("Result exceeds 8 MiB. Select fewer frames or a smaller scene.")
            return data.decode("utf-8")

    def change(self, path, args):
        # Serialize cooperating edits. Readers see either the original or the
        # complete new film. Keep relative imports valid during validation.
        with path.open("rb") as original:
            fcntl.flock(original, fcntl.LOCK_EX)
            old = read_source(path)
            if digest(old) != args["sha256"]:
                raise ValueError("Stale SHA-256. Read shot_source again before editing.")
            text = old.decode("utf-8")
            if text.count(args["before"]) != 1:
                raise ValueError("The original text must occur exactly once")
            new = text.replace(args["before"], args["after"], 1).encode("utf-8")
            if len(new) > MAX_SOURCE or old == new:
                raise ValueError("Provide a changed film of at most 1 MiB")
            fd, filename = tempfile.mkstemp(dir=path.parent, prefix="shot_edit_", suffix=".goose")
            temp = Path(filename).absolute().relative_to(Path.cwd())
            try:
                with os.fdopen(fd, "wb") as stream:
                    stream.write(new)
                result = lint_ok(self.run("run", temp, "--lint", "--json"))
                if path.is_symlink() or read_source(path) != old or temp.is_symlink() or temp.read_bytes() != new:
                    raise ValueError("Source changed during validation. Read shot_source and retry.")
                temp.chmod(stat.S_IMODE(os.fstat(original.fileno()).st_mode) & 0o777)
                os.replace(temp, path)
                return {"path": str(path), "sha256": digest(new), "lint": result}
            finally:
                temp.unlink(missing_ok=True)

    def source(self, name, args):
        path = path_for(args["path"], [".goose"], new=name == "new")
        if name == "edit":
            return self.change(path, args)
        if name == "new":
            template = args.get("example", "orbit")
            if template.endswith(".goose"):
                raise ValueError("Choose an example ID from shot_examples")
            self.run("new", path, film_id(template), "--with-assets")
        raw = read_source(path)
        result = {"path": str(path), "sha256": digest(raw)}
        if name == "source":
            lines = raw.decode("utf-8").splitlines(keepends=True)
            start = args.get("first", 1) - 1
            result.update(first=start + 1, total_lines=len(lines),
                          text="".join(lines[start:start + args.get("count", 120)]))
        return result

    def footage(self, args):
        if ("source" in args) == ("folder" in args):
            raise ValueError("Give a source and an output, or the folder that made")
        if "folder" in args:
            if args.keys() - {"folder", "poses"}:
                raise ValueError("A folder only takes poses")
            folder = path_for(args["folder"], directory=True)
            path = path_for(str(folder / "marks.json"))
            if "poses" in args:
                marks = json.loads(path.read_text())
                if len(marks.get("frames", [])) != len(args["poses"]):
                    raise ValueError(f"Give one pose for each of the {len(marks.get('frames', []))} frames")
                marks["frames"] = [{"frame": k + 1, **pose} for k, pose in enumerate(args["poses"])]
                path.write_text(json.dumps(marks) + "\n")
            return json.loads(self.run("footage", folder))
        if "output" not in args or "poses" in args:
            raise ValueError("Choose a new output directory first. Poses come after you have seen the frames")
        source = path_for(args["source"], directory=Path(args["source"]).is_dir())
        cmd = ["footage", source, "--out", path_for(args["output"], new=True),
               *options(args, "from", "to", "count", "seconds", "facing")]
        cmd.extend(f"--{key}={args[key]}" for key in ("name", "cells") if key in args)
        if "grid" in args:
            cmd.append("--grid=" + "x".join(map(str, args["grid"])))
        if "crop" in args:
            cmd.append("--crop=" + ",".join(map(str, args["crop"])))
        if args.get("half"):
            cmd.append("--half")
        return json.loads(self.run(*cmd))

    def inspect(self, cmd, args):
        switches = ["--at", "f" + str(args.get("frame", 0)), "--json", "--scout"]
        if "pixel" in args:
            switches.extend(["--pick", ",".join(map(str, args["pixel"]))])
        rows = [json.loads(line) for line in self.run(*cmd, *switches).splitlines()]
        picks = [r for r in rows if r["type"] == "pick"]
        entries = [r for r in rows if r["type"] == "scout"]
        if "subject" in args:
            label = args["subject"]
            field = "object_path" if label.startswith("/") else "object_name"
            entries = [r for r in entries if r[field] == label]
        start = args.get("offset", 0)
        return {"subjects": entries[start:start + args.get("limit", 25)], "offset": start,
                "total": len(entries), "pick": picks[0] if picks else None}

    def render(self, name, cmd, args):
        preview = name == "preview"
        dest = path_for(args["output"], [".png" if preview else ".glb"], new=True)
        dest.parent.mkdir(parents=True, exist_ok=True)
        start = args.get("frame", 0)
        image = None
        result = {"path": str(dest)}
        with tempfile.TemporaryDirectory(prefix="shot_output_", dir=dest.parent) as temp:
            path = Path(temp).absolute().relative_to(Path.cwd()) / dest.name
            if preview:
                size = ["--size", "x".join(map(str, args["size"]))] if "size" in args else []
                renderer = args.get("renderer", "auto")
                flags = []
                if renderer != "auto":
                    flags.append("--" + renderer)
                log = self.run(*cmd, "--at", f"f{start}", "--draft", *size, *flags, "--preview-json", "--still", path)
                frame = json.loads(log.splitlines()[-1])
                result["backend"] = frame["backend"]
                if "reason" in frame:
                    result["reason"] = frame["reason"]
            elif "end" in args:
                end = args["end"]
                if not start < end <= start + 4095:
                    raise ValueError("Choose 2 to 4096 successive animation frames")
                self.run(*cmd, "--range", f"{start}:{end}", "--export-animation", path)
            else:
                self.run(*cmd, "--at", f"f{start}", "--export", path)
            if path.is_symlink() or not path.is_file():
                raise ValueError("The film did not produce a regular output file")
            size = path.stat().st_size
            sha = hashlib.sha256()
            with path.open("rb") as stream:
                header = stream.read(12)
                if preview:
                    if not header.startswith(b"\x89PNG\r\n\x1a\n") or size > 5 * 1024 * 1024:
                        raise ValueError("Expected a draft PNG under 5 MiB")
                    image = header + stream.read()
                    sha.update(image)
                else:
                    if header[:8] != b"glTF\x02\0\0\0" or int.from_bytes(header[8:12], "little") != size:
                        raise ValueError("Expected a complete GLB 2.0 file")
                    sha.update(header)
                    for block in iter(lambda: stream.read(65536), b""):
                        sha.update(block)
            os.link(path, dest)
        result.update(bytes=size, sha256=sha.hexdigest())
        return result, image

    def review(self, name, args):
        if name == "contacts":
            film = film_id(args["film"])
            cmd = ["contacts", film, path_for(args["plan"], [".json"]), *parameters(args)]
        elif name == "motion":
            if ("film" in args) == ("clip" in args):
                raise ValueError("Give either a film or an animated GLB")
            if ("frame" in args) != ("end" in args):
                raise ValueError("Give both frame and end to review part of a film")
            if "clip" in args:
                if args.keys() & {"settings", "frame", "output"}:
                    raise ValueError("settings, frame, end and output need a film")
                cmd = ["motion", path_for(args["clip"], [".glb"])]
                if "animation" in args:
                    cmd.extend(["--clip", str(args["animation"])])
            elif "animation" in args:
                raise ValueError("animation needs a clip")
            else:
                cmd = ["motion", film_id(args["film"]), *parameters(args)]
            if "frame" in args:
                cmd.extend(["--range", f"{args['frame']}:{args['end']}"])
            for joint in args.get("planted", []):
                cmd.extend(["--planted", joint])
            if args.get("loop"):
                cmd.append("--loop")
            cmd.extend(options(args, "max_jump", "max_slide"))
            if "bend" in args:
                cmd.extend(["--bend", *map(str, args["bend"])])
            if "output" in args:
                cmd.extend(["--atlas", path_for(args["output"], [".png"], new=True)])
            return json.loads(self.run(*cmd, accept=(0, 3)))
        elif name == "visibility":
            if ("object" in args) == ("material" in args):
                raise ValueError("Choose one object or material")
            cmd = ["visibility", film_id(args["film"]), "--draft", *frames(args), *parameters(args),
                   *options(args, "object", "material", "min_pixels", "min_visible", "min_rise_px", "min_move_px")]
        elif name == "direction":
            cmd = ["direction", path_for(args["image"], [".png", ".ppm"]), *options(args, "color")]
            if "mask" in args:
                cmd.extend(["--mask", path_for(args["mask"], [".png", ".ppm"])])
            for key in ("area", "center_x", "center_y", "luminance", "shadows", "highlights"):
                if key in args:
                    cmd.extend(["--" + key.replace("_", "-"), ":".join(map(str, args[key]))])
        elif name == "carve":
            if ("prompt" in args) == ("drawings" in args):
                raise ValueError("Give either a prompt subject or drawings")
            cmd = ["carve"]
            if "views" in args:
                cmd.append("--views=" + ",".join(map(str, args["views"])))
            cmd.extend(options(args, "columns"))
            if "prompt" in args:
                if args.keys() - {"prompt", "views", "columns"}:
                    raise ValueError("A prompt only takes views and columns")
                return json.loads(self.run(*cmd, "--prompt=" + args["prompt"]))
            if "output" not in args:
                raise ValueError("Choose a new .glb output")
            cmd.extend(options(args, "height", "roundness", "triangles"))
            if "normals" in args and "depth" in args:
                raise ValueError("Choose either normals or depth")
            for kind in ("normals", "depth"):
                if kind in args:
                    cmd.extend(["--" + kind, path_for(args[kind], [".png"], optional=True)])
            cmd.extend(["--out", path_for(args["output"], [".glb"], new=True)])
            if "proof" in args:
                cmd.extend(["--proof", path_for(args["proof"], [".png"], new=True)])
            cmd.extend(path_for(p, [".png", ".jpg", ".jpeg"]) for p in args["drawings"])
            return json.loads(self.run(*cmd, accept=(0, 3)))
        elif name == "bind":
            cmd = ["bind", path_for(args["model"], [".glb"]), "--out", path_for(args["output"], [".glb"], new=True),
                   *options(args, "like")]
            if "turn" in args:
                cmd.append(f"--turn={args['turn']}")
            if "clips" in args:
                cmd.extend(["--clips", ",".join(args["clips"])])
            if "shelf" in args:
                cmd.append(f"--shelf={args['shelf']}")
            if "stride" in args:
                cmd.extend(["--stride", path_for(args["stride"], [".json"])])
            if args.get("in_place"):
                cmd.append("--in-place")
            if "proof" in args:
                cmd.extend(["--proof", path_for(args["proof"], [".png"], new=True)])
            return json.loads(self.run(*cmd))
        elif name == "footage":
            return self.footage(args)
        elif name == "beside":
            if ("film" in args) == ("clip" in args):
                raise ValueError("Give either a film or a GLB clip")
            if "clip" in args and "settings" in args or "film" in args and "animation" in args:
                raise ValueError("Settings belong to a film and animation to a GLB")
            subject = path_for(args["clip"], [".glb"]) if "clip" in args else film_id(args["film"])
            cmd = ["beside", subject, path_for(args["reference"], directory=True), *parameters(args),
                   *options(args, "max_degrees", "shift")]
            if "animation" in args:
                cmd.append("--clip=" + args["animation"])
            if args.get("bones"):
                cmd.append("--bones")
        elif name == "match":
            cmd = ["match", film_id(args["film"]), path_for(args["reference"], [".png", ".ppm"]),
                   "--draft", *parameters(args), *options(args, "max_mae")]
            if "frame" in args:
                cmd.extend(["--at", "f" + str(args["frame"])])
            for axis in args["vary"]:
                cmd.extend(["--vary", axis])
        else:
            paths = [path_for(args[key], [".png", ".ppm"]) for key in ("reference", "candidate")]
            cmd = ["compare", *paths, *options(args, "tolerance", "max_fraction")]
        if "output" in args:
            cmd.extend(["--out", path_for(args["output"], new=True)])
        return json.loads(self.run(*cmd, accept=(0, 3)))

    def isolate(self, args):
        """Run code that nobody has reviewed. It cannot read the project or start workers."""
        if ("source" in args) == ("film" in args):
            raise ValueError("Give either source text or a project film")
        dest = path_for(args["output"], new=True)
        inputs = [path_for(p, directory=Path(p).is_dir()) for p in args.get("inputs", [])]
        mode = args.get("mode", "still")
        start = args.get("frame", 0)
        flags = parameters(args)
        if mode == "still":
            size = ["--size", "x".join(map(str, args["size"]))] if "size" in args else []
            flags += ["--at", f"f{start}", "--draft", *size, "--still", "still.png"]
        elif mode == "model":
            flags += ["--at", f"f{start}", "--export", "model.glb"]
        elif mode == "animation":
            if not start < args.get("end", 0) <= start + 4095:
                raise ValueError("Choose 2 to 4096 successive animation frames")
            flags += ["--range", f"{start}:{args['end']}", "--export-animation", "model.glb"]
        else:
            flags += ["--" + mode, "--json"]
        source = args["source"].encode("utf-8") if "source" in args else None
        film = None if source is not None else path_for(args["film"], [".goose"])
        dest.parent.mkdir(parents=True, exist_ok=True)
        try:
            report = sandbox.execute(film, dest, flags, inputs, self.timeout, source=source)
        except sandbox.SandboxError as exc:
            raise ToolError(exc.status, str(exc)[:4096], {"stage": exc.stage})
        report["stdout"], report["stderr"] = report["stdout"][-32768:], report["stderr"][-8192:]
        image = None
        picture = dest / "still.png"
        if mode == "still" and picture.is_file() and picture.stat().st_size <= 5 * 1024 * 1024:
            image = picture.read_bytes()
            if not image.startswith(b"\x89PNG\r\n\x1a\n"):
                image = None
        return report, image

    def invoke(self, tool, args):
        name = tool.removeprefix("shot_")
        if name == "sandbox":
            return self.isolate(args)
        if name in ("preview", "export"):
            cmd = ["run", film_id(args["film"]), *parameters(args)]
            return self.render(name, cmd, args)
        return self.report(name, args), None

    def report(self, name, args):
        if name == "probe":
            return json.loads(self.run("probe", "--json"))
        if name == "examples":
            rows = json.loads(self.run("list", "--json"))["examples"]
            word = args.get("query", "").casefold()
            return {"examples": [r for r in rows if word in r["name"].casefold()]}
        if name in ("library", "recipes"):
            words = args.get("query", "").split()
            result = json.loads(self.run(name, "--json", "--", *words))
            return {name: result} if isinstance(result, list) else result
        if name == "catalog":
            raw = self.run("catalog", "--json", "--limit", str(args.get("limit", 5)), "--", args["query"])
            return {"declarations": json.loads(raw)}
        if name in ("new", "source", "edit"):
            return self.source(name, args)
        if name in ("manifest", "plan", "package", "verify"):
            return agent_assets.operate(name, args, self.run, path_for)
        if name in ("contacts", "visibility", "compare", "direction", "match", "motion", "carve", "bind", "footage", "beside"):
            return self.review(name, args)
        cmd = ["run", film_id(args["film"]), *parameters(args)]
        if name == "describe":
            return {"info": json.loads(self.run(*cmd, "--info", "--json")),
                    "parameters": json.loads(self.run(*cmd, "--params", "--json"))}
        if name == "lint":
            return lint_ok(self.run(*cmd, "--lint", "--json", *frames(args)))
        if name == "inspect":
            return self.inspect(cmd, args)
        if name == "qa":
            flags = ["--qa", "--qa-strict", *frames(args)]
            for key, option in (("subject", "--qa-name"), ("margin", "--qa-margin"), ("jump", "--qa-jump")):
                if key in args:
                    flags.extend([option, str(args[key])])
            raw = self.run(*cmd, *flags, accept=(0, 3))
            rows = [json.loads(line) for line in raw.splitlines()]
            if not rows or rows[-1]["type"] != "qa_summary":
                raise ValueError("Expected a framing QA summary")
            return {"status": "fail" if rows[-1]["issues"] else "pass", "summary": rows[-1], "frames": rows[:-1]}
        raise ValueError("Unknown film operation")
