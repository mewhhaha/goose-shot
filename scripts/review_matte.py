"""Read the uncompressed float EXR written by Goose Shot. See tests/layers_export.py."""
from contextlib import contextmanager
import json
import mmap
import struct

from review_image import Image, require


def converted(label):
    bits = int(label, 16)
    if (bits >> 23) & 255 in (0, 255):
        bits ^= 1 << 23
    return bits


class Plate:
    """Scan ranked Cryptomatte IDs and weights without loading a frame of Python floats."""
    def __init__(self, data, layer):
        self.data = data
        require(struct.unpack_from("<II", data) == (20000630, 2), "expected a scanline EXR")
        i = 8

        def string():
            nonlocal i
            end = data.find(b"\0", i)
            require(end >= 0, "truncated EXR field")
            value = data[i:end].decode()
            i = end + 1
            return value

        attrs, channels = {}, []
        while key := string():
            kind = string()
            size, = struct.unpack_from("<I", data, i)
            i += 4
            end = i + size
            require(end <= len(data), "truncated EXR header")
            if key == "channels":
                require(kind == "chlist", "expected a channel list")
                while name := string():
                    require(name not in channels, "duplicate channel")
                    require(struct.unpack_from("<IIII", data, i) == (2, 0, 1, 1),
                            "expected full-resolution float channels")
                    channels.append(name)
                    i += 16
                require(i == end, "invalid channel table")
            else:
                attrs[key] = data[i:end]
            i = end
        require(attrs["compression"] == attrs["lineOrder"] == b"\0", "expected uncompressed ascending scanlines")
        x0, y0, x1, y1 = struct.unpack("<4i", attrs["dataWindow"])
        width, height = self.size = x1 + 1, y1 + 1
        self.row_size = 4 * width * len(channels)
        require(x0 == y0 == 0 and width > 0 and height > 0 and attrs["dataWindow"] == attrs["displayWindow"],
                "expected an uncropped frame")
        require(i + height * (16 + self.row_size) == len(data), "truncated or unexpected EXR layout")
        self.table = i
        self.names = {}
        for key, value in attrs.items():
            if key.startswith("cryptomatte/") and key.endswith("/name") and value.decode() == layer:
                prefix = key[:-4]
                require(attrs[prefix+"conversion"] == b"uint32_to_float32"
                        and attrs[prefix+"hash"] == b"MurmurHash3_32", "unknown ID conversion")
                self.names = {converted(raw): label for label, raw in json.loads(attrs[prefix+"manifest"]).items()}
        require(self.names, f"missing {layer} manifest")
        self.pairs = []
        for name in channels:
            if name.startswith(layer) and name.endswith(".r"):
                for ids, weights in ("rg", "ba"):
                    self.pairs.append((channels.index(name[:-1]+ids), channels.index(name[:-1]+weights)))
        require(self.pairs, "missing ID channels")

    def row(self, y):
        width, height = self.size
        offset, = struct.unpack_from("<Q", self.data, self.table + 8*y)
        require(offset == self.table + 8*height + y*(8+self.row_size), "inconsistent row offset")
        require(struct.unpack_from("<iI", self.data, offset) == (y, self.row_size), "bad EXR row")
        for a, b in self.pairs:
            ids = struct.unpack_from(f"<{width}I", self.data, offset+8+4*width*a)
            weights = struct.unpack_from(f"<{width}f", self.data, offset+8+4*width*b)
            yield ids, weights


@contextmanager
def plate(path, layer):
    try:
        with path.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data:
            yield Plate(data, layer)
    except (KeyError, TypeError, struct.error) as error:
        raise ValueError(f"{path}: invalid EXR: {error}") from error


def resolve(names, selector, material):
    if material or selector.startswith("/"):
        matches = [token for token, name in names.items() if name == selector]
    else:
        suffix = "/" + selector.replace("~", "~0").replace("/", "~1")
        matches = [token for token, name in names.items() if name.endswith(suffix)]
    require(len(matches) <= 1, f"ambiguous object {selector}, use a path from --scout --json")
    return matches[0] if matches else None


def measure(scene, solo, selector, material, spp):
    """Compare two matched exposures. Each lost sample has a different first hit."""
    require(scene.size == solo.size and scene.names == solo.names, "scene changed between matte exposures")
    width, height = scene.size
    token = resolve(scene.names, selector, material)
    pixels = bytearray(b"\0\0\0\xff" * (width*height))
    visible = isolated = sx = sy = 0
    bounds = {}
    if token is not None:
        for y in range(height):
            # The isolated pass has exactly one contributor. Use integer sample
            # counts so a rounded 1/N cannot turn exact threshold ties into errors.
            ids, weights = next(solo.row(y))
            alone = [0] * width
            for x, code in enumerate(ids):
                if code:
                    require(code == token, "unexpected isolated subject")
                    alone[x] = round(weights[x] * spp)
            if not any(alone):
                continue
            ranks = list(scene.row(y))
            for x, samples in enumerate(alone):
                if not samples:
                    continue
                count = 0
                others = {}
                for ids, weights in ranks:
                    code = ids[x]
                    if not code:
                        continue
                    size = round(weights[x] * spp)
                    if code == token:
                        count += size
                    else:
                        others[code] = size
                lost = samples - count
                total = sum(others.values())
                require(0 <= lost <= total and samples <= spp, "inconsistent matte samples")
                isolated += samples
                visible += count
                sx += (x+0.5) * count
                sy += (y+0.5) * count
                offset = 4*(y*width+x)
                pixels[offset] = round(lost*255/spp)
                pixels[offset+1] = round(count*255/spp)
                if lost:
                    # Ranks aggregate subpixel samples. Bound the intersection of
                    # the lost set and each other ID within the non-subject hits.
                    for code, size in others.items():
                        lower, upper = bounds.get(code, (0, 0))
                        bounds[code] = (lower + max(0, lost-(total-size)), upper + min(lost, size))
    if token is None:
        state = "missing"
    elif not isolated:
        state = "unsampled"
    elif not visible:
        state = "hidden"
    elif visible < isolated:
        state = "partial"
    else:
        state = "visible"
    ranked = sorted(bounds, key=lambda k: (-bounds[k][0], -bounds[k][1], scene.names[k]))
    report = {
        "state": state, "label": scene.names.get(token), "visible_pixels": visible/spp,
        "isolated_pixels": isolated/spp, "visible_fraction": visible/isolated if isolated else None,
        "center_px": [sx/visible, sy/visible] if visible else None,
        "blocker_count": len(ranked),
        "blockers": [{"label": scene.names[k], "min_pixels": bounds[k][0]/spp, "max_pixels": bounds[k][1]/spp}
                     for k in ranked[:5]],
    }
    return report, Image(width, height, pixels, False)
