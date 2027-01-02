"""Exercise the renderer policy across plans, cache hits, failures and real images."""
import argparse
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import sys
import tempfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import assets


def entry(name, kind, output, custom=False, **options):
    source = {"film": str(ROOT / "examples/orbit.goose")}
    if custom:
        source.update(film=str(ROOT / "examples/game/ply.goose"), input="triangle.ply")
    target = {"kind": kind, "path": "out/" + output, "options": options}
    return {"id": name, **source, "outputs": [target]}


def check(project, require_gpu):
    common = dict(size="48x32", spp=1, bounces=1)
    jobs = [
        entry("mesh", "model", "m.glb"),
        entry("still", "still", "s.pfm", at="f0", exact=True, **common),
        entry("sheet", "atlas", "a.png", range="0:1", **common),
        entry("layered", "still", "l.exr", at="f0", layers="beauty,depth", **common),
        entry("custom_model", "model", "cm.glb", custom=True),
        entry("custom_still", "still", "cs.png", custom=True, at="f0", **common),
    ]
    shutil.copyfile(ROOT / "readers/triangle.ply", project / "triangle.ply")
    manifest = project / "assets.json"
    manifest.write_text(json.dumps({"version": 1, "assets": jobs}))
    only = [flag for job in jobs[:4] for flag in ("--only", job["id"])]
    # Simulate unavailable bindings even on machines with system-wide GPU drivers.
    bare = project / "no-modules"
    bare.write_text('#!/bin/sh\nexec "$PYTHON" -S "$@"\n')
    bare.chmod(0o755)
    unavailable = dict(SHOT_GPU_PYTHON=str(bare), PYTHON=sys.executable, PYTHONPATH="")

    def run(*flags, ok=True, **env):
        cmd = [ROOT / "goose-shot", "assets", *flags]
        if "--verify" not in flags:
            cmd.insert(2, manifest)
        proc = sp.run(cmd, env={**os.environ, **env}, capture_output=True, text=True, timeout=300)
        expected = 0 if ok else 2
        assert proc.returncode == expected, (flags, proc.stdout, proc.stderr)
        return json.loads(proc.stdout)

    for flag in ([], ["--cpu"], ["--gpu"]):
        plan = run("--plan", *flag, SHOT_GPU_PYTHON="/missing", GOOSEW="/missing")["plan"]
        assert [row["id"] for row in plan] == [job["id"] for job in jobs]
        if flag:
            assert "without build options" in run("--verify", project, *flag, ok=False)["errors"]["bundle"]
    assert not (project / "out").exists() and not (project / "build").exists()

    # Only ordinary images run the shader. Changing it must spare other cached outputs.
    old = Path.cwd()
    try:
        os.chdir(project)
        graph = assets.plan(manifest, manifest.read_bytes())
        for asset in graph.assets:
            for mode in ("gpu", "auto", "cpu"):
                key = assets.asset_key(asset, "program", {}, mode)
                with patch.object(assets, "gpu_revision", return_value={"shader": "new"}):
                    changed = assets.asset_key(asset, "program", {}, mode) != key
                assert changed == (mode != "cpu" and asset.name in ("still", "sheet"))
    finally:
        os.chdir(old)

    cpu = run("--cpu", *only, SHOT_GPU_PYTHON="/missing")
    assert cpu["built"] == ["mesh", "still", "sheet", "layered"]
    assert run("--cpu", *only)["skipped"] == cpu["built"]
    plan = run("--plan", "--gpu", *only)["plan"]
    assert plan[0]["action"] == "skip"
    assert all(row["reason"] == "settings_changed" for row in plan[1:])
    still = project / "out/s.pfm"
    reference = still.read_bytes()
    auto = run(**unavailable)
    assert auto["skipped"] == ["mesh"] and auto["built"] == [job["id"] for job in jobs[1:]]
    assert still.read_bytes() == reference
    files = {path: path.read_bytes() for path in (project / "out").iterdir() if path.is_file()}
    failed = run("--gpu", "--no-overwrite", ok=False, **unavailable)
    assert failed["skipped"] == ["mesh", "custom_model"]
    assert failed["failed"] == ["still", "sheet", "layered", "custom_still"]
    assert "--layers" in failed["errors"]["layered"] and "custom reader" in failed["errors"]["custom_still"]
    assert all(path.read_bytes() == data for path, data in files.items())
    print("Asset plans, cache keys, CPU fallback and strict GPU failures passed")

    if require_gpu:
        result = run("--gpu", ok=False)
        assert result["built"] == ["still", "sheet"] and result["failed"] == ["layered", "custom_still"], result
        assert run("--gpu", *only[:6])["skipped"] == ["mesh", "still", "sheet"]
        def pixels(data):
            header, size, scale, body = data.split(b"\n", 3)
            assert (header, size) == (b"PF", b"48 32") and float(scale) < 0
            return struct.unpack("<4608f", body)
        diff = [abs(a-b) for a, b in zip(pixels(reference), pixels(still.read_bytes()))]
        assert sum(diff)/len(diff) < 1e-4
        assert sum(max(diff[i:i+3]) > 1e-3 for i in range(0, len(diff), 3)) <= 4
        assert run("--cpu", *only[:4])["built"] == ["still"]
        assert still.read_bytes() == reference
        print("Hardware still, atlas, policy switching and CPU comparison passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-gpu", action="store_true", help="also render on real hardware")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as directory:
        check(Path(directory), args.require_gpu)
