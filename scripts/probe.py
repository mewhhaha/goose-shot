"""Report capabilities without setup, compiling a film or changing the project."""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess as sp
import sys

import sandbox

ROOT = Path(__file__).resolve().parents[1]
PINS = dict(re.findall(r"^install_tool (\S+) (v\S+) ", (ROOT / "scripts/setup").read_text(), re.M))
BIN = ROOT / ".tools"
GOOSE = BIN / ("goose-to-wasm-" + PINS["goose-to-wasm"]) / "bin"
WTIME = BIN / ("wtime-" + PINS["wtime"])
RUNTIME = json.loads((ROOT / "examples/runtime.json").read_text())
TARGETS = ("native", "generic", "x86-64-v2", "x86-64-v3", "x86-64-v4")


def example(name):
    assets = RUNTIME.get(name, [])
    return {"name": name, "source": "examples/" + name + ".goose", "inputs": assets,
            "missing": [path for path in assets if not Path(path).is_file()]}


def query(command, seconds=5):
    try:
        p = sp.run(command, stdin=sp.DEVNULL, capture_output=True, timeout=seconds,
                   text=True, errors="replace", env={**os.environ, "GOOSEW_DAEMON": "0",
                                                     "GODOT_SILENCE_ROOT_WARNING": "1"})
        return p.returncode, (p.stdout or p.stderr).strip()
    except (OSError, sp.TimeoutExpired) as e:
        return None, str(e)


def compiler(command, override, home, pin):
    requested = os.environ.get(override) or command
    path = shutil.which(requested, path=os.pathsep.join((str(GOOSE), str(WTIME), os.environ["PATH"])))
    result = {"path": path, "pin": pin, "override": override if os.environ.get(override) else None,
              "version": None, "version_source": None, "runnable": False}
    if not path:
        return result
    code, line = query([path, "--version"])
    # The pinned wtime-aot prints usage and returns 2 even for --version.
    if command == "wtime-aot" and code == 2 and "usage: wtime-aot" in line:
        result["runnable"] = True
        if Path(path).resolve() == (home / command).resolve():
            result.update(version=pin, version_source="install_path")
    elif code == 0 and line:
        result.update(runnable=True, version=line.splitlines()[0][:240], version_source="reported")
    else:
        result["error"] = line[:240] or f"exit {code}"
    return result


def optional(name):
    override = {"blender": "BLENDER", "godot": "GODOT"}.get(name)
    path = shutil.which(os.environ.get(override, name) if override else name)
    code, out = query([path, "-version" if name.startswith("ff") else "--version"]) if path else (None, "")
    return {"path": path, "runnable": code == 0, "version": out.splitlines()[0][:180] if code == 0 and out else None}


def cpu_features():
    # Linux calls the original SSE3 bit pni. Check the baseline on every logical CPU.
    try:
        lines = Path("/proc/cpuinfo").read_text().splitlines()
    except OSError:
        return None
    cpus = [set(line.split(":", 1)[1].split()) for line in lines if re.match(r"^flags\s*:", line)]
    if not cpus:
        return None
    flags = set.intersection(*cpus)
    required = {"cx16", "lahf_lm", "popcnt", "ssse3", "sse4_1", "sse4_2"}
    if "pni" not in flags:
        required.add("sse3")
    return sorted(required - flags)


def preview(devices):
    python = os.environ.get("SHOT_GPU_PYTHON", sys.executable)
    command = [python, "-B"]
    code, installed = query([*command, "-c", "from importlib.util import find_spec; "
                              "print(*(m for m in ('wgpu','moderngl') if find_spec(m)))"])
    modules = installed.split() if code == 0 else []
    result = {"default": "auto", "cpu_fallback": True, "wgpu": "wgpu" in modules,
              "moderngl": "moderngl" in modules, "devices": None, "hardware": None}
    if devices:
        code, output = query([*command, ROOT / "engine/host.py", "--devices"], 30)
        items = []
        notes = []
        for line in output.splitlines():
            try:
                entry = json.loads(line)
                if isinstance(entry, dict):
                    items.append(entry)
            except ValueError:
                notes.append(line[:240])
        result.update(devices=items, notes=notes, hardware=any(d.get("software") is False for d in items))
        if code != 0:
            result.update(hardware=None, error=output[:240])
    return result


def probe(devices=False):
    system, arch = platform.system(), platform.machine()
    libc, version = platform.libc_ver()
    cpu = os.environ.get("SHOT_CPU") or "native"
    missing = cpu_features()
    problems = []
    if (system, arch) != ("Linux", "x86_64") or missing is None or missing:
        problems.append("Use Linux on an x86-64-v2 or newer CPU. Check /proc/cpuinfo.")
    if libc != "glibc" or tuple(map(int, re.findall(r"\d+", version)[:2])) < (2, 38):
        problems.append("The pinned Goose compiler requires glibc 2.38+ (Ubuntu 24.04 or Debian 13).")
    if cpu not in TARGETS:
        problems.append("Choose SHOT_CPU from " + ", ".join(TARGETS))
    compilers = {
        "goosew": compiler("goosew", "GOOSEW", GOOSE, PINS["goose-to-wasm"]),
        "wtime-aot": compiler("wtime-aot", "WTIME_AOT_BIN", WTIME, PINS["wtime"]),
    }
    for name, tool in compilers.items():
        if not tool["runnable"]:
            action = "Check " + tool["override"] if tool["override"] else "Run ./goose-shot setup"
            problems.append(f"{action} to make {name} available.")
    sandboxed = sandbox.requirements() if system == "Linux" else ["The sandbox needs Linux."]
    host = {"system": system, "arch": arch, "cpu_floor": "x86-64-v2", "missing_cpu_flags": missing,
            "libc": libc, "libc_version": version, "minimum_glibc": "2.38", "python": platform.python_version()}
    return {"version": 1, "goose_shot": (ROOT / "VERSION").read_text().strip(),
            "ready": not problems, "problems": problems, "host": host,
            "build": {"target": cpu, "debug": os.environ.get("SHOT_DEBUG") == "1", "compilers": compilers},
            "optional": {name: optional(name) for name in ("ffmpeg", "ffprobe", "godot", "blender")},
            "preview": preview(devices),
            "capabilities": {"stills": ["png", "ppm", "exr", "pfm"], "movies": ["mp4", "mov"],
                             "models": ["glb", "gltf", "obj"], "animation": ["glb", "gltf"],
                             "reports": ["info", "params", "lint", "measure", "pick", "scout", "qa", "catalog",
                                         "assets", "bind", "carve", "compare", "direction", "match", "visibility", "contacts", "motion"]
                                        + [name for name in ("library", "recipes")
                                           if (ROOT / "scripts" / (name + ".py")).is_file()],
                             "mcp": {"transport": "stdio", "source_edits_by_default": False, "sandbox_tool": True},
                             "sandbox": {"ready": not sandboxed, "problems": sandboxed},
                             "cpu_targets": list(TARGETS), "max_jobs": 64, "max_matte_pairs": 8},
            "missing_example_inputs": [e for e in map(example, sorted(RUNTIME)) if e["missing"]]}


def main():
    parser = argparse.ArgumentParser(prog="./goose-shot probe", description=__doc__, allow_abbrev=False)
    parser.add_argument("--json", action="store_true", help="print a versioned report")
    parser.add_argument("--strict", action="store_true", help="exit 2 when compiler prerequisites are missing")
    parser.add_argument("--devices", action="store_true", help="also query headless WebGPU and OpenGL devices")
    # Only the list command supplies example names on stdin.
    if sys.argv[1:] == ["list", "--json"]:
        print(json.dumps({"version": 1, "examples": [example(line.strip()) for line in sys.stdin]}))
        return 0
    args = parser.parse_args(sys.argv[2:] if sys.argv[1:2] == ["probe"] else sys.argv[1:])
    data = probe(args.devices)
    if args.json:
        print(json.dumps(data))
    else:
        host = data["host"]
        print("Goose Shot", data["goose_shot"], "on", host["system"], host["arch"],
              host["libc"], host["libc_version"])
        for name, entry in {**data["build"]["compilers"], **data["optional"]}.items():
            print(name, entry["path"] or "missing", entry["version"] or "")
        print("Build prerequisites", "ready" if data["ready"] else "incomplete")
        for reason in data["problems"]:
            print(" -", reason)
        for item in data["missing_example_inputs"]:
            print("Run", item["name"], "from the checkout or supply", ", ".join(item["missing"]))
        if args.devices:
            print("Rendering", json.dumps(data["preview"]))
    return 2 if args.strict and not data["ready"] else 0


if __name__ == "__main__":
    sys.exit(main())
