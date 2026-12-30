"""Install a template and optionally its cwd-relative runtime inputs."""

import json
import os
from pathlib import Path
import shlex
import shutil
import sys
import tempfile
from contextlib import ExitStack

ROOT = Path(__file__).resolve().parents[1]


def install_input(path, stack, published):
    if path.is_absolute() or ".." in path.parts or path.parts[:1] != ("examples",):
        raise ValueError(f"Bad runtime path in examples/runtime.json: {path}")
    if any(entry.is_symlink() for entry in (path, *path.parents)):
        raise ValueError(f"Refusing a symbolic link in the destination: {path}")
    source = ROOT / path
    if not source.is_file():
        raise ValueError(f"Restore {path} in your Goose Shot checkout first.")
    if path.exists():
        if not path.is_file() or source.read_bytes() != path.read_bytes():
            raise ValueError(f"Local runtime input differs: {path}. Keep it with plain 'new' or use a clean directory.")
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    stage = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=path.parent))) / path.name
    shutil.copyfile(source, stage)
    os.link(stage, path)
    published.append((stage, path))


def create(example, temp, dest, mode):
    inputs = json.loads((ROOT / "examples/runtime.json").read_text(encoding="utf-8"))
    paths = [Path(name) for name in inputs.get(example, [])]
    # Link only complete files and publish the source last. Leave an existing
    # input alone even if another process replaces it during our rollback.
    with ExitStack() as stack:
        published = []
        try:
            if mode == "1":
                for path in paths:
                    install_input(path, stack, published)
            os.link(temp, dest)
        except (OSError, ValueError):
            for stage, path in published:
                if path.exists() and not path.is_symlink() and stage.samefile(path):
                    path.unlink()
            raise
    print(f"Created {dest} from {example}")
    for _, path in published:
        print(f"Copied {path}")
    missing = [path for path in paths if not path.is_file()]
    if missing:
        for path in missing:
            print(f"Missing runtime input: {path}. Copy it from {ROOT / path} before rendering.", file=sys.stderr)
        print("Use 'new --with-assets' to include runtime files when creating a film.", file=sys.stderr)
        return
    print("Try ", shlex.join([str(ROOT / "goose-shot"), dest, "--at", "f0", "--still", "build/first.png"]))


if __name__ == "__main__":
    try:
        create(*sys.argv[1:])
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        sys.exit(2)
