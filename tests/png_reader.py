"""Small independent decoder for the RGB8 and RGBA8 PNG fixtures."""
import struct
import zlib


def read_png(path, channels=4):
    return decode_png(path.read_bytes(), channels)


def decode_png(data, channels=4):
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    pos = 8
    compressed = bytearray()
    while pos < len(data):
        size, kind = struct.unpack_from(">I4s", data, pos)
        body = data[pos+8:pos+8+size]
        crc, = struct.unpack_from(">I", data, pos+8+size)
        assert zlib.crc32(kind+body) == crc
        pos += 12+size
        if kind == b"IHDR":
            w, h, bits, color, comp, filt, interlace = struct.unpack(">IIBBBBB", body)
            assert (bits, color, comp, filt, interlace) == (8, {3: 2, 4: 6}[channels], 0, 0, 0)
        if kind == b"IDAT":
            compressed.extend(body)
    assert pos == len(data) and kind == b"IEND"
    stream = zlib.decompress(compressed)
    stride = w*channels
    assert len(stream) == h*(stride+1)
    rows = []
    above = bytes(stride)
    for y in range(h):
        start = y*(stride+1)
        mode = stream[start]
        row = bytearray(stream[start+1:start+1+stride])
        for i in range(stride):
            a = row[i-channels] if i >= channels else 0
            b = above[i]
            c = above[i-channels] if i >= channels else 0
            if mode == 4:
                p = a+b-c
                delta = min(abs(p-a), abs(p-b), abs(p-c))
                predictor = a if abs(p-a) == delta else b if abs(p-b) == delta else c
            else:
                predictor = (0, a, b, (a+b)//2)[mode]
            row[i] = (row[i]+predictor) & 255
        above = bytes(row)
        rows.append(above)
    return rows
