"""Playwright integration test for engine/webgpu/preview.mjs on real GSP1 packets."""

import argparse
import functools
import http.server
import os
from pathlib import Path
import shutil
import struct
import subprocess as sp
import tempfile
import threading

from playwright.sync_api import sync_playwright
from wgpu_texels import indexed

ROOT = Path(__file__).resolve().parents[1]
FLAGS = ["--size", "80x56", "--at", "f0", "--spp", "1", "--bounces", "1", "--exact"]
NO_GPU = ["--disable-gpu"]
SW_ARGS = ["--enable-unsafe-webgpu", "--enable-unsafe-swiftshader", "--use-gl=angle", "--use-angle=swiftshader"]
HW_ARGS = [
    "--enable-unsafe-webgpu", "--use-angle=vulkan", "--use-vulkan=native",
    "--disable-vulkan-surface", "--ignore-gpu-blocklist",
    "--enable-features=Vulkan", "--disable-features=VulkanFromANGLE",
]


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {
        **http.server.SimpleHTTPRequestHandler.extensions_map,
        ".mjs": "text/javascript; charset=utf-8", ".wgsl": "text/plain; charset=utf-8",
        ".gsp": "application/octet-stream", ".pfm": "application/octet-stream",
    }

    def do_GET(self):
        if self.path == "/__test__":
            body = b"<!doctype html><meta charset=utf-8><title>wgpu</title>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        super().do_GET()

    def log_message(self, *args):
        pass


def generate_fixture(stage, env, name="gpu_preview", flags=FLAGS):
    film = ROOT / "build/tests" / name
    if not film.is_file():
        film = ROOT / "build/workers" / env["SHOT_WORKER"] / name
        film.parent.mkdir(parents=True, exist_ok=True)
        sp.run(["./scripts/build", f"tests/{name}.goose", str(film)], cwd=ROOT, env=env, check=True)
    gsp, pfm = stage / f"{name}.gsp", stage / f"{name}.pfm"
    # Decline the first draw so one film run produces both the real packet and CPU reference.
    cmd = [str(film), "--allow-files", ".", "--allow-fork", "--", "--preview-link", "wgpu", *flags, "--still", str(pfm)]
    with sp.Popen(cmd, cwd=ROOT, env=env, stdin=sp.PIPE, stdout=sp.PIPE) as proc:
        sig, kind, _, size = struct.unpack("<4sIQQ", proc.stdout.read(24))
        assert sig == b"GSP1" and kind == 4
        gsp.write_bytes(proc.stdout.read(size))
        proc.communicate(b"\0", timeout=120)
        assert proc.returncode == 0 and pfm.is_file()
    return gsp, pfm


def run_browser(pw, url, args, body, payload):
    exe = os.getenv("CHROME_PATH")
    browser = pw.chromium.launch(headless=True, args=args, timeout=120000,
                                 **({"executable_path": exe} if exe else {}))
    try:
        page = browser.new_page()
        errors = []
        page.on("pageerror", lambda err: errors.append(str(err)))
        page.goto(f"{url}/__test__")
        result = page.evaluate(f"async (arg) => {{\n{COMMON_JS}\n{body}\n}}", payload)
        assert not errors, errors
        return result
    finally:
        browser.close()


COMMON_JS = """
const { openPreview } = await import('/engine/webgpu/preview.mjs')
const assert = (cond, msg) => { if (!cond) throw Error('ASSERT: ' + msg) }
const expectFail = async (fn, sub) => {
    let err
    try { await fn() } catch (e) { err = e }
    assert(err && err.message.toLowerCase().includes(sub), `expected "${sub}", got "${err?.message}"`)
}
const cpuFallback = (_, { width, height }) => {
    const px = new Float32Array(width * height * 4).fill(0.5)
    for (let i = 3; i < px.length; i += 4) px[i] = 1
    return px
}
"""

NO_GPU_BODY = """
const { gsp } = arg
await expectFail(() => openPreview({ device: 'gpu' }), 'no hardware')
await expectFail(() => openPreview({ device: 'hardware' }), 'no hardware')
await expectFail(() => openPreview({ device: 'cpu' }), 'fallback')
const auto = await openPreview({ fallback: cpuFallback })
assert(auto.info.backend === 'cpu' && auto.info.reason, 'auto falls back to cpu')
assert((await auto.replay(`/${gsp}`)).stats.backend === 'cpu', 'auto cpu replay')
auto.close()

// Adapter rejection must fail strict gpu and fall back to cpu in default auto mode.
const origReq = navigator.gpu.requestAdapter.bind(navigator.gpu)
navigator.gpu.requestAdapter = async () => { throw Error('adapter boom') }
try {
    await expectFail(() => openPreview({ device: 'gpu' }), 'adapter boom')
    const fb = await openPreview({ fallback: cpuFallback })
    assert(fb.info.backend === 'cpu' && fb.info.reason.includes('adapter boom'), 'auto adapter error fallback')
    fb.close()
} finally {
    navigator.gpu.requestAdapter = origReq
}

// Simulate failure after upload, when a WASM heap can already be reused.
if (arg.packed) {
    const encoded = new Uint8Array(await (await fetch(`/${arg.packed}`)).arrayBuffer())
    const saved = encoded.slice()
    const noop = () => {}
    const device = {
        limits: { maxBufferSize: 1<<27, maxStorageBufferBindingSize: 1<<27, maxComputeWorkgroupsPerDimension: 65535 },
        lost: new Promise(noop), addEventListener: noop, pushErrorScope: noop, popErrorScope: async () => null,
        createShaderModule: () => ({}), createBindGroupLayout: noop, createPipelineLayout: noop,
        createComputePipelineAsync: async ({ compute }) => {
            if (compute.constants.paletteImages) throw Error('palette compile failed')
        },
        queue: { writeBuffer: noop }, createBuffer: ({ size }) => ({ size, destroy: noop }),
        createBindGroup: noop, destroy: noop,
    }
    navigator.gpu.requestAdapter = async () => ({ info: { isFallbackAdapter: false }, requestDevice: async () => device })
    try {
        const fb = await openPreview({ fallback: (bytes, meta) => {
            assert(meta.reason === 'palette compile failed', meta.reason)
            assert(bytes.length === saved.length && bytes.every((v, i) => v === saved[i]), 'fallback packet changed')
            return cpuFallback(bytes, meta)
        } })
        const pending = fb.draw(encoded)
        encoded.fill(0)
        assert((await pending).stats.backend === 'cpu', 'palette failure should reach fallback')
        fb.close()
    } finally {
        navigator.gpu.requestAdapter = origReq
    }
}

// Missing navigator.gpu: hardware rejects (never software), auto/cpu use fallback.
const desc = Object.getOwnPropertyDescriptor(Navigator.prototype, 'gpu')
Object.defineProperty(navigator, 'gpu', { value: undefined, configurable: true })
try {
    await expectFail(() => openPreview({ device: 'gpu' }), 'not supported')
    await expectFail(() => openPreview({ device: 'hardware' }), 'not supported')
    const fb = await openPreview({ fallback: cpuFallback })
    assert(fb.info.backend === 'cpu' && fb.info.reason.includes('not supported'), 'auto missing navigator.gpu')
    fb.close()
    const explicitCpu = await openPreview({ device: 'cpu', fallback: cpuFallback })
    assert((await explicitCpu.replay(`/${gsp}`)).stats.backend === 'cpu', 'explicit cpu skips gpu')
    explicitCpu.close()
} finally {
    if (desc) Object.defineProperty(navigator, 'gpu', desc)
    else delete navigator.gpu
}
return { fallbackReason: auto.info.reason }
"""

GPU_BODY = """
const { gsp, pfm, mode } = arg
await expectFail(() => openPreview({ wgsl: 'fn main(){}' }), 'unsupported option')
if (mode === 'software') {
    await expectFail(() => openPreview({ device: 'gpu' }), 'no hardware')
    await expectFail(() => openPreview({ device: 'hardware' }), 'no hardware')
    const fb = await openPreview({ fallback: cpuFallback })
    assert(fb.info.backend === 'cpu' && (await fb.replay(`/${gsp}`)).stats.backend === 'cpu', 'auto skips software')
    fb.close()
}

const dev = await openPreview({ device: mode === 'hardware' ? 'gpu' : 'software' })
assert(dev.info.backend === (mode === 'hardware' ? 'wgpu-hardware' : 'wgpu-software'), `backend=${dev.info.backend}`)
const r0 = await dev.replay(`/${gsp}`)
const raw = await (await fetch(`/${gsp}`)).arrayBuffer()

const withWire = new Uint8Array(24 + raw.byteLength)
withWire.set([0x47, 0x53, 0x50, 0x31])
withWire.set(new Uint8Array(raw), 24)
await expectFail(() => dev.draw(withWire), '24-byte gsp1 header')
await expectFail(() => dev.draw(raw.slice(0, -4)), 'truncated')

// Unaligned WASM-style view overwritten synchronously after draw() proves sync upload + buffer reuse.
const heap = new ArrayBuffer(raw.byteLength + 11)
const view = new Uint8Array(heap, 3, raw.byteLength)
view.set(new Uint8Array(raw))
const pending = dev.draw(view)
view.fill(0)
const r1 = await pending
assert(r1.stats.reusedBuffers && r1.stats.reusedBindGroup, 'expected buffer and bind group reuse')
assert(r1.pixels.every((v, i) => v === r0.pixels[i]), 'reused pixels diverged')

async function difference(frame, pfm) {
    let maxRgb = 0, sumRgb = 0
    const bytes = new Uint8Array(await (await fetch(`/${pfm}`)).arrayBuffer())
    let nl = 0, off = 0
    while (nl < 3 && off < bytes.length) if (bytes[off++] === 10) nl++
    const ref = new Float32Array(bytes.slice(off).buffer)
    for (let y = 0; y < frame.height; y++) for (let x = 0; x < frame.width; x++) for (let c = 0; c < 3; c++) {
        const d = Math.abs(frame.pixels[(y * frame.width + x) * 4 + c] - ref[((frame.height - 1 - y) * frame.width + x) * 3 + c])
        if (d > maxRgb) maxRgb = d
        sumRgb += d
    }
    sumRgb /= frame.width * frame.height * 3
    return [maxRgb, sumRgb]
}
let maxRgb = 0, sumRgb = 0
if (pfm) {
    [maxRgb, sumRgb] = await difference(r0, pfm)
    assert(maxRgb < 1e-3 && sumRgb < 1e-5, `CPU parity failed: maxRgb=${maxRgb} meanRgb=${sumRgb}`)

    // The first indexed draw may compile a second pipeline. It must still
    // take ownership of transient WASM bytes before yielding to the caller.
    const encoded = new Uint8Array(await (await fetch(`/${arg.packed}`)).arrayBuffer())
    const pendingPalette = dev.draw(encoded)
    encoded.fill(0)
    const pendingRaw = dev.draw(raw)
    for (const result of await Promise.all([pendingPalette, pendingRaw])) {
        assert(result.pixels.every((v, i) => v === r0.pixels[i]), 'texture decoder changed pixels')
    }
}

if (arg.glass) {
    const [packet, reference] = arg.glass
    const bytes = new Uint8Array(await (await fetch(`/${packet}`)).arrayBuffer())
    const glass = dev.draw(bytes)
    bytes.fill(0) // The glass shader may still be compiling.
    const queued = dev.draw(raw)
    const [, error] = await difference(await glass, reference)
    assert(error < 0.005, `glass CPU parity failed: meanRgb=${error}`)
    const plain = await queued
    assert(plain.stats.pipelineMs === 0, 'did not reuse the original pipeline')
    assert(plain.pixels.every((v, i) => v === r0.pixels[i]), 'stale material features')
}

dev.close()
dev.dispose()
assert(dev.closed, 'device should report closed')
await expectFail(() => dev.draw(raw), 'closed')

// Mid-session hardware loss: auto falls back to CPU, strict gpu rejects.
let lossFallback = false
if (mode === 'hardware') {
    let captured = null
    const origReq = GPUAdapter.prototype.requestDevice
    GPUAdapter.prototype.requestDevice = async function (...args) {
        captured = await origReq.apply(this, args)
        return captured
    }
    try {
        const autoDev = await openPreview({ fallback: cpuFallback })
        assert((await autoDev.draw(raw)).stats.backend === 'wgpu-hardware', 'auto starts on hardware')
        captured.destroy()
        const recovered = await autoDev.draw(raw)
        assert(recovered.stats.backend === 'cpu' && recovered.stats.reason.toLowerCase().includes('lost'), 'auto loss fallback')
        assert((await autoDev.draw(raw)).stats.backend === 'cpu', 'stays on cpu after loss')
        autoDev.close()

        const strictDev = await openPreview({ device: 'gpu', fallback: cpuFallback })
        captured.destroy()
        await expectFail(() => strictDev.draw(raw), 'lost')
        strictDev.close()
        lossFallback = true
    } finally {
        GPUAdapter.prototype.requestDevice = origReq
    }
}

return {
    mode, backend: dev.info.backend, vendor: dev.info.vendor, arch: dev.info.architecture,
    size: `${r0.width}x${r0.height}`, ms: Number(r0.stats.totalMs.toFixed(1)),
    warmMs: Number(r1.stats.totalMs.toFixed(1)),
    // An external packet has no CPU reference. Zero would claim an exact match.
    maxRgb: pfm ? Number(maxRgb.toExponential(3)) : null,
    meanRgb: pfm ? Number(sumRgb.toExponential(3)) : null, lossFallback,
}
"""


def main():
    ap = argparse.ArgumentParser(description="Playwright WebGPU browser test for engine/webgpu/preview.mjs")
    ap.add_argument("--mode", choices=("software", "hardware", "all"), default="all")
    ap.add_argument("--require-hardware", action="store_true")
    ap.add_argument("--packet", default="", help="optional existing kind-4 .gsp payload to replay")
    args = ap.parse_args()

    worker = os.environ.get("SHOT_WORKER", "webqa31")
    tmp_root = ROOT / "build/tmp"
    tmp_root.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, SHOT_WORKER=worker, TMPDIR=str(tmp_root))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(ROOT)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_address[1]}"
    try:
        with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix=f"{worker}-") as td:
            stage = Path(td)
            glass = packed = None
            if args.packet:
                gsp, pfm = stage / "input.gsp", None
                shutil.copy2(args.packet, gsp)
            else:
                gsp, pfm = generate_fixture(stage, env)
                packet = stage / "indexed.gsp"
                packet.write_bytes(indexed(gsp.read_bytes()))
                packed = packet.relative_to(ROOT).as_posix()
                flags = ["--size", "80x56", "--at", "f0", "--spp", "4", "--bounces", "4"]
                glass = [p.relative_to(ROOT).as_posix()
                         for p in generate_fixture(stage, env, "wgpu_optics", flags)]
            gsp_rel = gsp.relative_to(ROOT).as_posix()
            pfm_rel = pfm.relative_to(ROOT).as_posix() if pfm else ""

            payload = {"gsp": gsp_rel, "pfm": pfm_rel, "glass": glass, "packed": packed}
            with sync_playwright() as pw:
                print("no-gpu:", run_browser(pw, url, NO_GPU, NO_GPU_BODY, payload), flush=True)
                if args.mode in ("software", "all"):
                    print("software:", run_browser(pw, url, SW_ARGS, GPU_BODY,
                                                   {**payload, "mode": "software"}), flush=True)
                if args.mode in ("hardware", "all"):
                    try:
                        print("hardware:", run_browser(pw, url, HW_ARGS, GPU_BODY,
                                                       {**payload, "mode": "hardware"}), flush=True)
                    except Exception as err:
                        if args.mode == "hardware" or args.require_hardware:
                            raise
                        print(f"hardware skipped ({err})", flush=True)
    finally:
        server.shutdown()
    print("WebGPU browser checks passed", flush=True)


if __name__ == "__main__":
    main()
