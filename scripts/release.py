"""Build or verify the downloads of a release from one commit."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess as sp
import sys
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PROJECTS = ("alder-ford", "cascade", "footfall", "postmark")
RUN = r"""#!/usr/bin/env bash
# Run only a named, prebuilt Goose Shot example from the unpacked collection.
set -euo pipefail
cd -- "$(dirname -- "$0")"
root=$PWD
source scripts/renderer
case "${1:-}" in
    --gpu|--cpu) select_renderer "$1"; shift ;;
esac
case "${1:-}" in
    ""|help|-h|--help)
        printf '%s\n' 'Goose Shot vVERSION   Precompiled films' '' \
            '  ./run list' '  ./run orbit --at f12 --still orbit.png' \
            '  ./run rig/footfall --set animal=1 --set gait=3 --set stage=0 --export-animation cat.glb' \
            '  ./run orbit --gpu --still accelerated.png' '  ./run orbit --cpu --still reference.png' \
            '  ./run FILM --help' '' 'File paths are relative to the unpacked collection.'
        exit 0 ;;
    list) cat films.txt; exit 0 ;;
esac
film=$1
shift
if [[ ! $film =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*(/[a-zA-Z0-9_][a-zA-Z0-9_-]*)*$ ]] || ! grep -Fxq -- "$film" films.txt; then
    echo 'Choose an example from ./run list.' >&2
    exit 2
fi
render_command "./bin/$film" run "$@"
exec "${draw[@]}" "${args[@]}"
"""
README = """# Goose Shot vVERSION films

Run these COUNT precompiled examples on Linux with an x86-64-v2 or newer CPU. The films are statically linked. The launcher uses Bash, grep, cat and dirname.

From the directory containing this file, try these commands.

```sh
./run list
./run orbit --at f12 --still orbit.png
./run rig/footfall --set animal=1 --set gait=3 --set stage=0 --export-animation cat.glb
./run rig/mannequin --draft --at f0,f14,f27,f62 --atlas poses.png
./run celadon --help
```

Images use a GPU when available and fall back to CPU. Run `engine/webgpu/setup` to install the optional GPU dependencies locally. Choose `--cpu` to bypass them or `--gpu` to require hardware. Add `--preview-json` for the renderer and timings.

Open `orbit.png` in an image viewer or import a GLB in a 3D application. [Film options](https://github.com/mewhhaha/goose-shot/blob/vVERSION/docs/films.md) work with `./run` in place of `./goose-shot`. Edit `examples/rig/mannequin.json` to [change the mannequin's poses](https://github.com/mewhhaha/goose-shot/blob/vVERSION/docs/poses.md) without a compiler.

Keep the collection together. Some films read poses, motion, dialogue or camera data under `examples/`. The launcher lets films access this directory and start rendering workers. Paths are relative to this directory.

Each `bin/NAME` comes from `examples/NAME.goose` in [Goose Shot vVERSION](https://github.com/mewhhaha/goose-shot/tree/vVERSION) at commit `COMMIT`. Binaries were built using `SHOT_CPU=generic` and the compilers TOOLS. See `LICENSE`, `NOTICE`, `bench/bloodshot/BLOODSHOT-LICENSE` and `licenses/`.

Use the [Linux authoring kit](https://github.com/mewhhaha/goose-shot/releases/tag/vVERSION) to compile changed films, create new scenes, build asset manifests or encode movies.
"""


def git(*args):
    return sp.check_output(["git", *args], cwd=ROOT, text=True).strip()


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() if hasattr(hashlib, "file_digest") \
            else hashlib.sha256(stream.read()).hexdigest()


def pack(folder, target, when):
    """The same files give the same archive on every machine with this xz."""
    names = sorted(p for p in folder.rglob("*"))
    with tempfile.TemporaryFile() as plain:
        with tarfile.open(fileobj=plain, mode="w", format=tarfile.GNU_FORMAT) as tar:
            for path in [folder, *names]:
                info = tar.gettarinfo(path, str(path.relative_to(folder.parent)))
                info.uid = info.gid = 0
                info.uname = info.gname = ""
                info.mtime = when
                info.mode = 0o755 if path.is_dir() or info.mode & 0o100 else 0o644
                if info.isreg():
                    with path.open("rb") as stream:
                        tar.addfile(info, stream)
                else:
                    tar.addfile(info)
        plain.seek(0)
        with target.open("wb") as out:
            sp.run(["xz", "-6", "-T1", "-c"], stdin=plain, stdout=out, check=True)


def films(kit):
    return sorted(str(p.relative_to(kit / "examples").with_suffix("")) for p in (kit / "examples").rglob("*.goose"))


def write_launcher(kit, pack_dir, names, version):
    (pack_dir / "scripts").mkdir()
    shutil.copy2(kit / "scripts/renderer", pack_dir / "scripts/renderer")
    shutil.copytree(kit / "engine", pack_dir / "engine", ignore=shutil.ignore_patterns("godot", "__pycache__"))
    (pack_dir / "films.txt").write_text("\n".join(names) + "\n")
    (pack_dir / "run").write_text(RUN.replace("VERSION", version))
    (pack_dir / "run").chmod(0o755)


def build(out, ref, jobs):
    if out.exists():
        raise SystemExit(f"{out} exists. Choose a new directory.")
    commit = git("rev-parse", "--verify", f"{ref}^{{commit}}")
    when = int(git("show", "-s", "--format=%ct", commit))
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent, prefix=".release-") as base:
        stage = Path(base)
        source = stage / "source.tar"
        sp.run(["git", "archive", "--format=tar", "-o", source, commit], cwd=ROOT, check=True)
        version = git("show", f"{commit}:VERSION")
        name = f"goose-shot-v{version}"
        kit = stage / f"{name}-linux-x86_64"
        kit.mkdir()
        sp.run(["tar", "-xf", source, "-C", kit], check=True)
        # Take the compiler versions from this commit's own setup script.
        pins = re.findall(r"^install_tool (\S+) (\S+)", (kit / "scripts/setup").read_text(), re.M)
        assert len(pins) == 2, "expected two pinned compilers"
        for tool in pins:
            folder = "-".join(tool)
            if not (ROOT / ".tools" / folder).is_dir():
                raise SystemExit(f"Run ./goose-shot setup to install {folder}")
            shutil.copytree(ROOT / ".tools" / folder, kit / ".tools" / folder)
        ready = stage / "out"
        ready.mkdir()
        pack(kit, ready / f"{kit.name}.tar.xz", when)

        # Compile from the kit, so the films match the published source.
        names = films(kit)
        pack_dir = stage / f"{name}-films-linux-x86_64"
        env = {k: v for k, v in os.environ.items() if not k.startswith("SHOT_") and k not in ("GOOSEW", "WTIME_AOT_BIN")}

        def compile_film(film):
            binary = stage / "bin" / film
            binary.parent.mkdir(parents=True, exist_ok=True)
            result = sp.run([kit / "scripts/build", f"examples/{film}.goose", binary], cwd=kit,
                            env={**env, "SHOT_CPU": "generic"}, capture_output=True, text=True)
            if result.returncode:
                raise RuntimeError(f"{film}: {result.stderr[-2000:]}")
            target = pack_dir / "bin" / film
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(binary, target)

        with ThreadPoolExecutor(jobs) as pool:
            for i, _ in enumerate(pool.map(compile_film, names), 1):
                print(f"\rCompiled {i}/{len(names)} films", end="", file=sys.stderr, flush=True)
        print(file=sys.stderr)
        for folder in ("examples", "studies", "src"):
            shutil.copytree(kit / folder, pack_dir / folder)
        for file in ("LICENSE", "NOTICE", "bench/bloodshot/BLOODSHOT-LICENSE"):
            (pack_dir / file).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(kit / file, pack_dir / file)
        for tool, pin in pins:
            (pack_dir / "licenses" / tool).mkdir(parents=True)
            for file in (kit / ".tools" / f"{tool}-{pin}").glob("LICENSE*"):
                shutil.copy2(file, pack_dir / "licenses" / tool)
        write_launcher(kit, pack_dir, names, version)
        (pack_dir / "README.md").write_text(README.replace("VERSION", version).replace("COUNT", str(len(names)))
                                            .replace("COMMIT", commit).replace("TOOLS", " and ".join(" ".join(p) for p in pins)))
        pack(pack_dir, ready / f"{pack_dir.name}.tar.xz", when)
        for project in PROJECTS:
            shutil.copy2(kit / f"docs/gallery/{project}-godot.zip", ready)
        sp.run([sys.executable, "scripts/breakwater_game.py", "--zip", ready / "breakwater-godot.zip"],
               cwd=kit, env=env, check=True, stdout=sp.DEVNULL)
        shutil.copy2(kit / "docs/wayfinder/wayfinder.glb", ready)
        sums = [f"{digest(p)}  {p.name}\n" for p in sorted(ready.iterdir())]
        (ready / "SHA256SUMS").write_text("".join(sums))
        ready.rename(out)
    print(f"Wrote {len(sums)} downloads for v{version} at {commit[:7]} to {out}")


def verify(folder, jobs):
    """Unpack the downloads and use them without the network or this checkout."""
    sums = dict(reversed(line.split("  ", 1)) for line in (folder / "SHA256SUMS").read_text().splitlines())
    files = {p.name for p in folder.iterdir()} - {"SHA256SUMS"}
    assert files == sums.keys(), f"unlisted or missing files: {files ^ sums.keys()}"
    for name, expected in sums.items():
        assert digest(folder / name) == expected, f"{name} differs from SHA256SUMS"
    offline = ["unshare", "-rn"] if sp.run(["unshare", "-rn", "true"], capture_output=True).returncode == 0 else []
    env = {k: v for k, v in os.environ.items() if not k.startswith("SHOT_") and k not in ("GOOSEW", "WTIME_AOT_BIN")}

    def run(cwd, *args):
        p = sp.run([*offline, *args], cwd=cwd, env=env, capture_output=True, text=True)
        assert p.returncode == 0, (args, p.stdout[-1500:], p.stderr[-1500:])
        return p.stdout

    with tempfile.TemporaryDirectory(prefix="release check ") as base:
        tmp = Path(base)
        for name in sorted(files):
            if name.endswith(".tar.xz"):
                sp.run(["tar", "-xJf", (folder / name).resolve(), "-C", tmp], check=True)
            elif name.endswith(".zip"):
                with zipfile.ZipFile(folder / name) as archive:
                    assert archive.testzip() is None and any(n.endswith("project.godot") for n in archive.namelist()), name
        pack_dir, = tmp.glob("*-films-linux-x86_64")
        kit, = (p for p in tmp.glob("*-linux-x86_64") if p != pack_dir)
        version = (kit / "VERSION").read_text().strip()
        assert version in kit.name and version in pack_dir.name and version in run(kit, "./goose-shot", "--version")

        run(kit, "./goose-shot", "probe", "--strict", "--json")
        run(kit, "./goose-shot", "new", "films/figure.goose", "rig/mannequin")
        run(kit, "./goose-shot", "motion", "films/figure.goose", "--set", "stage=0", "--planted", "FootL:0-20",
            "--atlas", "build/figure.png")
        assert (kit / "build/figure.png").read_bytes().startswith(b"\x89PNG")

        names = run(pack_dir, "./run", "list").split()
        assert names == films(kit), "the film list differs from the kit"
        with ThreadPoolExecutor(jobs) as pool:
            list(pool.map(lambda film: run(pack_dir, "./run", film, "--at", "f0", "--lint"), names))
        run(pack_dir, "./run", "orbit", "--at", "f12", "--draft", "--still", "orbit.png")
        run(pack_dir, "./run", "rig/footfall", "--set", "animal=1", "--set", "gait=3", "--set", "stage=0",
            "--export-animation", "cat.glb")
        assert (pack_dir / "orbit.png").read_bytes().startswith(b"\x89PNG")
        assert (pack_dir / "cat.glb").read_bytes().startswith(b"glTF")
    print(f"Verified {len(sums)} checksums, the authoring kit and {len(names)} films"
          + (" without network access" if offline else ""))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, help="new directory for the downloads")
    parser.add_argument("--ref", default="HEAD", help="commit or tag to package, HEAD by default")
    parser.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2)//2))
    parser.add_argument("--verify", action="store_true", help="check a finished directory instead")
    args = parser.parse_args()
    if args.verify:
        verify(args.folder, args.jobs)
    else:
        build(args.folder.resolve(), args.ref, args.jobs)
