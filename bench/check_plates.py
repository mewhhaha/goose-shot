#!/usr/bin/env python3
"""Compare --save-images RGB files to independent EXR film renders."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess as sp


def check(raw, exr, half):
    source = raw.read_bytes()
    if not source or len(source) % 12:
        raise ValueError(f"{raw} is not an RGB float32 image")
    pixel_count = len(source) // 12
    kind = "gbrapf16le" if half else "gbrpf32le"
    plate = sp.check_output(["ffmpeg", "-v", "error", "-i", str(exr), "-frames:v", "1",
                             "-f", "rawvideo", "-pix_fmt", kind, "-"])
    step = 2 if half else 4
    if len(plate) != pixel_count * step * (4 if half else 3):
        raise ValueError(f"{exr} has the wrong number of pixels")
    # FFmpeg's planar G, B, R order puts R at plane 2.
    mismatches = 0
    peak = 0.0
    for channel, plane in enumerate((2, 0, 1)):
        origin = plane * pixel_count * step
        held = plate[origin:origin+pixel_count*step]
        if half:
            component = struct.Struct("<" + "4x"*channel + "f" + "4x"*(2-channel))
            expected = (v[0] for v in component.iter_unpack(source))
            observed = (v[0] for v in struct.iter_unpack("<e", held))
            pack = struct.Struct("<e").pack
            for x, y in zip(expected, observed):
                mismatches += pack(x) != pack(y)
                peak = max(peak, abs(x-y))
        else:
            # Compare the bytes directly to retain signed zeros.
            for x in range(channel*4, channel*4+4):
                if source[x::12] != held[x % 4::4]:
                    raise ValueError(f"{exr} and {raw} differ in channel {channel}")
    return {"channels": pixel_count*3, "precision": "binary16" if half else "binary32",
            "mismatches": mismatches, "max_absolute_before_rounding": peak,
            "raw_sha256": hashlib.sha256(source).hexdigest(),
            "exr_sha256": hashlib.sha256(exr.read_bytes()).hexdigest()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("raw", type=Path, help="directory passed to --save-images")
    parser.add_argument("plates", type=Path, help="folder with blood-{spp}.exr and goose-{spp}.exr")
    parser.add_argument("--cores", type=int, default=4)
    parser.add_argument("--spp", type=int, nargs="+", default=[1, 4])
    args = parser.parse_args()
    checks = {}
    for spp in args.spp:
        for renderer, stem, half in (("bloodshot", "blood", True), ("goose_shot", "goose", False)):
            name = f"{renderer}-rgb-{spp}spp-{args.cores}cpu"
            checks[name] = check(args.raw / f"{name}.f32", args.plates / f"{stem}-{spp}.exr", half)
    print(json.dumps(checks, indent=2))
    if any(entry["mismatches"] for entry in checks.values()):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
