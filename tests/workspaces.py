"""Concurrent builds and creating films away from the Shot checkout."""

from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SHOT = ROOT / "goose-shot"


def run(cwd, *args, worker="", status=0, cache=None):
    env = dict(os.environ, SHOT_WORKER=worker)
    env.pop("SHOT_WASM_CACHE", None)
    if cache is not None:
        env["SHOT_WASM_CACHE"] = cache
    result = sp.run([SHOT, *args], cwd=cwd, env=env, text=True, capture_output=True)
    assert result.returncode == status, (args, result.stdout, result.stderr)
    return result


def workers(tmp):
    films = {"red": "Orbit", "blue.2": "Cascade"}
    for worker, title in films.items():
        run(tmp, "new", worker + "/scene.goose", title.lower())

    def build(worker):
        src = worker + "/scene.goose"
        info = run(tmp, src, "--info", worker=worker)
        assert json.loads(info.stdout)["title"] == films[worker]
        run(tmp, src, "--at", "f0", "--draft", "--size", "64x48", worker=worker)
        out = tmp / "build/workers" / worker
        assert (out / ".goosew").is_dir()
        for suffix in ("", ".wasm", ".src", ".aot", ".png"):
            assert (out / ("scene" + suffix)).stat().st_size > 0
        return (out / "scene.png").read_bytes()

    with ThreadPoolExecutor(max_workers=2) as pool:
        a, b = pool.map(build, films)
    assert a.startswith(b"\x89PNG") and b.startswith(b"\x89PNG") and a != b
    assert not (tmp / "still.png").exists() and not (tmp / "build/scene").exists()
    assert not (tmp / "build/.goosew").exists()
    for bad in ("..", "../outside", "a/b", "/absolute", "a b", "a" * 97):
        result = run(tmp, "orbit", "--info", worker=bad, status=2)
        assert "SHOT_WORKER" in result.stderr
    run(tmp, "orbit", "--at", "f0", "--size", "64x48", "--still", "named.png", worker="separate", cache="")
    assert (tmp / "named.png").is_file()
    assert not (tmp / "build/workers/separate/.goosew").exists()


def runtime(tmp):
    dependency = Path("examples/game/breakwater.glb")
    result = run(tmp, "new", "plain.goose", "game/breakwater")
    assert str(dependency) in result.stderr and "Try " not in result.stdout
    assert (tmp / "plain.goose").is_file() and not (tmp / dependency).exists()
    run(tmp, "new", "--with-assets", "films/test.goose", "game/breakwater")
    assert (tmp / dependency).read_bytes() == (ROOT / dependency).read_bytes()
    run(tmp, "films/test.goose", "--at", "f0", "--size", "96x54", "--spp", "1", "--still", "camera.png")
    assert (tmp / "camera.png").read_bytes().startswith(b"\x89PNG")
    run(tmp, "new", "another.goose", "game/breakwater", "--with-assets")
    run(tmp, "new", "another.goose", "orbit", "--with-assets", status=2)
    (tmp / dependency).write_bytes(b"edited")
    result = run(tmp, "new", "blocked.goose", "game/breakwater", "--with-assets", status=2)
    assert str(dependency) in result.stderr and (tmp / dependency).read_bytes() == b"edited"
    assert not (tmp / "blocked.goose").exists()
    (tmp / dependency).unlink()
    (tmp / dependency).symlink_to(ROOT / dependency)
    run(tmp, "new", "blocked.goose", "game/breakwater", "--with-assets", status=2)
    assert not (tmp / "blocked.goose").exists()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="shot workers ") as directory:
        workers(Path(directory))
        runtime(Path(directory))
    print("workspaces passed")
