"""Hardware WebGPU vs CPU parity, packet contract and fallback tests for decals and triplanar."""

import argparse
from importlib.util import find_spec
import json
import shutil
from pathlib import Path
import struct
import subprocess as sp
import sys
import tempfile

from cli import run
from wgpu_parity import compare_linear, compare_rgba, render_pair
from wgpu_texels import indexed


PASSES = ("albedo", "normal", "roughness", "metallic", "emission")
DIRECT = "--spp 1 --bounces 1 --exact --seed 191"
INDIRECT = "--spp 8 --bounces 2 --seed 191"
def check_synthetic(device, tmp):
    for name in PASSES:
        compare_linear(*render_pair(device, tmp, "wgpu_projection", name, f"{DIRECT} --pass {name}", size="128x96")[0], 2e-4)
    direct = compare_linear(*render_pair(device, tmp, "wgpu_projection", "direct", DIRECT, size="128x96")[0], 2e-3)
    indirect = compare_linear(*render_pair(device, tmp, "wgpu_projection", "indirect", INDIRECT, size="128x96")[0], 2e-2)
    assert all(y - x > 0.01 for x, y in zip(direct, indirect)), (direct, indirect)
    compare_rgba(*render_pair(device, tmp, "wgpu_projection", "crop", f"{DIRECT} --crop 8,0,76,64",
                              fmt="png", size="128x96")[0], 1.0)
    compare_linear(*render_pair(device, tmp, "wgpu_projection", "decal-sheen", DIRECT+" --set mode=5", size="128x96")[0], 2e-3)
    # Multi-frame sequence: f0 (base), f1 (partial update), f2 (transition to panorama.w == 0).
    seq = render_pair(device, tmp, "wgpu_projection", "seq", "--spp 2 --bounces 1 --seed 191",
                      frames=(0, 1, 2), size="96x72")
    assert len({g.read_bytes() for _, g in seq}) == 3
    for paths in seq:
        compare_linear(*paths, 3e-3)


def check_examples(device, tmp):
    # game/crest: f0 (front both decals), f12 (rotated partial update), f24 (back face unpainted),
    # plus toggling print=0, paint=0 and no-decals fast path.
    crest_seq = render_pair(device, tmp, "examples/game/crest", "crest-seq", "--seed 191", frames=(0, 12, 24), size="160x160")
    for paths in crest_seq:
        compare_linear(*paths, 3e-3)
    for name in ("albedo", "roughness", "metallic"):
        compare_linear(*render_pair(device, tmp, "examples/game/crest", f"crest-{name}", f"--seed 191 --pass {name}",
                                    size="160x160")[0], 2e-4)
    full_gpu = render_pair(device, tmp, "examples/game/crest", "crest-full", "--seed 191", size="128x128")[0][1].read_bytes()
    for label, extra in (("no-print", "--set print=0"), ("no-paint", "--set paint=0"),
                         ("bare", "--set print=0 --set paint=0")):
        pair = render_pair(device, tmp, "examples/game/crest", f"crest-{label}", f"--seed 191 {extra}", size="128x128")[0]
        compare_linear(*pair, 3e-3)
        assert pair[1].read_bytes() != full_gpu, label

    # game/footprints: early step, wet skid + fading treads, later expired/fading state.
    fp_seq = render_pair(device, tmp, "examples/game/footprints", "fp-seq", "--seed 191",
                         frames=(0, 56, 135), size="192x108")
    assert len({g.read_bytes() for _, g in fp_seq}) == 3
    for paths in fp_seq:
        compare_linear(*paths, 2e-3)
    for name in ("albedo", "roughness"):
        compare_linear(*render_pair(device, tmp, "examples/game/footprints", f"fp-{name}", f"--seed 191 --pass {name}",
                                    frames=(56,), size="192x108")[0], 5e-4)

    # game/outcrop: Object-space, World-space + slide, RGB debug axes, and data passes.
    obj_pair = render_pair(device, tmp, "examples/game/outcrop", "outcrop-obj", "--seed 191", size="192x108")[0]
    world_pair = render_pair(device, tmp, "examples/game/outcrop", "outcrop-world",
                             "--seed 191 --set world=1 --set slide=0.2", size="192x108")[0]
    compare_linear(*obj_pair, 1e-3)
    compare_linear(*world_pair, 1e-3)
    assert obj_pair[1].read_bytes() != world_pair[1].read_bytes()
    compare_linear(*render_pair(device, tmp, "examples/game/outcrop", "outcrop-axes",
                                "--seed 191 --set axes=1 --pass albedo", size="128x72")[0], 2e-4)
    for name in ("albedo", "normal", "roughness", "metallic"):
        compare_linear(*render_pair(device, tmp, "examples/game/outcrop", f"outcrop-{name}",
                                    f"--seed 191 --pass {name}", size="160x90")[0], 2e-4)


def check_packet_and_safety(device, tmp):
    def capture(film_bin, name, *flags):
        pkt = tmp / f"{name}.gsp"
        out = tmp / f"{name}.pfm"
        cmd = [sys.executable, "engine/host.py", f"build/tests/{film_bin}", "--film-settings",
               "--gpu", "--backend", "wgpu", "--save-packet", str(pkt),
               "--size", "32x24", "--spp", "1", "--bounces", "1", *flags, "--still", str(out)]
        sp.run(cmd, check=True, capture_output=True)
        raw = pkt.read_bytes()
        sizes = struct.unpack_from("<7I", raw, 0)
        p = struct.unpack_from("<16I", raw, 28)
        tex_off = p[12]
        pano = struct.unpack_from("<4f", raw, 28 + 64 + 784 * 8 + 16)
        maps_vec4s = sizes[5] // 16
        assert (maps_vec4s - tex_off) % 4 == 0
        assert pano[2] == 0.0  # cfg.panorama.z reserved for shader graphs
        return raw, sizes, tex_off, maps_vec4s, pano

    raw, sizes, tex_off, count, pano = capture("wgpu_projection", "proj-on", "--at", "f0")
    base = int(pano[3])
    assert tex_off <= base == pano[3] < count
    # The decal's alpha mask has a different stride after indexing.
    # Include the following procedural texture and projection metadata.
    assert device.draw(indexed(raw, base))[0] == device.draw(raw)[0]
    assert capture("wgpu_projection", "proj-off", "--at", "f2")[-1][3] == 0.0
    table = 28 + sum(sizes[:5]) + 16 * base
    offset = 28 + 64 + 784 * 8 + 28
    invalid = ((offset, count+100), (offset, base+0.5), (table, -1), (table+4, float("nan")),
               (table+16, 4097), (table+20, count))
    for i, (at, value) in enumerate(invalid):
        bad = bytearray(raw)
        struct.pack_into("<f", bad, at, value)
        try:
            device.draw(bad)
        except ValueError as ex:
            assert "projection" in str(ex)
        else:
            raise AssertionError((at, value))
        (tmp/f"bad-{i}.gsp").write_bytes(bad)
    if shutil.which("node"):
        sp.run(["node", "--input-type=module", "-e", """
            import assert from 'node:assert/strict'
            import fs from 'node:fs'
            import {parsePacket} from './engine/webgpu/preview.mjs'
            parsePacket(fs.readFileSync(process.argv[1]))
            for (const bad of process.argv.slice(2)) {
                assert.throws(() => parsePacket(fs.readFileSync(bad)), /projection/)
            }
        """, tmp/"proj-on.gsp", *sorted(tmp.glob("bad-*.gsp"))], check=True)
    print("packet layout and malformed header checks passed", flush=True)


def check_fallbacks(tmp):
    cases = [
        ("receiver-cap", ["--set", "mode=1"], "too many WebGPU decals on one receiver"),
        ("extreme-tri", ["--set", "mode=2"], "extreme triplanar coordinates"),
        ("extreme-decal", ["--set", "mode=3"], "extreme decal projector bounds"),
        ("extreme-xform", ["--set", "mode=4"], "extreme projection instance transform"),
        ("total-cap", ["--set", "mode=6"], "too many WebGPU decals"),
        ("filter-gloss", ["--filter-gloss"], "filtered gloss"),
    ]
    for label, flags, expected in cases:
        base = ["--size", "32x24", "--spp", "1", "--bounces", "1", "--exact", "--at", "f0", *flags]
        cpu = tmp / f"fb-{label}-cpu.pfm"
        auto = tmp / f"fb-{label}-auto.pfm"
        strict = tmp / f"fb-{label}-strict.pfm"
        run(*base, "--still", cpu, film="wgpu_projection")
        cmd = [sys.executable, "engine/host.py", "build/tests/wgpu_projection", "--film-settings",
               "--backend", "wgpu", "--preview-json"]
        res = sp.run([*cmd, *base, "--still", auto], check=True, capture_output=True, text=True)
        events = [json.loads(line) for line in res.stdout.splitlines()]
        frame = events[-1]
        assert frame["backend"] == "cpu" and expected in frame["reason"], (label, frame)
        assert auto.read_bytes() == cpu.read_bytes(), label

        fail = sp.run([*cmd, "--gpu", *base, "--still", strict], capture_output=True, text=True)
        assert fail.returncode == 2 and expected in fail.stderr, (label, fail.returncode, fail.stderr)
        assert not strict.exists()
    print("unsupported projection fallbacks & strict --gpu rejections passed", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-gpu", action="store_true")
    args = parser.parse_args()
    if find_spec("wgpu"):
        from webgpu.device import Device, devices
        if any(not adapter["software"] for adapter in devices()):
            Path("build").mkdir(exist_ok=True)
            with Device("auto") as device, tempfile.TemporaryDirectory(dir="build") as directory:
                assert not device.info["software"]
                print("WebGPU projection tests on", device.info["renderer"])
                tmp = Path(directory)
                check_synthetic(device, tmp)
                check_examples(device, tmp)
                check_packet_and_safety(device, tmp)
                check_fallbacks(tmp)
            print("WebGPU projection checks passed")
            return
    if args.require_gpu:
        sys.exit("No hardware WebGPU adapter available")
    print("Skipping WebGPU projection comparisons, no hardware adapter available")


if __name__ == "__main__":
    main()
