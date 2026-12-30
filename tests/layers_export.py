"""Read uncompressed scanline OpenEXR with the Python standard library."""

import json
from pathlib import Path
import struct
import tempfile

from cli import run

TESTS = Path("build/tests")
OBJECT = "ViewLayer.CryptoObject"
MATERIAL = "ViewLayer.CryptoMaterial"


class EXR:
    def __init__(self, path):
        data = Path(path).read_bytes()
        assert struct.unpack_from("<II", data) == (20000630, 2)
        i = 8

        def string():
            nonlocal i
            end = data.index(b"\0", i)
            result = data[i:end].decode()
            i = end + 1
            return result

        self.attributes = {}
        self.channels = {}
        while key := string():
            kind = string()
            size, = struct.unpack_from("<I", data, i)
            i += 4
            end = i + size
            if key == "channels":
                assert kind == "chlist"
                while name := string():
                    assert name not in self.channels
                    self.channels[name] = []
                    assert struct.unpack_from("<IIII", data, i) == (2, 0, 1, 1)
                    i += 16
                assert i == end
            else:
                value = data[i:end]
                if kind == "string":
                    value = value.decode()
                if kind == "box2i":
                    value = struct.unpack("<4i", value)
                self.attributes[key] = value
            i = end
        assert list(self.channels) == sorted(self.channels)
        assert self.attributes["compression"] == self.attributes["lineOrder"] == b"\0"
        left, top, right, bottom = self.attributes["dataWindow"]
        w = self.width = right - left + 1
        h = self.height = bottom - top + 1
        offsets = struct.unpack_from(f"<{h}Q", data, i)
        i += h * 8
        for y, start in enumerate(offsets, top):
            assert start == i
            assert struct.unpack_from("<iI", data, i) == (y, 4 * w * len(self.channels))
            i += 8
            for values in self.channels.values():
                values.extend(struct.unpack_from(f"<{w}f", data, i))
                i += 4 * w
        assert i == len(data)

    def manifest(self, layer):
        prefix = "cryptomatte/" + {OBJECT: "542cafa", MATERIAL: "c7dbf5e"}[layer] + "/"
        assert self.attributes[prefix + "name"] == layer
        assert self.attributes[prefix + "hash"] == "MurmurHash3_32"
        assert self.attributes[prefix + "conversion"] == "uint32_to_float32"
        return json.loads(self.attributes[prefix + "manifest"])

    def matte(self, layer, name):
        bits = int(self.manifest(layer)[name], 16)
        if (bits >> 23) & 255 in (0, 255):
            bits ^= 1 << 23
        value, = struct.unpack("<f", struct.pack("<I", bits))
        mask = [0.0] * (self.width * self.height)
        for key, ids in self.channels.items():
            if key.startswith(layer) and key[-1] in "rb":
                weights = self.channels[key[:-1] + ("g" if key[-1] == "r" else "a")]
                for i, current in enumerate(ids):
                    if current == value:
                        mask[i] += weights[i]
        return mask


def layers():
    full = EXR(TESTS / "layers.exr")
    extra = EXR(TESTS / "layers-insert.exr")
    crop = EXR(TESTS / "layers-crop.exr")
    assert full.attributes["dataWindow"] == full.attributes["displayWindow"] == (0, 0, 160, 112)
    assert crop.attributes["displayWindow"] == full.attributes["displayWindow"]
    assert crop.attributes["dataWindow"] == (18, 9, 109, 89)
    assert full.manifest(OBJECT) == {"Pear": "0b2b58bc", "Slate": "a6207da2"}
    assert full.manifest(MATERIAL) == {"Glow": "b4809d2f", "Ceramic": "9bddc58b"}
    for kind in (OBJECT, MATERIAL):
        assert crop.manifest(kind) == full.manifest(kind)
        assert full.manifest(kind).items() <= extra.manifest(kind).items()
    assert 'Other "Ω"' in extra.manifest(OBJECT)
    assert "A\\B" in extra.manifest(MATERIAL)
    assert len(full.channels) == 35
    assert max(full.channels["ViewLayer.Combined.R"]) > 3
    assert max(full.channels["ViewLayer.Emit.R"]) > 2
    assert max(full.channels["ViewLayer.Depth.Z"]) > 5
    assert min(full.channels["ViewLayer.Normal.Y"]) < -0.75
    assert full.channels == extra.channels
    for channel, values in full.channels.items():
        assert values[0] == 0
        assert crop.channels[channel] == [values[y * full.width + x]
                                          for y in range(9, 90) for x in range(18, 110)]
    rear = full.matte(OBJECT, "Pear")
    front = full.matte(OBJECT, "Slate")
    assert rear == full.matte(MATERIAL, "Glow")
    assert front == full.matte(MATERIAL, "Ceramic")
    assert [a + b for a, b in zip(rear, front)] == full.channels["ViewLayer.Combined.A"]
    assert sum(a > 0 and b > 0 for a, b in zip(rear, front)) > 25
    assert sum(0 < a + b < 1 for a, b in zip(rear, front)) > 100


def cli(tmp):
    args = ("--size", "61x47", "--jobs", "2", "--spp", "4", "--seed", "93")
    output = tmp / "layers.exr"
    run(*args, "--layers", "all", "--still", output)
    full = EXR(output)
    assert set(full.channels["ViewLayer.Combined.A"]) == {1}
    for key, group, channels in [
        ("beauty", "Combined", "RGB"), ("depth", "Depth", "ZZZ"),
        ("emission", "Emit", "RGB"), ("normal", "Normal", "XYZ"),
    ]:
        run(*args, "--pass", key, "--still", output)
        single = EXR(output)
        for src, dst in zip("RGB", channels):
            actual = full.channels[f"ViewLayer.{group}.{dst}"]
            expected = single.channels[src]
            if key == "normal":
                coverage = [sum(full.channels[f"{OBJECT}0{pair}.{c}"][i]
                                for pair in range(3) for c in "ga") for i in range(len(actual))]
                assert max(abs(2 * v - a - n) for v, a, n in zip(expected, coverage, actual)) < 2e-6
            else:
                assert actual == expected
    run(*args, "--matte-pairs", "2", "--layers", "beauty,object", "--transparent",
        "--ortho", "30", "--range", "0:1", "--stills", tmp, allow_fork=False)
    for i in range(2):
        frame = EXR(tmp / f"f{i:06d}.exr")
        assert len(frame.channels) == 12
        assert frame.manifest(OBJECT)
        assert min(frame.channels["ViewLayer.Combined.A"]) == 0
    run(*args, "--layers", "depth", "--still", output)
    assert list(EXR(output).channels) == ["ViewLayer.Depth.Z"]
    for failure in [
        ("--layers", "beauty,beauty"), ("--layers", "unknown"), ("--layers", "all", "--pass", "normal"),
        ("--layers", "all", "--shutter", "180"), ("--layers", "all", "--matte-pairs", "9"),
        ("--matte-pairs", "1"), ("--layers", "depth", "--matte-pairs", "1"),
    ]:
        run(*args, "--still", output, *failure, ok=False)
    run(*args, "--layers", "normal", "--still", tmp / "wrong.png", ok=False)
    run(*args, "--layers", "normal", "--stills", tmp, "--format", "pfm", ok=False)
    run(*args, "--layers", "all", "--stills", tmp, "--resume", ok=False)


if __name__ == "__main__":
    layers()
    with tempfile.TemporaryDirectory(dir=TESTS) as tmp:
        cli(Path(tmp))
    print("multilayer EXR, Cryptomatte manifests, masks, crop and CLI parity passed")
