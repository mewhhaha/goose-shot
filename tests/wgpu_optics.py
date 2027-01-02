"""Hardware WebGPU parity, layout, stripping and strict-fallback tests for physical transmission."""

import argparse
from importlib.util import find_spec
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess as sp
import sys
import tempfile
from unittest.mock import patch

from cli import run
from wgpu_parity import compare_linear, compare_rgba, render_pair

FILM = "wgpu_optics"
OPTICS_PASSES = "albedo normal roughness depth"


def check_packet_layout(device, tmp):
    gsp = tmp / "optics.gsp"
    render_pair(device, tmp, FILM, "layout", "--spp 2 --bounces 4",
                size="64x40", save_packet=gsp)
    raw = gsp.read_bytes()
    sizes = struct.unpack_from("<7I", raw, 0)
    off0 = 28
    params = struct.unpack_from("<16I", raw, off0)
    tex_off = params[12]
    assert tex_off % 9 == 0
    materials = tex_off // 9
    maps_vec4s = sizes[5] // 16
    assert (maps_vec4s - tex_off) % 4 == 0
    settings_off = off0 + 64 + 784 * 8
    panorama = struct.unpack_from("<4f", raw, settings_off + 16)
    cam0_clip = struct.unpack_from("<4f", raw, settings_off + 32 + 4 * 16)
    cam1_clip = struct.unpack_from("<4f", raw, settings_off + 32 + 9 * 16)
    assert panorama[2] == 0.0 and panorama[3] == 0.0, panorama
    assert cam0_clip[2] == 0.0 and cam1_clip[3] == 0.0, (cam0_clip, cam1_clip)
    optics_base = int(cam0_clip[3])
    assert cam0_clip[3] == float(optics_base) and tex_off <= optics_base < maps_vec4s
    assert (optics_base - tex_off) % 4 == 0
    assert maps_vec4s - optics_base == ((materials + 3) // 4) * 4
    if shutil.which("node"):
        sp.run(["node", "--input-type=module", "-e",
                f"import fs from 'node:fs'; import {{ parsePacket }} from './engine/webgpu/preview.mjs'; "
                f"parsePacket(fs.readFileSync({str(gsp)!r}));"], check=True)
    print("packet layout ok (materials", materials, "optics_base", optics_base, "maps_vec4s", maps_vec4s, ")", flush=True)


def check_fallbacks(tmp, exe):
    for frame, reason in [(2, "alpha blending"), (3, "material volumes"), (4, "material volumes")]:
        flags = ["--at", f"f{frame}", "--size", "64x40", "--spp", "2", "--bounces", "3"]
        cpu, auto, strict = tmp / f"fb{frame}-cpu.pfm", tmp / f"fb{frame}-auto.pfm", tmp / f"fb{frame}-strict.pfm"
        sp.run([exe, "--allow-files", ".", "--allow-fork", "--", *flags, "--still", str(cpu)],
               check=True, stdout=sp.PIPE)
        rejected = sp.run([sys.executable, "engine/host.py", exe, "--film-settings", "--gpu",
                           *flags, "--still", str(strict)], capture_output=True, text=True)
        assert rejected.returncode == 2 and reason in rejected.stderr and not strict.exists(), rejected.stderr
        report = sp.check_output([sys.executable, "engine/host.py", exe, "--film-settings", "--preview-json",
                                  *flags, "--still", str(auto)], text=True)
        lines = [json.loads(line) for line in report.splitlines()]
        setup, event = lines[0], lines[-1]
        assert setup["backend"] == "wgpu-hardware", setup
        assert event["backend"] == "cpu" and reason in event["reason"], event
        assert auto.read_bytes() == cpu.read_bytes()
    print("strict fallbacks (alpha_blend, absorbing volume, clear volume) passed", flush=True)


def check_stripped_shader(device):
    from webgpu.device import Device
    from wgpu_device import make_scene
    wgsl = Path("engine/webgpu/preview.wgsl").read_text(encoding="utf-8")
    stripped, count = re.subn(r"(?ms)^// begin optics\n.*?^// end optics\n", "", wgsl)
    assert count >= 1 and "// begin optics" not in stripped and "// end optics" not in stripped
    pkt, _ = make_scene(w=32, h=24, spp=2, bounces=3)
    full_out, _ = device.draw(pkt)
    with patch.object(Path, "read_text", return_value=stripped):
        with Device("auto") as bare:
            bare_out, _ = bare.draw(pkt)
    assert full_out == bare_out, "stripped shader diverged from full shader on opaque scene"
    print(f"stripped {count} optics shader regions cleanly with bit-exact opaque output", flush=True)


def check_real_films(device, tmp):
    compare_linear(*render_pair(device, tmp, "examples/game/solstice", "solstice-rough", "--spp 16 --bounces 4", size="192x108")[0], 0.002)
    compare_linear(*render_pair(device, tmp, "examples/game/solstice", "solstice-ideal", "--set ideal=1 --spp 16 --bounces 4", size="192x108")[0], 0.001)
    compare_linear(*render_pair(device, tmp, "tide", "tide-b2", "--spp 8 --bounces 2", size="192x108")[0], 0.002)
    compare_linear(*render_pair(device, tmp, "tide", "tide-b4", "--spp 8 --bounces 4", size="192x108")[0], 0.002)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-gpu", action="store_true")
    args = parser.parse_args()
    exe = "build/tests/" + FILM
    run(film=FILM)
    if find_spec("wgpu"):
        from webgpu.device import Device, devices
        if any(not adapter["software"] for adapter in devices()):
            with Device("auto") as device, tempfile.TemporaryDirectory(dir="build") as directory:
                tmp = Path(directory)
                assert not device.info["software"]
                print("WebGPU optics parity on", device.info["renderer"], flush=True)
                def pair(label, flags, fmt="pfm", frames=(0,)):
                    return render_pair(device, tmp, FILM, label, flags, fmt, frames, size="128x80")

                for name in OPTICS_PASSES.split():
                    compare_linear(*pair(name, f"--spp 1 --bounces 1 --exact --pass {name}")[0])
                b1 = compare_linear(*pair("direct-b1", "--spp 1 --bounces 1 --exact")[0], 0.001)
                b4 = compare_linear(*pair("optics-b4", "--spp 16 --bounces 4")[0], 0.005)
                b6 = compare_linear(*pair("optics-b6", "--spp 16 --bounces 6")[0], 0.005)
                assert all(y - x > 0.05 for x, y in zip(b1, b4)), (b1, b4)
                assert all(x > 0.1 for x in b4 + b6), (b4, b6)
                compare_rgba(*pair("optics-rgba", "--spp 8 --bounces 4", "png")[0], 2.0, 2, partial=True)
                for paths in pair("optics-seq", "--spp 8 --bounces 4", frames=(0, 1)):
                    compare_linear(*paths, 0.005)
                check_packet_layout(device, tmp)
                check_fallbacks(tmp, exe)
                check_stripped_shader(device)
                check_real_films(device, tmp)
            print("WebGPU optics checks passed")
            return
    if args.require_gpu:
        sys.exit("No hardware WebGPU adapter available")
    print("Skipping WebGPU optics hardware checks, no hardware adapter available")


if __name__ == "__main__":
    main()
