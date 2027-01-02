"""Compare hardware WebGPU with the unmodified CPU film, including edits and transparency."""

import argparse
from importlib.util import find_spec
import math
from pathlib import Path
import struct
import subprocess as sp
import sys
import tempfile
from time import perf_counter_ns

from cli import run
from png_reader import read_png

sys.path.insert(0, str(Path("engine").resolve()))
import host

PASSES = "albedo normal geometric position depth object uv roughness metallic emission vertex-alpha"
DIRECT = "--spp 1 --bounces 1 --exact"
INDIRECT = "--spp 16 --bounces 3"
FILM = "wgpu_parity"


def linear(path):
    magic, dims, scale, data = path.read_bytes().split(b"\n", 3)
    assert magic == b"PF" and float(scale) < 0
    count = math.prod(map(int, dims.split())) * 3
    return dims, struct.unpack(f"<{count}f", data)


def compare_linear(cpu, gpu, limit=1e-4):
    size, a = linear(cpu)
    other, b = linear(gpu)
    assert size == other
    diff = [abs(x-y) for x, y in zip(a, b)]
    mae = sum(diff)/len(diff)
    print(gpu.name, "mean absolute error", round(mae, 7), flush=True)
    assert mae < limit, (gpu, mae, max(diff))
    if limit <= 1e-4:
        assert sum(max(diff[i:i+3]) > 1e-3 for i in range(0, len(diff), 3)) <= 8
    else:
        for i in range(3):
            bias = abs(sum(a[i::3])-sum(b[i::3]))*3/len(a)
            assert bias < min(limit/2, 0.01), (gpu, i, bias)
    return [sum(x)*3/len(x) for x in (a, b)]


def compare_rgba(cpu, gpu, limit=0.25, alpha=2, partial=False):
    a, b = read_png(cpu), read_png(gpu)
    assert (len(a), len(a[0])) == (len(b), len(b[0]))
    rgb = outliers = 0
    for row, other in zip(a, b):
        for i in range(0, len(row), 4):
            delta = [abs(x-y) for x, y in zip(row[i:i+3], other[i:i+3])]
            rgb += sum(delta)
            outliers += max(delta) > 2
    coverage = b"".join(b)[3::4]
    delta = [abs(x-y) for x, y in zip(b"".join(a)[3::4], coverage)]
    mae = rgb/(len(coverage)*3)
    print(gpu.name, "mean RGB delta", round(mae, 5), "alpha changes", sum(map(bool, delta)), flush=True)
    assert mae < limit and sum(map(bool, delta)) <= 8 and max(delta) <= alpha
    if limit < 1:
        assert outliers <= 8
    assert min(coverage.count(0), coverage.count(255)) > 50
    if partial:
        assert sum(0 < x < 255 for x in coverage) > 30


def render_pair(device, tmp, film, label, flags, fmt="pfm", frames=(0,), size="96x64", save_packet=None):
    """Compare compiled films while keeping a single hardware pipeline warm."""
    cpu, gpu = tmp/(label+"-cpu"), tmp/(label+"-gpu")
    flags = ["--at", ",".join(f"f{i}" for i in frames), "--format", fmt, *flags.split()]
    if size:
        flags = ["--size", size, *flags]
    if fmt == "png":
        flags.append("--transparent")
    run(*flags, "--stills", cpu, film=film)
    opts = argparse.Namespace(gpu=True, save_packet=save_packet, pipe=False, quiet=True, preview_json=False)
    cmd = ["build/tests/"+film, "--allow-files", ".", "--allow-fork", "--",
           "--preview-link", "wgpu-required", "--preview-id", "wgpu-parity", *flags, "--stills", gpu]
    with sp.Popen(cmd, stdin=sp.PIPE, stdout=sp.PIPE) as proc:
        try:
            host.frames(opts, proc, device, "wgpu", "wgpu-hardware", "", perf_counter_ns())
        finally:
            proc.stdin.close()
        assert proc.wait() == 0, cmd
    paths = [(cpu/f"f{i:06d}.{fmt}", gpu/f"f{i:06d}.{fmt}") for i in frames]
    assert len({g.read_bytes() for _, g in paths}) == len(frames)
    print(label, fmt, end=" ")
    return paths


def check(device, tmp):
    def pair(label, flags, fmt="pfm", film=FILM, **kwargs):
        return render_pair(device, tmp, film, label, flags, fmt, **kwargs)

    for name in PASSES.split():
        flags = DIRECT+" --pass "+name
        compare_rgba(*pair(name, flags, "png")[0])
        if name != "object":
            compare_linear(*pair(name, flags)[0])
    direct = compare_linear(*pair("direct", DIRECT)[0], 0.002)
    compare_linear(*pair("panorama", DIRECT, frames=(1,))[0], 0.002)
    indirect = compare_linear(*pair("indirect", INDIRECT)[0], 0.03)
    assert all(y-x > 0.02 for x, y in zip(direct, indirect)), (direct, indirect)
    compare_rgba(*pair("indirect", INDIRECT, "png")[0], 2.5, 1, partial=True)
    moving = "--spp 4 --bounces 2"
    compare_rgba(*pair("crop", moving+" --crop 16,8,56,44", "png")[0], 2.5)
    for paths in pair("sequence", moving, "png", frames=(0, 1, 2)):
        compare_rgba(*paths, 3.5)
    # Diffuse light crosses a blind's shadow on the candle but cannot
    # jump across an air gap. Exercise the four-, two- and one-tap kernels.
    wax = "examples/game/wax"
    solid = pair("opaque", DIRECT+" --set scatter=0", film=wax)[0]
    compare_linear(*solid)
    for n in (1, 2, 4):
        soft = pair(f"wax{n}", f"--spp {n} --bounces 1 --exact", film=wax)[0]
        compare_linear(*soft)
        if n == 1:
            hard = linear(solid[1])[1]
            scattered = linear(soft[1])[1]
            assert sum(abs(a-b) > 0.01 for a, b in zip(hard, scattered)) > 50
    for paths in pair("uv", DIRECT, film="gpu_preview", frames=(0, 5, 14)):
        compare_linear(*paths)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-gpu", action="store_true")
    args = parser.parse_args()
    if find_spec("wgpu"):
        from webgpu.device import Device, devices
        if any(not adapter["software"] for adapter in devices()):
            with Device("auto") as device, tempfile.TemporaryDirectory(dir="build") as directory:
                assert not device.info["software"]
                print("WebGPU parity on", device.info["renderer"])
                check(device, Path(directory))
            print("WebGPU parity checks passed")
            return
    if args.require_gpu:
        sys.exit("No hardware WebGPU adapter available")
    print("Skipping WebGPU image comparisons, no hardware adapter available")


if __name__ == "__main__":
    main()
