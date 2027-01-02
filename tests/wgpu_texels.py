"""Cross the 384-pixel break-even point at constant packet size."""
from importlib.util import find_spec
import struct


def indexed(data, texture_end=None):
    """Independent byte-level encoding of tiny test images for both WebGPU readers."""
    sizes = list(struct.unpack_from("<7I", data))
    prefix = bytearray(data[:len(data)-sizes[6]])
    flags = 28+15*4
    struct.pack_into("<I", prefix, flags, struct.unpack_from("<I", data, flags)[0] | 0x80000000)
    first = struct.unpack_from("<I", data, 28+12*4)[0]
    maps = 28+sum(sizes[:5])
    end = maps+texture_end*16 if texture_end is not None else len(prefix)
    out = bytearray()
    for entry in range(maps+first*16, end, 64):
        start, w, h, alpha = map(int, struct.unpack_from("<4f", data, entry))
        if alpha < 0:  # procedural
            continue
        assert alpha in (0, 1)
        struct.pack_into("<4f", prefix, entry, len(out)//12, w, h, alpha+2)
        for plane in range(alpha+1):
            values, codes = {}, []
            for p in range(w*h):
                offset = len(prefix)+12*(start+plane*w*h+p)
                rgb = struct.unpack_from("<3I", data, offset)
                codes.append(sum(values.setdefault(u, len(values)) << (8*i) for i, u in enumerate(rgb)))
            assert len(values) <= 256
            for u in values:
                out.extend(struct.pack("<3I", u, u, u))
            out.extend(bytes(12*(256-len(values))))
            out.extend(struct.pack(f"<{w*h}f", *codes))
            out.extend(bytes(-len(out) % 12))
    struct.pack_into("<I", prefix, 24, len(out))
    return bytes(prefix+out)


def test_device(choice):
    from wgpu_device import Device, make_scene, make_update
    opaque = {}
    with Device(choice) as dev:
        for alpha in (0, 1):
            for mode in (9728, 9729):
                _, sections = make_scene(w=56, h=48, tri_x=-1.5, texel=(1, 1, 1))
                settings, vertices, faces, nodes, triangles, maps, _ = map(bytearray, sections)
                struct.pack_into("<II", settings, 32, 1, 1)  # transparent albedo
                for i, xy in enumerate([(-0.2, 0), (1.3, 0), (0, 1.5)]):
                    struct.pack_into("<2f", vertices, i*64+16, *xy)
                struct.pack_into("<f", maps, 19*4, 0.45)
                struct.pack_into("<7f", maps, 36*4, 0, 24, 16, alpha, 10497, 33648, mode)
                texels = bytearray()
                for i in range(384):
                    v = i % 256
                    colors = (v, v, v) if i < 256 else (v, 255-v, 127)
                    texels.extend(struct.pack("<3f", *(c/255 for c in colors)))
                if alpha:
                    for i in range(384):
                        texels.extend(struct.pack("<3f", *([float(i%3 != 1)]*3)))
                parts = (settings, vertices, faces, nodes, triangles, maps, texels)
                sizes = [len(buf) for buf in parts]
                raw = struct.pack("<7I", *sizes)+b"".join(parts)
                packed = indexed(raw)
                assert len(raw) == len(packed)
                expected = dev.draw(raw)[0]
                ordinary = dev.pipeline
                coverage = struct.unpack(f"<{len(expected)//4}f", expected)[3::4]
                assert 0 < sum(coverage) < len(coverage)
                if alpha:
                    assert sum(coverage) < opaque[mode]
                else:
                    opaque[mode] = sum(coverage)
                for packet in (packed, raw, packed):
                    pos, patches = 28, []
                    for i, size in enumerate(sizes):
                        patches.append((0, packet[pos:pos+size] if i in (0, 5, 6) else b""))
                        pos += size
                    assert dev.update(make_update(patches))[0] == expected
                    assert (dev.pipeline is ordinary) == (packet is raw)
                assert dev.draw(packed)[0] == dev.draw(raw)[0] == expected
                assert len(dev._pipelines) == 2 and dev.pipeline is ordinary
        print("WebGPU indexed RGB, mask, filters and pipeline changes passed on", dev.info["renderer"])


def main():
    if find_spec("wgpu") is None:
        print("Skipping WebGPU image draws, wgpu unavailable")
        return
    from wgpu_device import devices, webgpu_device
    listed = [d for d in devices() if d["api"] not in webgpu_device.BAD_APIS]
    for software in (False, True):
        if any(d["software"] == software for d in listed):
            test_device("software" if software else "auto")
        else:
            print("No", "software" if software else "hardware", "adapter for WebGPU image draws")


if __name__ == "__main__":
    main()
