"""Small display-image and reporting helpers shared by the review commands."""
import argparse
from contextlib import contextmanager
from dataclasses import dataclass
import json
from pathlib import Path
import re
import struct
import tempfile
import zlib

PNG = b"\x89PNG\r\n\x1a\n"
FRAME = re.compile(r"f([0-9]+)\.(?:png|ppm)", re.I)


def require(ok, message):
    if not ok:
        raise ValueError(message)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise ValueError(message)


def command(name, run):
    try:
        report = run()
    except (OSError, ValueError, zlib.error, OverflowError) as error:
        report = {"status": "error", "message": str(error)}
    print(json.dumps({"version": 1, "command": name, **report}, allow_nan=False))
    return {"pass": 0, "fail": 3, "error": 2}[report["status"]]


@contextmanager
def output_dir(path):
    """Publish a complete run together. Never mix new findings with old crops."""
    if path is None:
        yield None
        return
    require(not path.is_symlink() and (not path.exists() or path.is_dir() and not any(path.iterdir())),
            f"choose a new or empty output directory: {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent, prefix=".review-") as tmp:
        yield Path(tmp)
        Path(tmp).rename(path)


def frames(path):
    """Pair by source number even for sparse sequences or different padding."""
    if not path.is_dir():
        require(path.is_file(), f"image not found: {path}")
        match = FRAME.fullmatch(path.name)
        return {int(match[1]) if match else None: path}
    found = {}
    for item in path.iterdir():
        match = FRAME.fullmatch(item.name)
        if match and item.is_file():
            index = int(match[1])
            require(index not in found, f"duplicate frame {index} in {path}")
            found[index] = item
    require(found, f"no fNUMBER.png or fNUMBER.ppm frames in {path}")
    return dict(sorted(found.items()))


def rectangle(value, image):
    if value is None:
        return (0, 0, image.width, image.height)
    require(re.fullmatch(r"[0-9]+(?:,[0-9]+){3}", value), "expected region X,Y,W,H")
    x, y, w, h = map(int, value.split(","))
    require(w and h and x + w <= image.width and y + h <= image.height,
            f"region {value} outside {image.width}x{image.height} or empty")
    return x, y, w, h


@dataclass
class Image:
    width: int
    height: int
    pixels: bytes  # straight RGBA8, with opaque alpha added for RGB files
    alpha: bool = True

    @property
    def size(self):
        return self.width, self.height

    def crop(self, region):
        x, y, w, h = region
        rows = (4 * (j * self.width + x) for j in range(y, y+h))
        return Image(w, h, b"".join(self.pixels[i:i+4*w] for i in rows), self.alpha)

    def save(self, path):
        def chunk(name, data):
            return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

        header = struct.pack(">IIBBBBB", self.width, self.height, 8, 6 if self.alpha else 2, 0, 0, 0)
        pixels = self.pixels
        if not self.alpha:
            pixels = bytearray(pixels)
            del pixels[3::4]
        stride = self.width * (4 if self.alpha else 3)
        raw = b"".join(b"\0" + pixels[i:i+stride] for i in range(0, len(pixels), stride))
        path.write_bytes(PNG + chunk(b"IHDR", header) + chunk(b"sRGB", b"\0")
                         + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def dimensions(w, h):
    require(0 < w <= 32768 and 0 < h <= 32768 and w*h <= 16777216,
            f"unsupported dimensions {w}x{h} (limit 16,777,216 pixels)")


def rgba(w, h, data, channels):
    if channels == 4:
        return Image(w, h, data)
    out = bytearray(w*h*4)
    for k in range(3):
        start = k if channels == 3 else 0
        out[k::4] = data[start::channels]
    out[3::4] = data[1::2] if channels == 2 else b"\xff" * (w*h)
    return Image(w, h, bytes(out), channels == 2)


def ppm(data):
    # Consume exactly one separator after the maximum. A pixel can be whitespace.
    sep = rb"(?:\s|#[^\r\n]*[\r\n])+"
    match = re.match(rb"P6" + sep + rb"(\d+)" + sep + rb"(\d+)" + sep + rb"255(?:\r\n|\s)", data)
    require(match, "expected binary P6 PPM with maximum 255")
    w, h = map(int, match.groups())
    dimensions(w, h)
    require(len(data) - match.end() == w*h*3, "incorrect PPM payload size")
    return rgba(w, h, data[match.end():], 3)


def unfilter(raw, stride, channels):
    """Reverse PNG's five scanline filters in byte space."""
    rows = bytearray()
    above = bytes(stride)
    for start in range(0, len(raw), stride+1):
        mode = raw[start]
        require(mode <= 4, "invalid PNG filter")
        row = bytearray(raw[start+1:start+1+stride])
        if mode:
            for i, value in enumerate(row):
                left = row[i-channels] if i >= channels else 0
                up = above[i]
                if mode == 4:
                    corner = above[i-channels] if i >= channels else 0
                    p = left + up - corner
                    a, b, c = abs(p-left), abs(p-up), abs(p-corner)
                    prediction = left if a <= b and a <= c else up if b <= c else corner
                elif mode == 3:
                    prediction = (left + up) // 2
                else:
                    prediction = left if mode == 1 else up
                row[i] = (value + prediction) & 255
        rows.extend(row)
        above = row
    return bytes(rows)


def png(data):
    require(data.startswith(PNG), "expected a PNG or P6 PPM")
    pos = len(PNG)
    payload = bytearray()
    while True:
        require(pos + 12 <= len(data), "truncated PNG chunk")
        length, key = struct.unpack_from(">I4s", data, pos)
        end = pos + 8 + length
        require(end + 4 <= len(data), "truncated PNG data")
        crc, = struct.unpack_from(">I", data, end)
        require(zlib.crc32(data[pos+4:end]) == crc, "bad PNG checksum")
        if pos == len(PNG):
            require(key == b"IHDR" and length == 13, "invalid PNG header")
            w, h, bits, color, compression, filtering, interlace = struct.unpack_from(">IIBBBBB", data, pos+8)
            dimensions(w, h)
            channels = {0: 1, 2: 3, 4: 2, 6: 4}.get(color)
            require(channels and bits == 8 and not (compression or filtering or interlace),
                    "expected non-interlaced RGB, RGBA or grayscale PNG8")
        elif key == b"IDAT":
            payload.extend(data[pos+8:end])
        elif key == b"IEND":
            require(length == 0 and end+4 == len(data), "invalid PNG end")
            break
        elif key == b"tRNS" or (key[0] & 32 == 0 and key != b"PLTE"):
            raise ValueError(f"unsupported PNG chunk {key!r}")
        pos = end + 4
    expected = h * (1 + w*channels)
    decoder = zlib.decompressobj()
    raw = decoder.decompress(payload, expected + 1)
    require(decoder.eof and not decoder.unused_data and len(raw) == expected, "incorrect PNG payload size")
    return rgba(w, h, unfilter(raw, w*channels, channels), channels)


def read(path):
    require(path.is_file() and path.stat().st_size <= 128*1024*1024, f"expected image up to 128 MiB: {path}")
    data = path.read_bytes()
    try:
        return ppm(data) if data.startswith(b"P6") else png(data)
    except (ValueError, zlib.error) as error:
        raise ValueError(f"{path}: {error}") from error
