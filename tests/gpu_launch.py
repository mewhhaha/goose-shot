"""Exercise the real launcher and compiled film even on a host without GPU drivers."""

import json
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import release
FLAGS = ["--size", "32x18", "--spp", "1", "--bounces", "1", "--exact"]


def check_clips(tmp, env):
    # Run both publishing helpers without drivers. Reuse the suite's real
    # Goose films so a dropped --gpu flag cannot silently render on CPU.
    kit = tmp / "Clip kit"
    scripts = kit / "scripts"
    scripts.mkdir(parents=True)
    (kit / "engine").symlink_to(ROOT / "engine", target_is_directory=True)
    for image in ("examples/rig/shorthair.jpg", "examples/game/footfall/meadow.jpg"):
        (kit / image).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / image, kit / image)
    for name in ("footfall-clips", "character-clips", "renderer"):
        shutil.copy2(ROOT / "scripts" / name, scripts / name)
    build = scripts / "build"
    build.write_text('#!/bin/sh\ncp "$FILMS/${1%.goose}" "$2"\n')
    build.chmod(0o755)
    env = dict(env, FILMS=str(ROOT / "build/tests"))
    for name, args in (("footfall-clips", ["dog", "--poster"]), ("character-clips", ["impact"])):
        for backend in (["--gpu"], ["--cpu", "--gpu"]):
            result = sp.run([scripts / name, *args, *backend], env=env, capture_output=True, timeout=60)
            assert result.returncode == 2, (name, result.stderr)
            assert b"GPU" in result.stderr or b"either --cpu or --gpu" in result.stderr, result.stderr
            assert not list((kit / "build" / name).iterdir())
    cmd = [scripts / "footfall-clips", "dog", "--poster"]
    poster = kit / "build/footfall-clips/footfall-dog.png"
    auto = sp.check_output([*cmd, "--preview-json"], env=env, text=True)
    reports = [json.loads(line) for line in auto.splitlines() if line.startswith("{")]
    frames = [r for r in reports if r["event"] == "frame"]
    assert len(frames) == 1 and frames[0]["backend"] == "cpu", auto
    expected = poster.read_bytes()
    poster.unlink()
    sp.run([*cmd, "--cpu"], env=env, check=True)
    assert poster.read_bytes() == expected


def check(tmp):
    # Reuse the normal suite's executable. Keep every output and receipt in this directory.
    (tmp / "build").mkdir()
    shutil.copy2(ROOT / "build/tests/orbit", tmp / "build/orbit")
    stamp = " ".join((os.getenv("SHOT_DEBUG", "0"), os.getenv("SHOT_CPU", "native"),
                      str(ROOT / "examples/orbit.goose")))
    (tmp / "build/orbit.src").write_text(stamp + "\n")
    no_driver = tmp / "no_driver"
    no_driver.write_text('#!/bin/sh\nexec "$PYTHON" -S "$@"\n')
    no_driver.chmod(0o755)
    env = dict(os.environ, SHOT_GPU_PYTHON=str(no_driver), PYTHON=sys.executable,
               PYTHONPATH="", GOOSEW="do-not-rebuild")
    env.pop("SHOT_WORKER", None)

    def launch(*args, fail=False):
        result = sp.run([ROOT / "goose-shot", *args, *FLAGS], cwd=tmp, env=env, capture_output=True)
        assert bool(result.returncode) == fail, (args, result.stderr, result.stdout[:200])
        return result

    check_clips(tmp, env)

    # A missing GPU, with and without a working Python interpreter.
    image = tmp / "frame.pfm"
    launch("orbit", "--cpu", "--still", image)
    original = image.read_bytes()
    image.unlink()
    report = launch("orbit", "--still", image, "--preview-json")
    setup, frame = map(json.loads, report.stdout.splitlines())
    assert setup["backend"] == frame["backend"] == "cpu"
    assert image.read_bytes() == original
    for cmd in (["--gpu", "orbit"], ["run", "--gpu", "orbit"], ["orbit", "--gpu"], ["gpu", "orbit"]):
        result = launch(*cmd, "--still", image, fail=True)
        assert b"GPU required" in result.stderr and image.read_bytes() == original
    for flags in (["--gpu", "--cpu"], ["--gpu", "--device", "cpu"],
                  ["--gpu", "--device=software"], ["--gpu", "--device", "99999"]):
        launch("orbit", *flags, "--still", "rejected.png", fail=True)
    env["SHOT_GPU_PYTHON"] = str(tmp / "absent")
    for args in (["orbit"], ["--cpu", "orbit"], ["run", "orbit", "--cpu"]):
        image.unlink()
        launch(*args, "--still", image)
        assert image.read_bytes() == original
    for args in (["orbit"], ["--cpu", "orbit"]):
        image.unlink()
        report = launch(*args, "--preview-json", "--still", image)
        assert [json.loads(line)["backend"] for line in report.stdout.splitlines()] == ["cpu", "cpu"]
        assert image.read_bytes() == original
    launch("orbit", "--gpu", "--still", "rejected.png", fail=True)
    launch("--gpu", "list", fail=True)
    for invalid in (["--qa-name", "Pin"], ["--json"]):
        report = launch("orbit", *invalid, fail=True)
        assert not report.stdout and report.stderr
    assert not (tmp / "rejected.png").exists()

    # The precompiled kit must behave the same after relocation.
    pack = tmp / "Unpacked films"
    (pack / "bin").mkdir(parents=True)
    release.write_launcher(ROOT, pack, ["orbit"], "test")
    shutil.copy2(tmp / "build/orbit", pack / "bin/orbit")
    for mode in ([], ["--cpu"], ["--gpu"]):
        out = pack / "orbit.pfm"
        result = sp.run([pack / "run", *mode, "orbit", *FLAGS, "--still", out.name],
                        cwd=tmp, env=env, capture_output=True)
        if mode == ["--gpu"]:
            assert result.returncode == 2 and not out.exists()
        else:
            assert result.returncode == 0 and out.read_bytes() == original, result.stderr
            out.unlink()

    # wtime counts writes across the whole sequence. Inspect the live film's
    # flags instead of writing over 256 MiB just to cross its default limit.
    orbit = tmp / "build/orbit"
    orbit.rename(orbit.with_suffix(".bin"))
    orbit.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > flags\nexec "$0.bin" "$@"\n')
    orbit.chmod(0o755)

    def output_limit():
        args = (tmp / "flags").read_text().splitlines()
        host = args[:args.index("--")]
        if "--output-limit" in host:
            return int(host[host.index("--output-limit") + 1])

    for options in (["--cpu"], ["--preview-json"]):
        launch("orbit", *options, "--clip-name", "--stills", "--still", image, fail=True)
        assert output_limit() is None

    # Supply a device that loses its context after exactly one good draw.
    # This exercises the wire protocol independent of any installed driver.
    (tmp / "webgpu").mkdir()
    (tmp / "webgpu/__init__.py").touch()
    (tmp / "webgpu/device.py").write_text('''\
import struct
class Device:
    def __init__(self, selection):
        self.info = {"software": selection == "software", "renderer": "test adapter", "api": "Test"}
    def draw(self, data):
        w, h = struct.unpack_from("<II", data, 28)
        return bytes(16*w*h), {}
    def update(self, data):
        raise RuntimeError("test device lost")
    def close(self):
        pass
''')
    env.update(SHOT_GPU_PYTHON=str(no_driver), PYTHONPATH=str(tmp))
    json.loads(launch("orbit", "--readers").stdout)
    report = launch("orbit", "--range", "0:2", "--stills", "mixed", "--resume", "--preview-json")
    setup, first, second, third = map(json.loads, report.stdout.splitlines())
    assert output_limit() == 16 << 30
    assert setup["backend"] == first["backend"] == "wgpu-hardware"
    assert second["backend"] == third["backend"] == "cpu"
    assert "test device lost" in second["reason"]
    launch("--cpu", "orbit", "--range", "1:2", "--stills", "reference")
    assert output_limit() == 16 << 30
    for name in ("f000001.png", "f000002.png"):
        assert (tmp / "mixed" / name).read_bytes() == (tmp / "reference" / name).read_bytes()
    # The first frame used hardware. Neither software nor the CPU may
    # claim it. The two later frames really were CPU renders.
    resume = ("--stills", "mixed", "--resume", "--preview-json")
    result = launch("orbit", "--cpu", "--range", "1:2", *resume)
    assert [json.loads(row)["event"] for row in result.stdout.splitlines()] == ["setup", "reuse", "reuse"]
    launch("orbit", "--cpu", "--range", "0:1", *resume, fail=True)
    launch("orbit", "--gpu", "--range", "1:2", *resume, fail=True)
    launch("orbit", "--device", "software", "--range", "0:1", *resume, fail=True)
    result = launch("orbit", "--temporal", "2", "--shutter", "90", "--preview-json", "--still", "blur.png")
    frame = json.loads(result.stdout.splitlines()[-1])
    assert output_limit() is None
    assert frame["backend"] == "mixed" and frame["gpu_draws"] == 1
    report = launch("orbit", "--range", "0:2", "--gpu", "--stills", "strict", fail=True)
    assert b"test device lost" in report.stderr
    assert (tmp / "strict/f000000.png").is_file() and not (tmp / "strict/f000001.png").exists()
    launch("orbit", "--gpu", "--filter-gloss", "--still", "unsupported.png", fail=True)
    assert not (tmp / "unsupported.png").exists()
    # The outline shader expands its source by one pixel. Both declined
    # unsupported fallback and mid-sample device loss must return coverage
    # for the requested crop, including on an atlas.
    fuse = ROOT / "build/tests/examples/game/fuse"
    crop_atlas = ["--transparent", "--crop", "2,2,20,12", "--at", "f0,f1", "--atlas"]
    cmd = [sys.executable, "-S", ROOT / "engine/host.py", fuse, "--film-settings", *FLAGS]
    for mode in ("auto", "cpu", "gpu"):
        options = [] if mode == "auto" else ["--" + mode]
        result = sp.run([*cmd, *options, "--filter-gloss", *crop_atlas, mode + ".png"],
                        env=env, cwd=tmp, capture_output=True)
        assert bool(result.returncode) == (mode == "gpu"), (mode, result.stderr)
        if mode == "gpu":
            assert b"filtered gloss" in result.stderr
    assert not (tmp / "gpu.png").exists()
    assert (tmp / "auto.png").read_bytes() == (tmp / "cpu.png").read_bytes()
    # Without --filter-gloss, beauty draws on the mock device and the depth
    # update loses the device mid-sample.
    sp.run([*cmd, "--cpu", *crop_atlas, "fuse_cpu.png"], env=env, cwd=tmp, check=True, capture_output=True)
    partial = sp.run([*cmd, "--preview-json", *crop_atlas, "fuse_auto.png"],
                     env=env, cwd=tmp, check=True, capture_output=True)
    setup, first, second = map(json.loads, partial.stdout.splitlines())
    assert setup["backend"] == "wgpu-hardware"
    assert first["backend"] == "mixed" and first["gpu_draws"] == 1 and "test device lost" in first["reason"]
    assert second["backend"] == "cpu"
    assert (tmp / "fuse_auto.png").read_bytes() == (tmp / "fuse_cpu.png").read_bytes()
    auto_doc = json.loads((tmp / "fuse_auto.json").read_text())
    cpu_doc = json.loads((tmp / "fuse_cpu.json").read_text())
    assert auto_doc["image"] == "fuse_auto.png" and {**auto_doc, "image": cpu_doc["image"]} == cpu_doc
    strict_fuse = sp.run([*cmd, "--gpu", *crop_atlas, "fuse_gpu.png"], env=env, cwd=tmp, capture_output=True)
    assert strict_fuse.returncode == 2 and b"test device lost" in strict_fuse.stderr
    assert not (tmp / "fuse_gpu.png").exists() and not (tmp / "fuse_gpu.json").exists()
    if shutil.which("ffmpeg"):
        report = launch("movie", "orbit", "movie.mp4", "--range", "0:2", "--gpu", fail=True)
        assert b"test device lost" in report.stderr and not (tmp / "movie.mp4").exists()
        assert not list(tmp.glob(".goose-shot.*"))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory).resolve())
    print("Default GPU dispatch, unavailable adapters, explicit CPU and strict device loss passed")
