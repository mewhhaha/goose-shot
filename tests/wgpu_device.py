"""Real-GPU tests for engine/webgpu/device.py against engine/webgpu/preview.wgsl."""

import inspect
import json
import math
from pathlib import Path
import struct
import sys
import threading
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "engine/webgpu"))

try:
    import wgpu
except ImportError:
    print("skipping WebGPU device tests (wgpu unavailable)")
    sys.exit(0)

import device as webgpu_device
from device import Device, devices

GGX = struct.pack("<2f", 0.5, 0.5) * 784


def make_settings(w=16, h=12, spp=1, bounces=1, *, lights=1, suns=0,
                  textures=9, nodes=1, triangles=1, sky=(0.1, 0.2, 0.3)):
    params = struct.pack("<16I", w, h, spp, bounces, 0, 0, w, 1, 0, 0,
                         lights, suns, textures, nodes, triangles, 0)
    env = struct.pack("<8f", *sky, 0, 0, 1, 0, 0)
    cam = struct.pack("<20f", 0, 0, 2, 16, 0, 0, -1, 1, 1, 0, 0, w / 2, 0, 1, 0, h / 2, 0.01, 100, 0, 0)
    light = struct.pack("<28f", 0.5, 0.5, 2, 0, 12, 10, 8, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -1, 0, *([0] * 8))
    sun = struct.pack("<16f", 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 1, 1, 0)
    return params + GGX + env + cam * spp + light * lights + sun * suns


def make_scene(w=16, h=12, spp=1, bounces=1, *, sky=(0.1, 0.2, 0.3), albedo=(0.8, 0.4, 0.2),
               emission=(0.05, 0.1, 0.15), texel=None, tri_x=0.0, extra_verts=0):
    verts = struct.pack("<16f", 0, 0, 1, 0, 0.5, 0.5, 0.5, 0.5, 1, 1, 1, 1, 0, 0, 0, 0) * (3 + extra_verts)
    faces = struct.pack("<5I3f", 0, 1, 2, 0, 1, 0, 0, 1)
    nodes = struct.pack("<6f2I", tri_x - 0.1, -2.1, -0.1, tri_x + 3.1, 2.1, 0.1, 1, 1)
    tris = struct.pack("<9fI", tri_x, -2, 0, 3, 0, 0, 0, 4, 0, 0)
    mat = struct.pack("<36f", *albedo, 0.5, *emission, 0, 0.04, 0, 0.1, 0, 1, 1, 0, 0, 1, 0, 1, -1,
                      1 if texel else 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 0, 1, 1, 1, 0)
    tex_meta = struct.pack("<16f", 0, 1, 1, 0, 10497, 10497, 9728, *([0] * 9)) if texel else b""
    sections = (make_settings(w, h, spp, bounces, sky=sky), verts, faces, nodes, tris,
                mat + tex_meta, struct.pack("<3f", *texel) if texel else b"")
    return struct.pack("<7I", *(len(s) for s in sections)) + b"".join(sections), sections


def make_update(patches):
    return struct.pack("<14I", *(x for off, b in patches for x in (off, len(b)))) + b"".join(b for _, b in patches)


def small_plate(ortho, axis):
    # Two triangles share the diagonal of a 2 mm by 1.6 mm rectangle.
    # Seen obliquely from 2 m, its edges lie 68.4 pixels from the
    # centre (within 0.03 pixels in perspective). No sample is marginal.
    def rotate(x, y, z):
        v = (x, y, z)
        return v[axis:] + v[:axis]

    w = 161
    settings = bytearray(make_settings(w, w, lights=0, triangles=2))
    struct.pack_into("<II", settings, 32, 1, 1)  # transparent albedo pass
    focal = 85500 if ortho else 171000
    struct.pack_into("<20f", settings, webgpu_device.SETTINGS_FIXED,
                     *rotate(-1.2, 0, 1.6), focal, *rotate(0.6, 0, -0.8), ortho,
                     *rotate(0.8, 0, 0.6), 80, *rotate(0, 1, 0), 80, 0.01, 100, 0, 0)
    _, blocks = make_scene(extra_verts=1)
    x, y = 0.001, 0.0008
    faces = b"".join(struct.pack("<5I3f", *indices, 0, 1, *rotate(0, 0, 1))
                     for indices in [(1, 2, 0), (3, 0, 2)])
    bounds = struct.pack("<6f2I", *rotate(-2*x, -2*x, -0.01*x), *rotate(2*x, 2*x, 0.01*x), 1, 2)
    triangles = b"".join(struct.pack("<9fI", *rotate(d*x, -d*y, 0), *rotate(0, 2*d*y, 0),
                                     *rotate(-2*d*x, 0, 0), i) for i, d in enumerate((1, -1)))
    sections = (settings, blocks[1], faces, bounds, triangles, blocks[5], blocks[6])
    return struct.pack("<7I", *map(len, sections)) + b"".join(sections)


def check_shared_edges(dev):
    for ortho in (True, False):
        for axis in range(3):
            image, _ = dev.draw(small_plate(ortho, axis))
            samples = memoryview(image).cast("f")[3::4]
            # Check every pixel, including both sides of the silhouette.
            holes = spill = 0
            for i, value in enumerate(samples):
                distance = max(abs(i % 161 - 80), abs(i // 161 - 80))
                holes += distance <= 68 and value != 1
                spill += distance > 68 and value != 0
            assert holes == spill == 0, (ortho, axis, holes, spill)

        # A front-facing triangle at depth 3 fills this smaller view.
        # Clip just one float32 step on either side. Rounding the depth
        # independently per pixel can reveal geometry behind the plate.
        packet = bytearray(make_scene(w=17, h=17, tri_x=-0.75)[0])
        header = webgpu_device.LENGTHS.size
        struct.pack_into("<II", packet, header + 32, 3, 1)  # transparent depth pass
        struct.pack_into("<20f", packet, header + webgpu_device.SETTINGS_FIXED,
                         0, 0, 3, 48 if ortho else 144, 0, 0, -1, ortho,
                         1, 0, 0, 8, 0, 1, 0, 8, 3 - 2**-22, 3 + 2**-22, 0, 0)
        depth, _ = dev.draw(packet)
        assert all(z == 3 and hits == 1 for z, _, _, hits in struct.iter_unpack("<4f", depth))


def expect(exc, fn, *args):
    try:
        fn(*args)
    except exc as err:
        return err
    raise AssertionError(f"expected {exc.__name__}")


def check_stats(st, up_b, rd_b):
    assert json.dumps(st) and st["upload_bytes"] == up_b and st["read_bytes"] == rd_b
    assert st["peak_device_bytes"] >= st["device_bytes"] >= rd_b
    assert all(isinstance(st[k], (int, float)) and st[k] >= 0 for k in ("upload_ms", "draw_ms", "read_ms"))


class _Stub:
    limits = {"max-storage-buffers-per-shader-stage": 8, "max-compute-workgroup-size-x": 256,
              "max-compute-workgroup-size-y": 256, "max-compute-workgroup-size-z": 64,
              "max-compute-invocations-per-workgroup": 256, "max-compute-workgroups-per-dimension": 65535}

    def __init__(self, device, driver, atype, api):
        self.info = {"vendor": "Stub", "device": device, "description": driver,
                     "adapter_type": atype, "backend_type": api}

    def request_device_sync(self):
        raise RuntimeError("stub open failure")


def test_selection():
    listed = list(devices())
    assert json.dumps(listed)
    for i, d in enumerate(listed):
        assert d["index"] == i and isinstance(d["software"], bool) and d["renderer"] and d["api"]

    assert webgpu_device.SHADER == (ROOT / "engine/webgpu/preview.wgsl").resolve()
    assert list(inspect.signature(Device.__init__).parameters) == ["self", "choice"]
    for bad in ("cpu", "", "-1", "1.5", "\u0660", 0, None):
        expect(ValueError, Device, bad)
    expect(RuntimeError, Device, str(len(listed) + 10))

    sw_only = [_Stub("llvmpipe", "Mesa", "CPU", "Vulkan"), _Stub("SwiftShader", "G", "Unknown", "OpenGLES")]
    with patch.object(wgpu.gpu, "enumerate_adapters_sync", return_value=sw_only):
        assert all(d["software"] for d in devices())
        expect(RuntimeError, Device, "auto")
        expect(ValueError, Device, "0")
        assert "stub open failure" in str(expect(RuntimeError, Device, "software"))

    real_hw = next((a for i, a in enumerate(wgpu.gpu.enumerate_adapters_sync())
                    if not listed[i]["software"] and listed[i]["api"] not in webgpu_device.BAD_APIS), None)
    if any(d["software"] for d in listed):
        with Device("software") as dev:
            assert dev.info["software"] and len(dev.draw(make_scene(w=8, h=8)[0])[0]) == 1024
            check_shared_edges(dev)
            print("WebGPU software shared-edge draws passed")
    else:
        expect(RuntimeError, Device, "software")
    if real_hw is None:
        print("Skipping WebGPU hardware draws, no hardware adapter available")
        return None
    with patch.object(webgpu_device, "SHADER", ROOT / "engine/webgpu/_missing.wgsl"):
        expect(FileNotFoundError, Device, "auto")
    mixed = [_Stub("Broken GL", "3.3", "Unknown", "OpenGL"), _Stub("lavapipe", "Mesa", "CPU", "Vulkan"), real_hw]
    with patch.object(wgpu.gpu, "enumerate_adapters_sync", return_value=mixed):
        expect(ValueError, Device, "1")
        with Device("auto") as dev:
            assert dev.info["index"] == 2 and not dev.info["software"]

    return listed


def test_draw_update_and_validation(listed):
    with Device("auto") as dev:
        assert dev.info == listed[dev.info["index"]] and not dev.info["software"]
        check_shared_edges(dev)
        pkt0, sec0 = make_scene(w=16, h=12)
        u0 = make_update([(0, sec0[0])] + [(0, b"")] * 6)
        expect(RuntimeError, dev.update, u0)

        raw0, st0 = dev.draw(pkt0)
        check_stats(st0, len(pkt0) - 28 + 12, 16 * 12 * 16)
        miss, hit = struct.unpack_from("<4f", raw0, (6 * 16 + 2) * 16), struct.unpack_from("<4f", raw0, (6 * 16 + 12) * 16)
        assert all(math.isclose(a, b, abs_tol=1e-5) for a, b in zip(miss, (0.1, 0.2, 0.3, 0.0))) and hit[3] == 1.0 and hit[0] > 0.2

        # Reuse across identical shapes (bytearray + sliced memoryview), grow + shrink without stale texels.
        ids = (id(dev.pipeline), id(dev.bind_group), tuple(id(b) for b in dev.buffers), id(dev.readback))
        raw1, _ = dev.draw(bytearray(make_scene(w=16, h=12, sky=(0.4, 0.5, 0.6))[0]))
        assert (id(dev.pipeline), id(dev.bind_group), tuple(id(b) for b in dev.buffers), id(dev.readback)) == ids
        assert math.isclose(struct.unpack_from("<4f", raw1, (6 * 16 + 2) * 16)[0], 0.4, abs_tol=1e-5)
        assert dev.draw(memoryview(b"xx" + pkt0 + b"yy")[2:2 + len(pkt0)])[0] == raw0 and id(dev.bind_group) == ids[1]

        pkt_tex, _ = make_scene(w=16, h=12, texel=(0.25, 0.5, 1.0), extra_verts=4)
        check_stats(dev.draw(pkt_tex)[1], len(pkt_tex) - 28, 16 * 12 * 16)
        grown = (tuple(id(b) for b in dev.buffers), id(dev.readback))
        assert dev.draw(pkt0)[0] == raw0 and (tuple(id(b) for b in dev.buffers), id(dev.readback)) == grown

        # Partial updates: settings-only, geometry+BVH+material+texel animation subranges, and valid resize.
        dev.draw(pkt_tex)
        bg_id = id(dev.bind_group)
        pkt_sky, sec_sky = make_scene(w=16, h=12, sky=(0.7, 0.2, 0.9), texel=(0.25, 0.5, 1.0), extra_verts=4)
        raw_u_sky, st_u_sky = dev.update(make_update([(0, sec_sky[0])] + [(0, b"")] * 6))
        check_stats(st_u_sky, len(sec_sky[0]), 16 * 12 * 16)
        assert id(dev.bind_group) == bg_id

        pkt_anim, sec_anim = make_scene(w=16, h=12, sky=(0.3, 0.6, 0.1), emission=(0.5, 0.25, 0.75),
                                        texel=(1.0, 0.25, 0.5), tri_x=0.25, extra_verts=4)
        raw_u_anim, st_u_anim = dev.update(make_update([
            (0, sec_anim[0]), (0, b""), (0, b""), (0, sec_anim[3][:24]),
            (0, sec_anim[4][:12]), (16, sec_anim[5][16:32]), (0, sec_anim[6]),
        ]))
        check_stats(st_u_anim, len(sec_anim[0]) + 64, 16 * 12 * 16)

        pkt_rsz, sec_rsz = make_scene(w=20, h=10, sky=(0.3, 0.6, 0.1), emission=(0.5, 0.25, 0.75),
                                      texel=(1.0, 0.25, 0.5), tri_x=0.25, extra_verts=4)
        raw_u_rsz, st_u_rsz = dev.update(make_update([(0, sec_rsz[0])] + [(0, b"")] * 6))
        check_stats(st_u_rsz, len(sec_rsz[0]), 20 * 10 * 16)
        assert raw_u_sky == dev.draw(pkt_sky)[0] and raw_u_anim == dev.draw(pkt_anim)[0] and raw_u_rsz == dev.draw(pkt_rsz)[0]

        # Negative draw & update validation (rejected before upload; prior state stays usable).
        s_short = make_settings(spp=2)[:len(sec0[0])]
        bad_draws = [
            b"", b"\x00" * 27, pkt0[:-1], pkt0 + b"\x00", memoryview(bytes(256))[::2],
            struct.pack("<7I", 64, 192, 32, 32, 40, 144, 0) + b"\x00" * 440,
            struct.pack("<7I", len(s_short), *(len(x) for x in sec0[1:])) + s_short + b"".join(sec0[1:]),
            make_scene(w=0)[0], make_scene(w=8193, h=1)[0], make_scene(w=8192, h=1025)[0],
            make_scene(spp=0)[0], make_scene(spp=65)[0], make_scene(bounces=0)[0], make_scene(bounces=13)[0],
            struct.pack("<7I", len(sec0[0]), (128 << 20) + 64, 32, 32, 40, 144, 0),
            struct.pack("<7I", len(sec0[0]), 128 << 20, 128 << 20, 128 << 20, 40, 144, 0),
            struct.pack("<7I", len(sec0[0]), len(sec0[1]), 64, len(sec0[3]), 40, len(sec0[5]), 0)
            + sec0[0] + sec0[1] + sec0[2] * 2 + sec0[3] + sec0[4] + sec0[5],
        ] + [struct.pack("<7I", len(bs), *(len(x) for x in sec0[1:])) + bs + b"".join(sec0[1:])
             for bs in (make_settings(lights=200, suns=60), make_settings(textures=18), make_settings(textures=5),
                        make_settings(nodes=2), make_settings(triangles=2))]
        for bad in bad_draws:
            expect(ValueError, dev.draw, bad)

        dev.draw(pkt0)
        for bad in (
            b"", b"\x00" * 55, u0[:-4], u0 + b"\x00" * 4, make_update([(0, b"")] * 7),
            make_update([(4, sec0[0][4:])] + [(0, b"")] * 6),
            make_update([(0, sec0[0] + b"\x00" * 16)] + [(0, b"")] * 6),
            make_update([(0, sec0[0]), (2, b"\x00" * 4)] + [(0, b"")] * 5),
            make_update([(0, sec0[0]), (0, b"\x00" * 2)] + [(0, b"")] * 5),
            make_update([(0, sec0[0]), (len(sec0[1]), b"\x00" * 4)] + [(0, b"")] * 5),
            struct.pack("<14I", 0, len(sec0[0]), 0xFFFFFFFC, 16, *([0] * 10)) + sec0[0] + b"\x00" * 16,
            make_update([(0, sec0[0])] + [(0, b"")] * 5 + [(0, b"\x00" * 12)]),
            make_update([(0, make_settings(w=0))] + [(0, b"")] * 6),
            make_update([(0, make_settings(nodes=2))] + [(0, b"")] * 6),
        ):
            expect(ValueError, dev.update, bad)
        assert dev.update(u0)[0] == raw0

        with Device(str(dev.info["index"])) as peer:
            assert peer.info == dev.info and peer.draw(pkt0)[0] == raw0
        assert dev.draw(pkt0)[0] == raw0

    dev.close()
    expect(RuntimeError, dev.draw, pkt0)
    expect(RuntimeError, dev.update, u0)


def test_errors_and_invalidation():
    with patch.object(Path, "read_text", return_value="@compute @workgroup_size(8,8,1) fn main() { bad !! }"):
        expect((RuntimeError, wgpu.GPUError), Device, "auto")

    pkt, sec = make_scene(w=16, h=12)
    u_ok = make_update([(0, sec[0])] + [(0, b"")] * 6)
    with Device("auto") as dev:
        dev.draw(pkt)
        orig_prepare = dev._prepare

        def inject_err(shape):
            cap = orig_prepare(shape)
            t = threading.Thread(target=wgpu.logger.error, args=("simulated mid-update GPU error",))
            t.start()
            t.join()
            return cap

        with patch.object(dev, "_prepare", side_effect=inject_err):
            assert "simulated mid-update GPU error" in str(expect(RuntimeError, dev.update, u_ok))
        expect(RuntimeError, dev.update, u_ok)  # Failed update must invalidate state until a full draw.
        assert len(dev.draw(pkt)[0]) == 16 * 12 * 16 and len(dev.update(u_ok)[0]) == 16 * 12 * 16

    with Device("auto") as dev:
        dev.device.destroy()
        expect((RuntimeError, wgpu.GPUError), dev.draw, pkt)


def main():
    listed = test_selection()
    if listed is None:
        return
    test_draw_update_and_validation(listed)
    test_errors_and_invalidation()
    hw = sum(1 for d in listed if not d["software"])
    print(f"wgpu device tests passed ({len(listed)} adapters: {hw} hardware, {len(listed) - hw} software)")


if __name__ == "__main__":
    main()
