"""WebGPU screen-pass protocol, fallback, resume, and real-hardware parity checks."""

import argparse
from importlib.util import find_spec
import json
import math
import os
from pathlib import Path
import struct
import subprocess as sp
import sys
import tempfile
from time import perf_counter_ns

from png_reader import read_png

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engine"))
import host

FLARE = ROOT / "build/tests/examples/game/flare"
FUSE = ROOT / "build/tests/examples/game/fuse"


def ensure_films(tmp):
    paths = {}
    for name, path, src in (
        ("flare", FLARE, ROOT / "examples/game/flare.goose"),
        ("fuse", FUSE, ROOT / "examples/game/fuse.goose"),
    ):
        if path.is_file():
            paths[name] = path
        else:
            out = tmp / name
            sp.run([ROOT / "scripts/build", src, out], cwd=ROOT, check=True)
            paths[name] = out
    return paths


def linear(path):
    magic, dims, scale, data = path.read_bytes().split(b"\n", 3)
    assert magic == b"PF" and float(scale) < 0
    count = math.prod(map(int, dims.split())) * 3
    return dims, struct.unpack(f"<{count}f", data)


def compare_linear(label, cpu, gpu, limit=1e-4, max_outliers=16):
    size, a = linear(cpu)
    other, b = linear(gpu)
    assert size == other
    diff = [abs(x - y) for x, y in zip(a, b)]
    mae = sum(diff) / len(diff)
    outliers = sum(max(diff[i:i + 3]) > 1e-3 for i in range(0, len(diff), 3))
    print(f"  {label}: linear mae={mae:.7f} outliers(>1e-3)={outliers}", flush=True)
    assert mae < limit and outliers <= max_outliers, (label, mae, max(diff), outliers)
    return a, b


def compare_png(label, cpu, gpu, channels=4, limit=0.25, max_outliers=16, alpha_limit=1,
                expect_transparent=False, expect_partial=False):
    a, b = read_png(cpu, channels), read_png(gpu, channels)
    assert (len(a), len(a[0])) == (len(b), len(b[0]))
    rgb = outliers = 0
    for row, other in zip(a, b):
        for i in range(0, len(row), channels):
            delta = [abs(x - y) for x, y in zip(row[i:i + 3], other[i:i + 3])]
            rgb += sum(delta)
            outliers += max(delta) > 2
    pixels = len(a) * (len(a[0]) // channels)
    mae = rgb / (pixels * 3)
    if channels == 4:
        cov_a = b"".join(a)[3::4]
        cov_b = b"".join(b)[3::4]
        da = [abs(x - y) for x, y in zip(cov_a, cov_b)]
        a_changes = sum(map(bool, da))
        max_da = max(da) if da else 0
        print(f"  {label}: rgba mae={mae:.4f} outliers(>2)={outliers} alpha_changes={a_changes}", flush=True)
        assert mae < limit and outliers <= max_outliers, (label, mae, outliers)
        assert a_changes <= 8 and max_da <= alpha_limit, (label, a_changes, max_da)
        if expect_transparent:
            assert min(cov_b.count(0), cov_b.count(255)) > 50, (label, cov_b.count(0), cov_b.count(255))
        if expect_partial:
            assert sum(0 < x < 255 for x in cov_b) > 30, label
    else:
        print(f"  {label}: rgb mae={mae:.4f} outliers(>2)={outliers}", flush=True)
        assert mae < limit and outliers <= max_outliers, (label, mae, outliers)
    return b


def write_mock_device(tmp):
    (tmp / "webgpu").mkdir()
    (tmp / "webgpu/__init__.py").touch()
    (tmp / "webgpu/device.py").write_text("""\
import json, os, struct
from pathlib import Path

class Device:
    def __init__(self, selection):
        self.info = {"software": selection == "software", "renderer": "mock screen adapter", "api": "Test"}
        self.count = 0
        self.fail_on = int(os.environ.get("MOCK_FAIL_ON", "0"))
        self.nan_on = int(os.environ.get("MOCK_NAN_ON", "0"))
        self.log = os.environ.get("MOCK_LOG", "")

    def _run(self, kind, data, offset):
        self.count += 1
        p = struct.unpack_from("<16I", data, offset)
        if self.log:
            rec = {
                "n": self.count, "kind": kind, "w": p[0], "h": p[1], "spp": p[2],
                "bounces": p[3], "crop_x": p[4], "crop_y": p[5], "full_w": p[6],
                "pass_id": p[8], "transparent": p[9],
            }
            with Path(self.log).open("a") as f:
                f.write(json.dumps(rec) + "\\n")
        if self.fail_on and self.count == self.fail_on:
            raise RuntimeError(f"injected loss on draw {self.count}")
        w, h, spp = p[0], p[1], p[2]
        if self.nan_on and self.count == self.nan_on:
            px = struct.pack("<4f", float("nan"), 0.0, 0.0, float(spp))
        else:
            px = struct.pack("<4f", 0.25, 0.5, 0.75, float(spp))
        return px * (w * h), {}

    def draw(self, data):
        return self._run(4, data, 28)

    def update(self, data):
        return self._run(7, data, 56)

    def close(self):
        pass
""")


def test_mock_protocol_and_failures(films, tmp):
    write_mock_device(tmp)
    rel = tmp.relative_to(ROOT)
    base_env = dict(os.environ, PYTHONPATH=str(tmp))
    for k in ("MOCK_FAIL_ON", "MOCK_NAN_ON", "MOCK_LOG"):
        base_env.pop(k, None)

    def p(name):
        return str(rel / name)

    def invoke(film, *args, fail=False, env_extra=None):
        env = dict(base_env, **(env_extra or {}))
        cmd = [sys.executable, "-S", str(ROOT / "engine/host.py"), str(films[film].relative_to(ROOT)),
               "--film-settings", *args]
        res = sp.run(cmd, cwd=ROOT, env=env, capture_output=True, text=True)
        assert bool(res.returncode) == fail, (film, args, res.returncode, res.stderr, res.stdout[:200])
        return res

    # 1. Wire protocol draw order, pass IDs, expanded crops, and partial updates.
    flare_log = tmp / "flare.jsonl"
    res = invoke("flare", "--preview-json", "--size", "48x60", "--spp", "2", "--bounces", "1",
                 "--denoise", "0", "--at", "f13", "--set", "kind=2", "--crop", "8,10,24,28",
                 "--transparent", "--still", p("flare_mock.png"),
                 env_extra={"MOCK_LOG": str(flare_log)})
    events = [json.loads(line) for line in res.stdout.splitlines()]
    assert events[-1]["backend"] == "wgpu-hardware" and events[-1]["gpu_draws"] == 2
    draws = [json.loads(line) for line in flare_log.read_text().splitlines()]
    assert len(draws) == 2
    assert (draws[0]["kind"], draws[0]["pass_id"], draws[0]["spp"], draws[0]["transparent"],
            draws[0]["crop_x"], draws[0]["crop_y"], draws[0]["w"], draws[0]["h"]) == (4, 0, 2, 1, 8, 10, 24, 28)
    assert (draws[1]["kind"], draws[1]["pass_id"], draws[1]["spp"], draws[1]["transparent"],
            draws[1]["crop_x"], draws[1]["crop_y"], draws[1]["w"], draws[1]["h"]) == (4, 3, 1, 0, 8, 10, 24, 28)
    rows = read_png(tmp / "flare_mock.png", 4)
    assert len(rows) == 28 and len(rows[0]) == 24 * 4

    flare_off = tmp / "flare_off.jsonl"
    res = invoke("flare", "--preview-json", "--size", "48x60", "--spp", "1", "--bounces", "1",
                 "--at", "f13", "--set", "volume=0", "--still", p("flare_off.png"),
                 env_extra={"MOCK_LOG": str(flare_off)})
    assert json.loads(res.stdout.splitlines()[-1])["gpu_draws"] == 1
    assert [json.loads(l)["pass_id"] for l in flare_off.read_text().splitlines()] == [0]

    fuse_log = tmp / "fuse.jsonl"
    res = invoke("fuse", "--preview-json", "--size", "48x36", "--spp", "2", "--bounces", "1",
                 "--at", "f12", "--crop", "8,6,20,16", "--transparent", "--still", p("fuse_mock.png"),
                 env_extra={"MOCK_LOG": str(fuse_log)})
    events = [json.loads(line) for line in res.stdout.splitlines()]
    assert events[-1]["backend"] == "wgpu-hardware" and events[-1]["gpu_draws"] == 3
    draws = [json.loads(line) for line in fuse_log.read_text().splitlines()]
    assert len(draws) == 3
    # Outline radius=1 expands (8,6,20,16) to (7,5,22,18). Normal reuses Depth buffers via kind=7.
    assert (draws[0]["kind"], draws[0]["pass_id"], draws[0]["spp"], draws[0]["transparent"],
            draws[0]["crop_x"], draws[0]["crop_y"], draws[0]["w"], draws[0]["h"]) == (4, 0, 2, 1, 7, 5, 22, 18)
    assert (draws[1]["kind"], draws[1]["pass_id"], draws[1]["spp"], draws[1]["transparent"],
            draws[1]["crop_x"], draws[1]["crop_y"], draws[1]["w"], draws[1]["h"]) == (4, 3, 1, 0, 7, 5, 22, 18)
    assert (draws[2]["kind"], draws[2]["pass_id"], draws[2]["spp"], draws[2]["transparent"],
            draws[2]["crop_x"], draws[2]["crop_y"], draws[2]["w"], draws[2]["h"]) == (7, 2, 1, 0, 7, 5, 22, 18)
    rows = read_png(tmp / "fuse_mock.png", 4)
    assert len(rows) == 16 and len(rows[0]) == 20 * 4

    for extra, expected_pass in (
        (["--set", "outline=0", "--set", "flash=0"], 0),
        (["--pass", "depth"], 3),
        (["--pass", "normal"], 2),
    ):
        log = tmp / f"fuse_single_{expected_pass}.jsonl"
        res = invoke("fuse", "--preview-json", "--size", "48x36", "--spp", "1", "--bounces", "1",
                     "--at", "f12", "--crop", "8,6,20,16", *extra, "--still", p(f"s{expected_pass}.png"),
                     env_extra={"MOCK_LOG": str(log)})
        assert json.loads(res.stdout.splitlines()[-1])["gpu_draws"] == 1
        rec = json.loads(log.read_text().splitlines()[0])
        assert (rec["pass_id"], rec["crop_x"], rec["crop_y"], rec["w"], rec["h"]) == (expected_pass, 8, 6, 20, 16)

    # 2. Mid-sample device loss on beauty (1), depth (2), and normal (3) with triple-nested
    #    crop + denoise + screen margin + transparent RGBA + atlas.
    atlas_flags = ["--size", "40x30", "--spp", "1", "--bounces", "1", "--exact",
                   "--transparent", "--denoise", "0.5", "--crop", "6,4,20,14", "--at", "f0,f1", "--atlas"]
    invoke("fuse", "--cpu", *atlas_flags, p("ref_atlas.png"))
    ref_atlas = (tmp / "ref_atlas.png").read_bytes()
    for fail_on, expected_backend, expected_draws in ((1, "cpu", 0), (2, "mixed", 1), (3, "mixed", 2)):
        out_auto = f"fail{fail_on}_auto.png"
        res = invoke("fuse", "--preview-json", *atlas_flags, p(out_auto),
                     env_extra={"MOCK_FAIL_ON": str(fail_on)})
        setup, f0, f1 = map(json.loads, res.stdout.splitlines())
        assert setup["backend"] == "wgpu-hardware"
        assert f0["backend"] == expected_backend and f0.get("gpu_draws", 0) == expected_draws
        assert f"injected loss on draw {fail_on}" in f0["reason"]
        assert f1["backend"] == "cpu"
        assert (tmp / out_auto).read_bytes() == ref_atlas
        out_gpu = f"fail{fail_on}_gpu.png"
        strict = invoke("fuse", "--gpu", *atlas_flags, p(out_gpu), fail=True,
                        env_extra={"MOCK_FAIL_ON": str(fail_on)})
        assert f"injected loss on draw {fail_on}" in strict.stderr
        assert not (tmp / out_gpu).exists() and not (tmp / f"fail{fail_on}_gpu.json").exists()

    # 3. Invalid NaN reply on depth (2) and normal (3) draws.
    for nan_on in (2, 3):
        out_auto = f"nan{nan_on}_auto.png"
        res = invoke("fuse", "--preview-json", *atlas_flags, p(out_auto),
                     env_extra={"MOCK_NAN_ON": str(nan_on)})
        _, f0, f1 = map(json.loads, res.stdout.splitlines())
        assert f0["backend"] == "mixed" and "invalid samples" in f0["reason"]
        assert f1["backend"] == "cpu"
        assert (tmp / out_auto).read_bytes() == ref_atlas
        out_gpu = f"nan{nan_on}_gpu.png"
        strict = invoke("fuse", "--gpu", *atlas_flags, p(out_gpu), fail=True,
                        env_extra={"MOCK_NAN_ON": str(nan_on)})
        assert "invalid samples" in strict.stderr and not (tmp / out_gpu).exists()

    # 4. Multi-sample temporal shutter: step 0 completes on GPU (draws 1..3), step 1 fails on depth (draw 5).
    t_flags = ["--size", "40x30", "--spp", "1", "--bounces", "1", "--exact",
               "--transparent", "--crop", "6,4,20,14", "--temporal", "2", "--shutter", "180",
               "--at", "f12", "--stills", p("temporal_mixed"), "--resume"]
    res = invoke("fuse", "--preview-json", *t_flags, env_extra={"MOCK_FAIL_ON": "5"})
    _, f12 = map(json.loads, res.stdout.splitlines())
    assert f12["backend"] == "mixed" and f12["gpu_draws"] == 4 and "injected loss on draw 5" in f12["reason"]
    rows = read_png(tmp / "temporal_mixed/f000012.png", 4)
    assert len(rows) == 14 and len(rows[0]) == 20 * 4
    # Step 0 used GPU, so CPU, software and strict GPU must all refuse to claim it, while matching auto reuses it.
    invoke("fuse", "--cpu", *t_flags, fail=True)
    invoke("fuse", "--device", "software", *t_flags, fail=True)
    invoke("fuse", "--gpu", *t_flags, fail=True)
    reuse = invoke("fuse", "--preview-json", *t_flags)
    assert [json.loads(l)["event"] for l in reuse.stdout.splitlines()] == ["setup", "reuse"]
    strict_t = invoke("fuse", "--gpu", "--size", "40x30", "--spp", "1", "--bounces", "1", "--exact",
                      "--transparent", "--crop", "6,4,20,14", "--temporal", "2", "--shutter", "180",
                      "--at", "f12", "--still", p("temporal_strict.png"), fail=True,
                      env_extra={"MOCK_FAIL_ON": "5"})
    assert "injected loss on draw 5" in strict_t.stderr and not (tmp / "temporal_strict.png").exists()

    # 5. Multi-frame resume with full GPU f0, mid-sample-lost f1 (re-rendered cleanly on CPU), and CPU f2.
    seq_flags = ["--size", "32x24", "--spp", "1", "--bounces", "1", "--exact",
                 "--transparent", "--crop", "4,3,20,14", "--stills", p("seq_mixed"), "--resume"]
    res = invoke("fuse", "--preview-json", "--range", "0:2", *seq_flags, env_extra={"MOCK_FAIL_ON": "5"})
    _, r0, r1, r2 = map(json.loads, res.stdout.splitlines())
    assert r0["backend"] == "wgpu-hardware" and r0["gpu_draws"] == 3
    assert r1["backend"] == "mixed" and r1["gpu_draws"] == 1 and "injected loss on draw 5" in r1["reason"]
    assert r2["backend"] == "cpu"
    invoke("fuse", "--cpu", "--size", "32x24", "--spp", "1", "--bounces", "1", "--exact",
           "--transparent", "--crop", "4,3,20,14", "--range", "1:2", "--stills", p("seq_ref"))
    for name in ("f000001.png", "f000002.png"):
        assert (tmp / "seq_mixed" / name).read_bytes() == (tmp / "seq_ref" / name).read_bytes()
    res = invoke("fuse", "--cpu", "--range", "1:2", "--preview-json", *seq_flags)
    assert [json.loads(l)["event"] for l in res.stdout.splitlines()] == ["setup", "reuse", "reuse"]
    invoke("fuse", "--cpu", "--range", "0:0", *seq_flags, fail=True)
    invoke("fuse", "--device", "software", "--range", "0:0", *seq_flags, fail=True)
    invoke("fuse", "--gpu", "--range", "0:0", *seq_flags, fail=True)
    invoke("fuse", "--gpu", "--range", "1:2", *seq_flags, fail=True)
    res = invoke("fuse", "--range", "0:2", "--preview-json", *seq_flags)
    assert [json.loads(l)["event"] for l in res.stdout.splitlines()] == ["setup", "reuse", "reuse", "reuse"]

    # 6. Unsupported feature combinations with screen passes decline cleanly and fail strictly under --gpu.
    for film, at in (("fuse", "f12"), ("flare", "f13")):
        for bad_flags, token in ((["--filter-gloss"], "filtered gloss"), (["--shade-block", "2"], "shared shading")):
            base = ["--size", "32x24", "--spp", "1", "--bounces", "1", "--at", at, *bad_flags]
            cpu_out = f"{film}_{token[:4]}_cpu.png"
            auto_out = f"{film}_{token[:4]}_auto.png"
            gpu_out = f"{film}_{token[:4]}_gpu.png"
            invoke(film, "--cpu", *base, "--still", p(cpu_out))
            res = invoke(film, "--preview-json", *base, "--still", p(auto_out))
            frame = json.loads(res.stdout.splitlines()[-1])
            assert frame["backend"] == "cpu" and token in frame["reason"]
            assert (tmp / auto_out).read_bytes() == (tmp / cpu_out).read_bytes()
            strict = invoke(film, "--gpu", *base, "--still", p(gpu_out), fail=True)
            assert token in strict.stderr and not (tmp / gpu_out).exists()

    print("Mock WebGPU screen-pass protocol, mid-sample loss, resume and unsupported checks passed", flush=True)


def test_hardware_parity(films, device, tmp):
    opts = argparse.Namespace(gpu=True, save_packet=None, pipe=False, quiet=True, preview_json=True)

    def run_cpu(film, flags):
        res = sp.run([str(films[film]), "--allow-files", ".", "--allow-fork", "--", *flags],
                     cwd=ROOT, capture_output=True, text=True)
        assert res.returncode == 0, (film, flags, res.stderr)

    def run_gpu(film, flags):
        log_path = tmp / "hw_events.jsonl"
        with log_path.open("w") as log:
            opts.log = log
            cmd = [str(films[film]), "--allow-files", ".", "--allow-fork", "--",
                   "--preview-link", "wgpu-required", "--preview-id", "wgpu-screen-test", *flags]
            with sp.Popen(cmd, cwd=ROOT, stdin=sp.PIPE, stdout=sp.PIPE) as proc:
                try:
                    host.frames(opts, proc, device, "wgpu", "wgpu-hardware", "", perf_counter_ns())
                finally:
                    proc.stdin.close()
                assert proc.wait() == 0, cmd
        return [json.loads(line) for line in log_path.read_text().splitlines()]

    def pair(label, film, flags, ext="png", atlas=False, expected_draws=None):
        cpu_out = tmp / f"{label}-cpu.{ext}"
        gpu_out = tmp / f"{label}-gpu.{ext}"
        out_flag = "--atlas" if atlas else "--still"
        run_cpu(film, [*flags, out_flag, str(cpu_out)])
        events = run_gpu(film, [*flags, out_flag, str(gpu_out)])
        assert events and all(e["backend"] == "wgpu-hardware" for e in events), (label, events)
        if expected_draws is not None:
            assert all(e["gpu_draws"] == expected_draws for e in events), (label, events)
        return cpu_out, gpu_out, events

    # --- game/flare ---
    for kind_name, kind, frame in (("smoke", 0, "f22"), ("dust", 1, "f16"), ("flame", 2, "f13")):
        c, g, _ = pair(f"flare-{kind_name}-pfm", "flare",
                       ["--at", frame, "--set", f"kind={kind}", "--spp", "1", "--bounces", "1", "--exact"],
                       ext="pfm", expected_draws=2)
        compare_linear(f"flare {kind_name} pfm", c, g)

    c, g, _ = pair("flare-flame-default", "flare", ["--at", "f13", "--set", "kind=2"], expected_draws=2)
    flare_full = compare_png("flare flame default png", c, g, channels=3)

    cx, cy, cw, ch = 70, 60, 180, 220
    c, g, _ = pair("flare-flame-crop", "flare",
                   ["--at", "f13", "--set", "kind=2", "--crop", f"{cx},{cy},{cw},{ch}"], expected_draws=2)
    flare_crop = compare_png("flare flame crop png", c, g, channels=3)
    assert flare_crop == [row[cx * 3:(cx + cw) * 3] for row in flare_full[cy:cy + ch]]

    flare_small = ["--size", "160x200", "--spp", "4"]
    c, g, _ = pair("flare-trans", "flare",
                   [*flare_small, "--at", "f13", "--set", "kind=2", "--ortho", "8.32", "--transparent"],
                   expected_draws=2)
    compare_png("flare transparent rgba", c, g, channels=4, expect_transparent=True, expect_partial=True)

    c, g, _ = pair("flare-atlas", "flare",
                   [*flare_small, "--at", "f13,f15", "--set", "kind=2", "--ortho", "8.32",
                    "--crop", "32,52,88,104"], atlas=True, expected_draws=2)
    compare_png("flare cropped atlas rgba", c, g, channels=4, expect_transparent=True, expect_partial=True)
    cdoc, gdoc = json.loads(c.with_suffix(".json").read_text()), json.loads(g.with_suffix(".json").read_text())
    assert {**gdoc, "image": cdoc["image"]} == cdoc

    c, g, _ = pair("flare-persp-temporal", "flare",
                   ["--size", "160x200", "--at", "f13", "--set", "kind=2", "--ortho", "0", "--spp", "2",
                    "--temporal", "2", "--shutter", "180"], expected_draws=4)
    compare_png("flare persp temporal png", c, g, channels=3)

    c, g, _ = pair("flare-volume-off", "flare",
                   ["--size", "160x200", "--at", "f13", "--set", "volume=0", "--spp", "2"], expected_draws=1)
    compare_png("flare volume off png", c, g, channels=3)

    # --- game/fuse ---
    c_def, g_def, _ = pair("fuse-default-pfm", "fuse",
                           ["--at", "f12", "--spp", "1", "--bounces", "1", "--exact"],
                           ext="pfm", expected_draws=3)
    _, gpu_def = compare_linear("fuse default pfm", c_def, g_def)
    c_rev, g_rev, _ = pair("fuse-reverse-pfm", "fuse",
                           ["--at", "f12", "--set", "reverse=1", "--spp", "1", "--bounces", "1", "--exact"],
                           ext="pfm", expected_draws=3)
    _, gpu_rev = compare_linear("fuse reverse pfm", c_rev, g_rev)
    assert sum(abs(a - b) > 1e-4 for a, b in zip(gpu_def, gpu_rev)) > 100

    for label, flag in (("fuse-no-flash", "flash=0"), ("fuse-no-outline", "outline=0")):
        c, g, _ = pair(label, "fuse", ["--size", "176x144", "--at", "f12", "--set", flag,
                                       "--spp", "1", "--bounces", "1", "--exact"],
                       ext="pfm", expected_draws=3)
        compare_linear(label, c, g)

    c, g, _ = pair("fuse-default-png", "fuse", ["--at", "f12"], expected_draws=3)
    compare_png("fuse default png", c, g, channels=3)

    # Full-frame vs odd crops (interior, top-left, bottom-right, 1x1) on transparent + denoise.
    fuse_small = ["--size", "176x144", "--spp", "4"]
    for extra_label, extra in (
        ("fuse-trans", [*fuse_small, "--at", "f12", "--ortho", "0", "--transparent"]),
        ("fuse-trans-denoise", [*fuse_small, "--at", "f12", "--ortho", "0", "--transparent", "--denoise", "0.6"]),
    ):
        c, g, _ = pair(extra_label, "fuse", extra, expected_draws=3)
        full_gpu = compare_png(extra_label, c, g, channels=4, expect_transparent=True, expect_partial=True)
        for cx, cy, cw, ch in ((18, 6, 100, 80), (0, 0, 37, 33), (125, 99, 51, 45), (88, 72, 1, 1)):
            c_crop, g_crop, _ = pair(f"{extra_label}-{cx}-{cy}-{cw}x{ch}", "fuse",
                                     [*extra, "--crop", f"{cx},{cy},{cw},{ch}"], expected_draws=3)
            gpu_crop = read_png(g_crop, 4)
            assert gpu_crop == [row[cx * 4:(cx + cw) * 4] for row in full_gpu[cy:cy + ch]], (extra_label, cx, cy, cw, ch)
            if cw * ch > 100:
                compare_png(f"{extra_label} crop {cw}x{ch}", c_crop, g_crop, channels=4)

    c, g, _ = pair("fuse-aperture", "fuse",
                   [*fuse_small, "--at", "f12", "--ortho", "0", "--aperture", "0.06", "--transparent"],
                   expected_draws=3)
    compare_png("fuse aperture persp rgba", c, g, channels=4, expect_transparent=True, expect_partial=True)

    c, g, _ = pair("fuse-temporal-crop", "fuse",
                   ["--size", "176x144", "--at", "f12", "--ortho", "0", "--spp", "2", "--transparent",
                    "--temporal", "3", "--shutter", "270", "--crop", "18,6,100,80"], expected_draws=9)
    compare_png("fuse temporal crop rgba", c, g, channels=4, expect_transparent=True, expect_partial=True)

    c, g, _ = pair("fuse-atlas", "fuse",
                   [*fuse_small, "--at", "f0,f6,f12", "--ortho", "0", "--crop", "18,6,100,80"],
                   atlas=True, expected_draws=3)
    compare_png("fuse cropped atlas rgba", c, g, channels=4, expect_transparent=True, expect_partial=True)
    cdoc, gdoc = json.loads(c.with_suffix(".json").read_text()), json.loads(g.with_suffix(".json").read_text())
    assert {**gdoc, "image": cdoc["image"]} == cdoc

    for pass_name in ("depth", "normal", "albedo"):
        c, g, _ = pair(f"fuse-pass-{pass_name}", "fuse",
                       ["--size", "176x144", "--at", "f12", "--spp", "1", "--bounces", "1",
                        "--exact", "--pass", pass_name], ext="pfm", expected_draws=1)
        compare_linear(f"fuse pass {pass_name}", c, g)

    # --preview preset runs on hardware for both films.
    for film, at, expected_draws in (("flare", "f13", 2), ("fuse", "f12", 3)):
        out = tmp / f"{film}-preview.png"
        events = run_gpu(film, ["--size", "128x104", "--at", at, "--preview", "--still", str(out)])
        assert events[-1]["backend"] == "wgpu-hardware" and events[-1]["gpu_draws"] == expected_draws
        assert read_png(out, 3)


def test_hardware_host(films, tmp):
    # End-to-end host.py checks: --gpu --resume reuse/reject, --pipe PPM, and strict unsupported failure.
    rel_hw = tmp.relative_to(ROOT)
    seq_dir = rel_hw / "hw_resume"
    host_cmd = [sys.executable, str(ROOT / "engine/host.py"), str(films["fuse"].relative_to(ROOT)), "--film-settings"]
    first = sp.run([*host_cmd, "--gpu", "--preview-json", "--size", "64x48", "--spp", "2",
                    "--range", "0:2", "--stills", str(seq_dir), "--resume"],
                   cwd=ROOT, capture_output=True, text=True, check=True)
    rows = [json.loads(l) for l in first.stdout.splitlines()]
    assert rows[0]["backend"] == "wgpu-hardware"
    assert [r["backend"] for r in rows[1:]] == ["wgpu-hardware"] * 3
    assert [r["gpu_draws"] for r in rows[1:]] == [3, 3, 3]
    second = sp.run([*host_cmd, "--gpu", "--preview-json", "--size", "64x48", "--spp", "2",
                     "--range", "0:2", "--stills", str(seq_dir), "--resume"],
                    cwd=ROOT, capture_output=True, text=True, check=True)
    assert [json.loads(l)["event"] for l in second.stdout.splitlines()] == ["setup", "reuse", "reuse", "reuse"]
    cpu_reject = sp.run([*host_cmd, "--cpu", "--size", "64x48", "--spp", "2",
                         "--range", "0:2", "--stills", str(seq_dir), "--resume"],
                        cwd=ROOT, capture_output=True, text=True)
    assert cpu_reject.returncode == 2

    ppm_still = tmp / "hw_pipe.ppm"
    sp.run([*host_cmd, "--gpu", "--size", "64x48", "--spp", "2", "--at", "f12", "--still", str(ppm_still)],
           cwd=ROOT, capture_output=True, check=True)
    piped = sp.run([*host_cmd, "--gpu", "--size", "64x48", "--spp", "2", "--at", "f12", "--pipe"],
                   cwd=ROOT, capture_output=True, check=True)
    assert piped.stdout == ppm_still.read_bytes()

    for bad in ("--filter-gloss", "--shade-block=2"):
        flag = bad.split("=")
        out = tmp / f"hw_bad_{flag[0]}.png"
        res = sp.run([*host_cmd, "--gpu", "--size", "64x48", "--spp", "1", "--at", "f12", *flag, "--still", str(out)],
                     cwd=ROOT, capture_output=True, text=True)
        assert res.returncode == 2 and not out.exists()

    print("Real-hardware WebGPU screen-pass parity, crop, RGBA, atlas, resume and strict checks passed", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-gpu", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as directory:
        tmp = Path(directory)
        films = ensure_films(tmp)
        mock_dir = tmp / "mock"
        mock_dir.mkdir()
        test_mock_protocol_and_failures(films, mock_dir)
        if find_spec("wgpu"):
            from webgpu.device import Device, devices
            if any(not adapter["software"] for adapter in devices()):
                hw_dir = tmp / "hw"
                hw_dir.mkdir()
                with Device("auto") as device:
                    assert not device.info["software"]
                    print("WebGPU screen-pass parity on", device.info["renderer"], flush=True)
                    test_hardware_parity(films, device, hw_dir)
                test_hardware_host(films, hw_dir)
                return
        if args.require_gpu:
            sys.exit("No hardware WebGPU adapter available")
        print("Skipping hardware WebGPU screen-pass parity, no hardware adapter available")


if __name__ == "__main__":
    main()
