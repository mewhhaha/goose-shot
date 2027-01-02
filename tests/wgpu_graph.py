"""Hardware WebGPU parity, fallback control, and wire validation for shader graphs and wear layers."""

import argparse
from importlib.util import find_spec
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "engine"))

DIRECT = ["--size", "160x90", "--spp", "1", "--bounces", "1", "--seed", "191", "--exact"]
MULTI = ["--size", "160x90", "--spp", "4", "--bounces", "2", "--seed", "191"]
SETTINGS_FIXED = 6368
LENGTHS = struct.Struct("<7I")
PARAMS = struct.Struct("<16I")


def read_pfm(path):
    magic, dims, scale, data = path.read_bytes().split(b"\n", 3)
    assert magic == b"PF" and float(scale) < 0, path
    w, h = map(int, dims.split())
    return (w, h), struct.unpack(f"<{w * h * 3}f", data)


def compare_pfm(label, cpu_path, gpu_path, mae_limit=1e-4, outlier_limit=12):
    s_cpu, a = read_pfm(cpu_path)
    s_gpu, b = read_pfm(gpu_path)
    assert s_cpu == s_gpu, (label, s_cpu, s_gpu)
    diffs = [abs(x - y) for x, y in zip(a, b)]
    mae = sum(diffs) / len(diffs)
    peak = max(diffs)
    outliers = sum(max(diffs[i:i + 3]) > 1e-3 for i in range(0, len(diffs), 3))
    print(f"{label:28s} mae={mae:.7f} max={peak:.6f} >1e-3={outliers}", flush=True)
    assert mae < mae_limit, (label, mae, peak)
    if mae_limit <= 1e-4:
        assert outliers <= outlier_limit, (label, outliers, peak)
    else:
        for c in range(3):
            bias = abs(sum(a[c::3]) - sum(b[c::3])) * 3 / len(a)
            assert bias < min(mae_limit / 2, 0.01), (label, c, bias)
    return a, b


def run_shot(args, env, check=True):
    res = sp.run([str(ROOT / "goose-shot"), *args], cwd=ROOT, env=env, capture_output=True, text=True)
    if check:
        assert res.returncode == 0, (args, res.stderr, res.stdout)
    return res


def parse_events(stdout):
    return [json.loads(line) for line in stdout.splitlines() if line.strip().startswith("{")]


def check_pair(tmp, env, label, film, extra, flags=DIRECT, mae_limit=1e-4, outlier_limit=12):
    cpu_p, gpu_p = tmp / f"{label}_cpu.pfm", tmp / f"{label}_gpu.pfm"
    res = run_shot([film, "--gpu", "--preview-json", *flags, *extra, "--still", str(gpu_p)], env)
    frames = [e for e in parse_events(res.stdout) if e.get("event") == "frame"]
    assert len(frames) == 1 and frames[0]["backend"] == "wgpu-hardware" and frames[0]["gpu_draws"] >= 1, (label, frames)
    run_shot([film, "--cpu", *flags, *extra, "--still", str(cpu_p)], env)
    return compare_pfm(label, cpu_p, gpu_p, mae_limit=mae_limit, outlier_limit=outlier_limit)


def check_sequence(tmp, env, label, film, frames_arg, frame_ids, expect_partial=False):
    cpu_d, gpu_d = tmp / f"{label}_cpu", tmp / f"{label}_gpu"
    res = run_shot([film, "--gpu", "--preview-json", *DIRECT, "--at", frames_arg,
                    "--format", "pfm", "--stills", str(gpu_d)], env)
    events = [e for e in parse_events(res.stdout) if e.get("event") == "frame"]
    assert len(events) == len(frame_ids), (label, events)
    assert all(e["backend"] == "wgpu-hardware" and e["gpu_draws"] >= 1 for e in events), (label, events)
    if expect_partial:
        assert events[1]["upload_bytes"] < events[0]["upload_bytes"], (label, events[0]["upload_bytes"], events[1]["upload_bytes"])
    run_shot([film, "--cpu", *DIRECT, "--at", frames_arg, "--format", "pfm", "--stills", str(cpu_d)], env)
    rendered = set()
    for fid in frame_ids:
        gp, cp = gpu_d / f"f{fid:06d}.pfm", cpu_d / f"f{fid:06d}.pfm"
        compare_pfm(f"{label}[f{fid}]", cp, gp)
        rendered.add(gp.read_bytes())
    assert len(rendered) == len(frame_ids), f"{label} frames did not animate"


def check_controls(tmp, env):
    controls = [
        (1, "shader graph exceeds 16 WebGPU registers"),
        (2, "alpha blending uses CPU"),
    ]
    for mode, reason in controls:
        auto_p, cpu_p, gpu_p = tmp / f"m{mode}_auto.pfm", tmp / f"m{mode}_cpu.pfm", tmp / f"m{mode}_gpu.pfm"
        extra = ["--at", "f0", "--set", f"mode={mode}"]
        res_auto = run_shot(["tests/wgpu_graph.goose", "--preview-json", *DIRECT, *extra, "--still", str(auto_p)], env)
        frames = [e for e in parse_events(res_auto.stdout) if e.get("event") == "frame"]
        assert len(frames) == 1 and frames[0]["backend"] == "cpu" and reason in frames[0].get("reason", ""), frames
        run_shot(["tests/wgpu_graph.goose", "--cpu", *DIRECT, *extra, "--still", str(cpu_p)], env)
        assert auto_p.read_bytes() == cpu_p.read_bytes(), f"mode={mode} auto fallback diverged from CPU"
        res_gpu = run_shot(["tests/wgpu_graph.goose", "--gpu", *DIRECT, *extra, "--still", str(gpu_p)], env, check=False)
        assert res_gpu.returncode != 0 and reason in res_gpu.stderr and not gpu_p.exists(), (mode, res_gpu.stderr)
        print(f"control mode={mode}                cpu-fallback + strict --gpu reject OK ({reason})", flush=True)


def locate_graph_section(raw):
    sizes = LENGTHS.unpack_from(raw, 0)
    offsets = []
    off = LENGTHS.size
    for sz in sizes:
        offsets.append(off)
        off += sz
    params = PARAMS.unpack_from(raw, offsets[0])
    tex_off = params[12]
    mat_count = tex_off // 9
    graph_base = int(struct.unpack_from("<f", raw, offsets[0] + SETTINGS_FIXED - 8)[0])
    tex_count = (graph_base - tex_off) // 4
    map_vec4s = sizes[5] // 16
    return sizes, offsets, tex_off, mat_count, tex_count, graph_base, map_vec4s


def mutate_f32(raw, byte_off, value):
    buf = bytearray(raw)
    struct.pack_into("<f", buf, byte_off, value)
    return bytes(buf)


def build_bad_packets(graph_pkt, wear_pkt):
    bad = []
    _, off_g, tex_off_g, mat_c_g, _, gb_g, maps_g = locate_graph_section(graph_pkt)
    # 1-4: Bad panorama.z (graph_base) values.
    pan_z = off_g[0] + SETTINGS_FIXED - 8
    bad.append(("non-int graph_base", mutate_f32(graph_pkt, pan_z, gb_g + 0.5)))
    bad.append(("negative graph_base", mutate_f32(graph_pkt, pan_z, -1.0)))
    bad.append(("misaligned graph_base", mutate_f32(graph_pkt, pan_z, float(tex_off_g + 1))))
    bad.append(("oob graph_base", mutate_f32(graph_pkt, pan_z, float(maps_g + 4))))

    finish = off_g[0] + SETTINGS_FIXED + 72
    for invalid in (float("nan"), -1.0, gb_g + 0.5, gb_g + 1):
        bad.append(("bad finish section", mutate_f32(graph_pkt, finish, invalid)))

    for invalid in (float("nan"), -1.0, gb_g + 0.5, gb_g + 1):
        bad.append(("bad optics section", mutate_f32(graph_pkt, finish+4, invalid)))

    # Find first positive (shader graph) entry in graph_pkt.
    g_entry_idx, g_rel = None, None
    for mi in range(mat_c_g):
        e = int(struct.unpack_from("<f", graph_pkt, off_g[5] + gb_g * 16 + mi * 4)[0])
        if e > 0:
            g_entry_idx, g_rel = mi, e
            break
    assert g_entry_idx is not None
    entry_byte = off_g[5] + gb_g * 16 + g_entry_idx * 4
    rec_byte = off_g[5] + (gb_g + g_rel) * 16
    count = int(struct.unpack_from("<f", graph_pkt, rec_byte)[0])

    bad.append(("oob graph entry", mutate_f32(graph_pkt, entry_byte, float(maps_g))))
    bad.append(("table-overlap graph entry", mutate_f32(graph_pkt, entry_byte, 1.0)))
    bad.append(("zero graph op count", mutate_f32(graph_pkt, rec_byte, 0.0)))
    bad.append(("excess graph op count", mutate_f32(graph_pkt, rec_byte, 97.0)))
    bad.append(("oob output register", mutate_f32(graph_pkt, rec_byte + 16, 16.0)))
    bad.append(("invalid graph opcode", mutate_f32(graph_pkt, rec_byte + 32 + 12, 19.0)))
    bad.append(("oob dst register", mutate_f32(graph_pkt, rec_byte + 32 + 12, float(1 | (16 << 5)))))

    # Find an Op.Image instruction and a Const instruction in graph_pkt.
    img_off = const_off = None
    for k in range(count):
        inst_off = rec_byte + (2 + k) * 16
        code = int(struct.unpack_from("<f", graph_pkt, inst_off + 12)[0])
        op = code & 31
        if op == 6 and img_off is None:
            img_off = inst_off
        if op == 0 and const_off is None:
            const_off = inst_off
    assert img_off is not None and const_off is not None
    bad.append(("oob image texId", mutate_f32(graph_pkt, img_off + 4, 999.0)))
    bad.append(("nan graph constant", mutate_f32(graph_pkt, const_off, float("nan"))))

    # Find first negative (wear) entry in wear_pkt (which also has procedural local wear).
    _, off_w, _, mat_c_w, _, gb_w, maps_w = locate_graph_section(wear_pkt)
    w_local_rec = w_any_rec = None
    for mi in range(mat_c_w):
        e = int(struct.unpack_from("<f", wear_pkt, off_w[5] + gb_w * 16 + mi * 4)[0])
        if e < 0:
            at = off_w[5] + (gb_w - e) * 16
            flags = int(struct.unpack_from("<f", wear_pkt, at + 8)[0])
            if w_any_rec is None:
                w_any_rec = (mi, at)
            if (flags & 16) and w_local_rec is None:
                w_local_rec = (mi, at)
    assert w_any_rec is not None and w_local_rec is not None
    _, w_at = w_any_rec
    bad.append(("oob wear exposed mat", mutate_f32(wear_pkt, w_at, float(mat_c_w))))
    bad.append(("invalid wear flags", mutate_f32(wear_pkt, w_at + 8, 32.0)))
    bad.append(("invalid wear amount", mutate_f32(wear_pkt, w_at + 12, 1.5)))
    # Set vertex flag (8) while leaving nonzero texture slot (1.0).
    buf = bytearray(wear_pkt)
    struct.pack_into("<ff", buf, w_at + 4, 1.0, 8.0)
    bad.append(("vertex wear with texture", bytes(buf)))
    # Copy the local wear header near the end of maps so at+2 <= maps < at+5.
    l_mi, l_at = w_local_rec
    bad_local = bytearray(wear_pkt)
    trunc_rel = maps_w - gb_w - 3
    trunc_byte = off_w[5] + (gb_w + trunc_rel) * 16
    bad_local[trunc_byte:trunc_byte + 32] = wear_pkt[l_at:l_at + 32]
    struct.pack_into("<f", bad_local, off_w[5] + gb_w * 16 + l_mi * 4, -float(trunc_rel))
    bad.append(("truncated local wear xform", bytes(bad_local)))
    return bad


def check_protocol_and_validators(tmp, env):
    from webgpu.device import Device

    packets = {}
    for label, film, extra in (
        ("aegis", "game/aegis", ["--at", "f12"]),
        ("enamel", "game/enamel", ["--at", "f0"]),
        ("wgpu_graph", "tests/wgpu_graph.goose", ["--at", "f0"]),
    ):
        gsp = tmp / f"{label}.gsp"
        pfm_g = tmp / f"{label}_pkt_gpu.pfm"
        pfm_c = tmp / f"{label}_pkt_cpu.pfm"
        run_shot(["gpu", film, "--save-packet", str(gsp), *DIRECT, *extra, "--still", str(pfm_g)], env)
        run_shot([film, "--cpu", *DIRECT, *extra, "--still", str(pfm_c)], env)
        raw = gsp.read_bytes()
        packets[label] = raw
        _, _, _, _, _, gb, _ = locate_graph_section(raw)
        assert gb > 0, f"{label} packet missing graph section"
        # Direct replay through Device.draw() must match CPU PFM.
        with Device("auto") as dev:
            out_bytes, stats = dev.draw(raw)
            assert stats["upload_bytes"] > 0 and len(out_bytes) == 160 * 90 * 16
        (w, h), ref = read_pfm(pfm_c)
        px = struct.unpack(f"<{w * h * 4}f", out_bytes)
        diffs = []
        for y in range(h):
            for x in range(w):
                gi = (y * w + x) * 4
                ci = ((h - 1 - y) * w + x) * 3
                for c in range(3):
                    diffs.append(abs(px[gi + c] - ref[ci + c]))
        mae = sum(diffs) / len(diffs)
        assert mae < 1e-4, (label, mae)
        print(f"packet replay {label:14s} bytes={len(raw)} graph_base={gb} mae={mae:.7f}", flush=True)

    bad_cases = build_bad_packets(packets["aegis"], packets["wgpu_graph"])
    with Device("auto") as dev:
        for desc, pkt in bad_cases:
            try:
                dev.draw(pkt)
            except ValueError:
                pass
            else:
                raise AssertionError(f"device.py accepted malformed packet: {desc}")
        # Device stays healthy after rejecting all malformed packets.
        out_ok, _ = dev.draw(packets["wgpu_graph"])
        assert len(out_ok) == 160 * 90 * 16
    print(f"device.py negative validation passed ({len(bad_cases)} malformed graph/wear packets rejected)", flush=True)

    if shutil.which("node"):
        valid_paths = [str(tmp / f"{k}.gsp") for k in ("aegis", "enamel", "wgpu_graph")]
        bad_dir = tmp / "bad_gsp"
        bad_dir.mkdir()
        bad_meta = []
        for idx, (desc, pkt) in enumerate(bad_cases):
            p = bad_dir / f"bad_{idx:02d}.gsp"
            p.write_bytes(pkt)
            bad_meta.append({"desc": desc, "path": str(p)})
        js = """
import fs from 'node:fs'
import { parsePacket } from './engine/webgpu/preview.mjs'
const cfg = JSON.parse(process.argv[1])
for (const p of cfg.valid) {
  const pkt = parsePacket(fs.readFileSync(p))
  if (pkt.width !== 160 || pkt.height !== 90) throw Error('bad dims for ' + p)
}
for (const item of cfg.bad) {
  let ok = false
  try { parsePacket(fs.readFileSync(item.path)) } catch { ok = true }
  if (!ok) throw Error('preview.mjs accepted malformed packet: ' + item.desc)
}
"""
        sp.run(["node", "--input-type=module", "-e", js, json.dumps({"valid": valid_paths, "bad": bad_meta})],
               cwd=ROOT, check=True)
        print(f"preview.mjs parsePacket validation passed (3 valid + {len(bad_cases)} malformed rejected)", flush=True)


def run_all(tmp, env):
    # Real example films (beauty + key material data passes).
    check_pair(tmp, env, "aegis beauty", "game/aegis", ["--at", "f12"])
    for p in ("albedo", "roughness", "metallic", "emission"):
        check_pair(tmp, env, f"aegis {p}", "game/aegis", ["--at", "f12", "--pass", p])
    check_sequence(tmp, env, "aegis seq", "game/aegis", "f0,f12", [0, 12], expect_partial=True)

    check_pair(tmp, env, "enamel beauty", "game/enamel", ["--at", "f0"])
    for p in ("albedo", "roughness", "metallic"):
        check_pair(tmp, env, f"enamel {p}", "game/enamel", ["--at", "f0", "--pass", p])

    check_pair(tmp, env, "breeze beauty", "game/breeze", ["--at", "f12"])
    check_pair(tmp, env, "breeze albedo", "game/breeze", ["--at", "f12", "--pass", "albedo"])
    check_sequence(tmp, env, "breeze seq", "game/breeze", "f0,f12", [0, 12])

    check_pair(tmp, env, "breakwater beauty", "game/breakwater", ["--at", "f24"])
    for p in ("albedo", "roughness", "metallic"):
        check_pair(tmp, env, f"breakwater {p}", "game/breakwater", ["--at", "f24", "--pass", p])

    check_pair(tmp, env, "splash beauty", "game/splash", ["--at", "f12"])
    for p in ("albedo", "roughness", "metallic"):
        check_pair(tmp, env, f"splash {p}", "game/splash", ["--at", "f12", "--pass", p])

    check_pair(tmp, env, "wayfinder glow beauty", "game/wayfinder", ["--at", "f0", "--set", "glow=1"])
    check_pair(tmp, env, "wayfinder glow emission", "game/wayfinder", ["--at", "f0", "--set", "glow=1", "--pass", "emission"])

    # Multi-bounce indirect lighting on both graph and wear films.
    check_pair(tmp, env, "aegis multi-bounce", "game/aegis", ["--at", "f12"], flags=MULTI, mae_limit=0.02)
    check_pair(tmp, env, "enamel multi-bounce", "game/enamel", ["--at", "f0"], flags=MULTI, mae_limit=0.02)

    # All 21 shader ops + all wear mask modes + kind-7 partial updates across f0,f1.
    check_sequence(tmp, env, "wgpu_graph seq", "tests/wgpu_graph.goose", "f0,f1", [0, 1], expect_partial=True)
    for p in ("albedo", "roughness", "metallic", "emission", "normal"):
        check_pair(tmp, env, f"wgpu_graph {p}", "tests/wgpu_graph.goose", ["--at", "f0", "--pass", p])

    check_pair(tmp, env, "all material sections", "tests/wgpu_graph.goose",
               ["--at", "f0", "--set", "mode=3"], flags=MULTI, mae_limit=0.002)
    check_controls(tmp, env)
    check_protocol_and_validators(tmp, env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-gpu", action="store_true")
    args = parser.parse_args()
    if find_spec("wgpu"):
        from webgpu.device import devices
        hw = [d for d in devices() if not d["software"]]
        if hw:
            tmp_root = ROOT / "build/tmp"
            tmp_root.mkdir(parents=True, exist_ok=True)
            env = dict(os.environ, TMPDIR=str(tmp_root))
            env.setdefault("SHOT_WORKER", "wgpu_graph")
            print("WebGPU graph/wear parity on", hw[0]["renderer"], flush=True)
            with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="wgpu-graph-") as directory:
                run_all(Path(directory), env)
            print("WebGPU graph and wear tests passed", flush=True)
            return
    if args.require_gpu:
        sys.exit("No hardware WebGPU adapter available")
    print("Skipping WebGPU graph tests, no hardware adapter available")


if __name__ == "__main__":
    main()
