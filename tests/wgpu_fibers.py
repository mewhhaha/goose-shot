"""Verify hardware WebGPU parity, layout and subsurface scattering for anisotropy and sheen."""

import argparse
from importlib.util import find_spec
from pathlib import Path
import shutil
import struct
import subprocess as sp
import sys
import tempfile
from time import perf_counter_ns

from wgpu_parity import compare_linear, compare_rgba, linear

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engine"))
import host

FILM = "wgpu_fibers"
DIRECT = "--spp 1 --bounces 1 --exact"
INDIRECT = "--spp 16 --bounces 3"


def ensure_built(src, out):
    if not out.is_file():
        out.parent.mkdir(parents=True, exist_ok=True)
        sp.run(["./scripts/build", src, str(out)], cwd=ROOT, check=True)
    return out


def verify_packet(packet_path):
    """Verify the cross-branch kind-4 wire layout and browser parsePacket compatibility."""
    data = packet_path.read_bytes()
    sizes = struct.unpack_from("<7I", data, 0)
    assert sum(sizes) + 28 == len(data)
    params = struct.unpack_from("<16I", data, 28)
    spp, mat_vec4s = params[2], params[12]
    assert spp >= 1 and mat_vec4s % 9 == 0
    materials = mat_vec4s // 9
    # Settings layout: 64B params + 784*8B GGX LUT + 16B sky + 16B panorama + data[0..]
    pano = struct.unpack_from("<4f", data, 28 + 64 + 784 * 8 + 16)
    clip0 = struct.unpack_from("<4f", data, 28 + 64 + 784 * 8 + 32 + 4 * 16)
    assert pano[2] == 0.0 and pano[3] == 0.0 and clip0[3] == 0.0
    fiber_base = int(clip0[2])
    assert clip0[2] == float(fiber_base) and fiber_base >= mat_vec4s
    maps_off = 28 + sum(sizes[:5])
    map_vec4s = sizes[5] // 16
    assert map_vec4s == fiber_base + materials * 4
    assert (fiber_base - mat_vec4s) % 4 == 0
    for i in range(materials):
        reserved = struct.unpack_from("<4f", data, maps_off + (fiber_base + i * 4 + 3) * 16)
        assert reserved == (0.0, 0.0, 0.0, 0.0), (i, reserved)
    if shutil.which("node"):
        code = (
            "import fs from 'node:fs';"
            "import { parsePacket } from './engine/webgpu/preview.mjs';"
            f"const p = parsePacket(fs.readFileSync({str(packet_path)!r}));"
            "if (p.width < 1 || p.height < 1) process.exit(1);"
        )
        sp.run(["node", "--input-type=module", "-e", code], cwd=ROOT, check=True)
    print(f"packet layout verified ({materials} materials, fiber_base={fiber_base}, maps={map_vec4s})", flush=True)


def check(device, tmp):
    opts = argparse.Namespace(gpu=True, save_packet=None, pipe=False, quiet=True, preview_json=False)
    fibers_bin = ensure_built("tests/wgpu_fibers.goose", ROOT / "build/tests/wgpu_fibers")
    meridian_bin = ensure_built("examples/game/meridian.goose", ROOT / "build/tests/examples/game/meridian")

    def pair(label, flags, fmt="pfm", binary=fibers_bin, size="96x64", frames=(0,), save_packet=None):
        cpu, gpu = tmp / (label + "-cpu"), tmp / (label + "-gpu")
        argv = ["--size", size, "--at", ",".join(f"f{i}" for i in frames), "--format", fmt, *flags.split()]
        if fmt == "png":
            argv.append("--transparent")
        sp.run([str(binary), "--allow-files", ".", "--allow-fork", "--", *argv, "--stills", str(cpu)],
               cwd=ROOT, check=True)
        cmd = [str(binary), "--allow-files", ".", "--allow-fork", "--",
               "--preview-link", "wgpu-required", "--preview-id", "wgpu-fibers", *argv, "--stills", str(gpu)]
        opts.save_packet = save_packet
        with sp.Popen(cmd, cwd=ROOT, stdin=sp.PIPE, stdout=sp.PIPE) as proc:
            try:
                host.frames(opts, proc, device, "wgpu", "wgpu-hardware", "", perf_counter_ns())
            finally:
                proc.stdin.close()
            assert proc.wait() == 0, cmd
        paths = [(cpu / f"f{i:06d}.{fmt}", gpu / f"f{i:06d}.{fmt}") for i in frames]
        assert len({g.read_bytes() for _, g in paths}) == len(frames)
        print(label, fmt, end=" ")
        return paths

    # 1. Textured anisotropy & sheen direct parity + wire packet check + fiber signal control.
    pkt = tmp / "fibers.gsp"
    direct_f0 = compare_linear(*pair("fibers-direct", DIRECT, save_packet=pkt)[0], 0.002)
    verify_packet(pkt)
    direct_f2 = compare_linear(*pair("fibers-off", DIRECT, frames=(2,))[0], 0.002)
    _, a0 = linear(tmp / "fibers-direct-gpu/f000000.pfm")
    _, a2 = linear(tmp / "fibers-off-gpu/f000002.pfm")
    signal = sum(abs(x - y) for x, y in zip(a0, a2)) / len(a0)
    assert signal > 0.01 and direct_f0 != direct_f2, signal

    # Data passes stay exact when fiber metadata is appended.
    for name in ("albedo", "normal", "roughness"):
        compare_linear(*pair("pass-" + name, DIRECT + " --pass " + name)[0], 1e-4)

    # 2. Multibounce transport parity + indirect bounce energy + transparent RGBA coverage.
    indirect = compare_linear(*pair("fibers-indirect", INDIRECT)[0], 0.02)
    assert all(y - x > 0.01 for x, y in zip(direct_f0, indirect)), (direct_f0, indirect)
    compare_rgba(*pair("fibers-indirect", INDIRECT, "png")[0], 2.5, 1, partial=True)

    # 3. Animated sequence: f0 -> f1 partial fiber update (kind 7), f1 -> f2 shrink to no-fiber (kind 4).
    for paths in pair("fibers-seq", "--spp 4 --bounces 2", "png", frames=(0, 1, 2)):
        compare_rgba(*paths, 3.0)

    # 4. Target game/meridian: default brushed dials + velvet sheen (b1 and multibounce b3).
    m_b1 = compare_linear(*pair("meridian-b1", "--spp 8 --bounces 1", binary=meridian_bin, size="160x90")[0], 0.002)
    m_b3 = compare_linear(*pair("meridian-b3", "--spp 16 --bounces 3", binary=meridian_bin, size="160x90")[0], 0.01)
    assert all(y > x for x, y in zip(m_b1, m_b3)), (m_b1, m_b3)
    m_off = compare_linear(*pair("meridian-off", "--spp 8 --bounces 1 --set grain=0 --set fuzz=0",
                                 binary=meridian_bin, size="160x90")[0], 0.002)
    assert abs(m_b1[1] - m_off[1]) > 0.02, (m_b1, m_off)

    compare_linear(*pair("sheen-scatter", DIRECT + " --set sss=1")[0], 0.002)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-gpu", action="store_true")
    args = parser.parse_args()
    fibers_bin = ensure_built("tests/wgpu_fibers.goose", ROOT / "build/tests/wgpu_fibers")
    sp.run([str(fibers_bin), "--allow-files", ".", "--allow-fork", "--"], cwd=ROOT, check=True)
    if find_spec("wgpu"):
        from webgpu.device import Device, devices
        if any(not adapter["software"] for adapter in devices()):
            with Device("auto") as device, tempfile.TemporaryDirectory(dir=ROOT / "build") as directory:
                assert not device.info["software"]
                print("WebGPU fiber parity on", device.info["renderer"], flush=True)
                check(device, Path(directory))
            print("WebGPU fiber checks passed", flush=True)
            return
    if args.require_gpu:
        sys.exit("No hardware WebGPU adapter available")
    print("Skipping WebGPU fiber image comparisons, no hardware adapter available")


if __name__ == "__main__":
    main()
