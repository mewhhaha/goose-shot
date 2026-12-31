"""Compile and run an untrusted Goose film without access to the project or network.

goosew, wtime-aot and the film each run in a fresh bubblewrap namespace. The
film is WebAssembly compiled by wtime and only receives a grant for its own
empty work directory. Completed files are copied to a new output directory.
"""

import argparse
import contextlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import stat
import subprocess as sp
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
PINS = dict(re.findall(r"^install_tool (\S+) (v\S+) ", (ROOT / "scripts/setup").read_text(), re.M))
GOOSE = ROOT / ".tools" / ("goose-to-wasm-" + PINS["goose-to-wasm"])
WTIME = ROOT / ".tools" / ("wtime-" + PINS["wtime"])
# Shot packages a film may import. Leave out .git, build and local files.
PACKAGES = ("src", "library", "examples", "studies")
MAX_FILES = 4096
MAX_LOG = 8 * 1024 * 1024
MIB = 1024 * 1024
MAX_SOURCE = MIB
# These need workers, binary standard output or a long-lived host process.
REFUSED = {"--pipe": "Use --still or --stills for images.",
           "--jobs": "A sandboxed film runs in one process."}


class SandboxError(Exception):
    def __init__(self, stage, message, status=2):
        super().__init__(message)
        self.stage = stage
        self.status = status


def requirements():
    """List what is missing on this host. An empty list means the sandbox can start."""
    problems = []
    bwrap = shutil.which("bwrap")
    if not bwrap:
        problems.append("Install bubblewrap (bwrap) to run untrusted films.")
    elif sp.run([bwrap, "--unshare-all", "--ro-bind", "/", "/", "true"], stdin=sp.DEVNULL,
                stdout=sp.DEVNULL, stderr=sp.DEVNULL).returncode:
        problems.append("Bubblewrap cannot create a namespace here. Enable unprivileged user namespaces.")
    if not (GOOSE / "bin/goosew").is_file() or not (WTIME / "wtime-aot").is_file():
        problems.append("Run ./goose-shot setup to install the pinned goosew and wtime compilers.")
    return problems


def memory_scope(megabytes):
    """Use a transient cgroup where the user service manager provides one."""
    runner = shutil.which("systemd-run")
    if not runner:
        return []
    scope = [runner, "--user", "--scope", "--quiet", "--collect", "-p", f"MemoryMax={megabytes}M",
             "-p", "MemorySwapMax=0", "-p", "TasksMax=128", "--"]
    ok = sp.run([*scope, "true"], stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.DEVNULL).returncode == 0
    return scope if ok else []


def namespace(binds, cwd):
    cmd = ["bwrap", "--unshare-all", "--die-with-parent", "--new-session", "--cap-drop", "ALL", "--clearenv",
           "--setenv", "PATH", "/usr/bin", "--setenv", "GOOSEW_DAEMON", "0",
           "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp"]
    for mode, source, dest in binds:
        cmd.extend([mode, str(source), str(dest)])
    return [*cmd, "--chdir", str(cwd), "--"]


def system_libraries():
    # goosew is dynamically linked. wtime-aot and compiled films are not.
    binds = [("--ro-bind", "/usr", "/usr")]
    for name in ("/lib", "/lib64"):
        path = Path(name)
        if path.is_symlink():
            binds.append(("--symlink", os.readlink(path), name))
        elif path.is_dir():
            binds.append(("--ro-bind", name, name))
    return binds


def disk_use(folder):
    size = count = 0
    for base, folders, files in os.walk(folder):
        count += len(folders) + len(files)
        for name in files:
            with contextlib.suppress(FileNotFoundError):
                size += os.lstat(os.path.join(base, name)).st_size
    return size, count


def run(stage, cmd, scope, deadline, out, err, folder, disk):
    """Run one stage. Stop it on a time, log or disk limit."""
    with open(out, "wb") as stdout, open(err, "wb") as stderr:
        child = sp.Popen([*scope, *cmd], stdin=sp.DEVNULL, stdout=stdout, stderr=stderr, start_new_session=True,
                         preexec_fn=lambda: limits(disk))
    problem = None
    try:
        while child.poll() is None:
            size, count = disk_use(folder)
            if time.monotonic() > deadline:
                problem = "Reached the time limit"
            elif size > disk or count > MAX_FILES:
                problem = f"Exceeded {disk // MIB} MiB or {MAX_FILES} files of output"
            elif max(os.path.getsize(out), os.path.getsize(err)) > MAX_LOG:
                problem = "Printed more than 8 MiB"
            if problem:
                break
            time.sleep(0.05)
    finally:
        # The PID namespace ends with bwrap, including any stray children.
        with contextlib.suppress(ProcessLookupError):
            os.killpg(child.pid, signal.SIGKILL)
        child.wait()
    size, count = disk_use(folder)
    if not problem and (size > disk or count > MAX_FILES):
        problem = f"Exceeded {disk // MIB} MiB or {MAX_FILES} files of output"
    if problem:
        raise SandboxError(stage, problem, 124)
    return child.returncode


def limits(disk):
    import resource
    resource.setrlimit(resource.RLIMIT_FSIZE, (disk, disk))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def printable(data):
    """Keep guest text from sending control sequences to a terminal."""
    text = data[:MAX_LOG].decode("utf-8", "replace")
    return "".join(c if c in "\n\t" or c.isprintable() else "\N{REPLACEMENT CHARACTER}" for c in text)


def real_input(name):
    """Resolve an extra input beneath the current directory. Reject links and dot paths."""
    path = Path(name)
    if path.is_absolute() or not path.parts or any(p.startswith(".") for p in path.parts):
        raise SandboxError("arguments", f"Use a relative path without dot components for --with: {name}")
    if any(p.is_symlink() for p in (path, *path.parents)):
        raise SandboxError("arguments", f"Symbolic links are not allowed for --with: {name}")
    if not path.exists():
        raise SandboxError("arguments", f"No such input: {name}")
    return path


def collect(work, dest, inputs):
    """Copy regular files out of the work directory without following links."""
    skipped = []
    results = []
    names = {str(p) for p in inputs}
    for base, folders, files in os.walk(work):
        relative = Path(base).relative_to(work)
        folders[:] = [d for d in folders if str(relative / d) not in names and not (Path(base) / d).is_symlink()]
        for name in sorted(files):
            path = relative / name
            if str(path) in names:
                continue
            try:
                fd = os.open(Path(base) / name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            except OSError:
                skipped.append(str(path))
                continue
            with os.fdopen(fd, "rb") as source:
                info = os.fstat(source.fileno())
                if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                    skipped.append(str(path))
                    continue
                target = dest / path
                target.parent.mkdir(parents=True, exist_ok=True)
                # Never carry over an executable bit from the guest.
                with open(target, "xb") as copy:
                    shutil.copyfileobj(source, copy)
                results.append({"path": str(path), "bytes": info.st_size})
    return sorted(results, key=lambda r: r["path"]), skipped


def execute(film, out, options=(), inputs=(), seconds=120, memory=4096, disk=1024, cpu="native", source=None):
    """Return a report after compiling and running a .goose or .wasm film.

    Source text takes the place of a file. It compiles as films/film.goose in
    a virtual checkout, where "../src" is the Shot package.
    """
    problems = requirements()
    if problems:
        raise SandboxError("host", " ".join(problems))
    film = Path("film.goose" if source is not None else film)
    if source is not None:
        if len(source) > MAX_SOURCE:
            raise SandboxError("arguments", "Choose a film of at most 1 MiB")
    elif film.suffix not in (".goose", ".wasm") or film.is_symlink() or not film.is_file():
        raise SandboxError("arguments", f"Choose a regular .goose or .wasm film: {film}")
    if not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*", film.name):
        raise SandboxError("arguments", "Use letters, digits, dots, underscores or dashes in the film's file name.")
    out = Path(out)
    if out.exists() or out.is_symlink():
        raise SandboxError("arguments", f"Output already exists: {out}")
    for option in options:
        name = option.split("=", 1)[0]
        if name in REFUSED:
            raise SandboxError("arguments", f"{name} is unavailable in the sandbox. {REFUSED[name]}")
    inputs = [real_input(p) for p in inputs]
    scope = memory_scope(memory)
    disk *= MIB
    deadline = time.monotonic() + seconds

    with tempfile.TemporaryDirectory(prefix="goose-shot-sandbox-") as temp:
        temp = Path(temp)
        stage, work = temp / "stage", temp / "work"
        stage.mkdir()
        work.mkdir()
        logs = temp / "out", temp / "err"

        def step(name, cmd, folder, size=1024 * MIB):
            code = run(name, cmd, scope, deadline, *logs, folder, size)
            text = [printable(p.read_bytes()) for p in logs]
            if name != "run" and code:
                raise SandboxError(name, (text[1] or text[0]).strip() or f"{name} exited with code {code}", 1)
            return code, text

        if film.suffix == ".goose":
            if source is not None:
                base, dest, real = Path("/shot"), Path("/shot/films/film.goose"), temp / "film.goose"
                real.write_bytes(source)
            else:
                # Keep absolute locations so relative Shot imports still resolve.
                base, dest = ROOT, film.resolve()
                real = dest
            binds = [*system_libraries(), ("--ro-bind", GOOSE, GOOSE)]
            binds += [("--ro-bind", ROOT / p, base / p) for p in PACKAGES if (ROOT / p).is_dir()]
            binds += [("--ro-bind", real, dest)]
            binds += [("--ro-bind", p.resolve(), p.resolve()) for p in inputs]
            binds += [("--bind", stage, "/stage")]
            step("compile", [*namespace(binds, dest.parent), GOOSE / "bin/goosew", dest,
                             "--target", "wasm-direct", "--wasm-memory64", "--wasm-sparse-stacks",
                             "--wasm-stack-reserve", "1G", "--wasm-max-pages", "1048576", "-O2",
                             "-o", "/stage/film.wasm"], stage)
        else:
            shutil.copyfile(film, stage / "film.wasm")
        binds = [("--ro-bind", WTIME, WTIME), ("--bind", stage, "/stage")]
        step("native", [*namespace(binds, "/stage"), WTIME / "wtime-aot", "/stage/film.wasm", "--backend", "x64",
                        "--guard-pages", "--whole-program", "--target-cpu", cpu, "-o", "/stage/film"], stage)

        # Only the executable, the work directory and named inputs are visible.
        # No fork, network or environment grant is given to the film.
        binds = [("--ro-bind", stage / "film", "/film"), ("--bind", work, "/work")]
        for path in inputs:
            (work / path.parent).mkdir(parents=True, exist_ok=True)
            binds.append(("--ro-bind", path.resolve(), Path("/work") / path))
        for option in options:
            # Make the parents of outputs such as --still review/a.png.
            path = Path(option)
            if not option.startswith("-") and not path.is_absolute() and ".." not in path.parts:
                (work / path.parent).mkdir(parents=True, exist_ok=True)
        code, text = step("run", [*namespace(binds, "/work"), "/film", "--allow-files", ".", "--output-limit",
                                  str(MAX_LOG), "--", *options], work, disk)
        out.absolute().parent.mkdir(parents=True, exist_ok=True)
        partial = Path(tempfile.mkdtemp(prefix=".goose-shot.", dir=out.absolute().parent))
        try:
            files, skipped = collect(work, partial, inputs)
            partial.chmod(0o755)
            partial.rename(out)
        except BaseException:
            shutil.rmtree(partial, ignore_errors=True)
            raise
    return {"version": 1, "type": "sandbox", "ok": code == 0, "exit_code": code, "output": str(out),
            "files": files, "skipped": skipped, "stdout": text[0], "stderr": text[1],
            "limits": {"seconds": seconds, "disk_mib": disk // MIB, "memory_mib": memory if scope else None}}


def main():
    parser = argparse.ArgumentParser(prog="goose-shot sandbox", description=__doc__, allow_abbrev=False,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("film", nargs="?", help="a .goose source, a compiled .wasm film or - for source on stdin")
    parser.add_argument("--out", help="new directory for the files the film writes")
    parser.add_argument("--with", dest="inputs", action="append", default=[], metavar="PATH",
                        help="read-only package or runtime input beneath this directory, repeatable")
    parser.add_argument("--time", type=int, default=120, help="seconds for compilation and the run (default 120)")
    parser.add_argument("--memory", type=int, default=4096, help="MiB per stage where cgroups are available")
    parser.add_argument("--disk", type=int, default=1024, help="MiB of files the film may write (default 1024)")
    parser.add_argument("--check", action="store_true", help="report whether this host can run the sandbox")
    parser.add_argument("--json", action="store_true", help="print one JSON report")
    args, options = parser.parse_known_args()
    if options[:1] == ["--"]:
        options = options[1:]
    elif options:
        parser.error(f"Put film options after --, for example -- {' '.join(options[:2])}")
    if args.check:
        problems = requirements()
        report = {"version": 1, "type": "sandbox_check", "ready": not problems, "problems": problems,
                  "memory_limit": not problems and bool(memory_scope(args.memory))}
        print(json.dumps(report) if args.json else "\n".join(problems) or "Ready to run untrusted films.")
        return 0 if not problems else 2
    if not args.film or not args.out:
        parser.error("choose a film and a new --out directory")
    if not 1 <= args.time <= 3600 or not 64 <= args.memory <= 262144 or not 1 <= args.disk <= 65536:
        parser.error("use --time 1 to 3600, --memory 64 to 262144 and --disk 1 to 65536")
    try:
        source = sys.stdin.buffer.read(MAX_SOURCE + 1) if args.film == "-" else None
        report = execute(args.film, args.out, options, args.inputs, args.time, args.memory, args.disk, source=source)
    except (SandboxError, OSError) as exc:
        stage = getattr(exc, "stage", "host")
        if args.json:
            print(json.dumps({"version": 1, "type": "error", "code": "sandbox_" + stage, "message": str(exc)}),
                  file=sys.stderr)
        else:
            print(f"{stage}: {exc}", file=sys.stderr)
        return getattr(exc, "status", 2)
    if args.json:
        print(json.dumps(report))
    else:
        sys.stdout.write(report["stdout"])
        sys.stderr.write(report["stderr"])
        for item in report["files"]:
            print(f"{report['output']}/{item['path']}  {item['bytes']} bytes")
    return report["exit_code"]


if __name__ == "__main__":
    sys.exit(main())
