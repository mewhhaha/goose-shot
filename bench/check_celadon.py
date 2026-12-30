#!/usr/bin/env python3
"""Compare the two 1080p Goose PNGs saved by time_celadon.py with the 48-spp gallery still."""

import argparse
import json
from pathlib import Path
import struct
import subprocess

from check_denoise import metrics
from compare import identify

SIZE = "1920x1080"
GALLERY = Path("docs/gallery/celadon.png")


def decode(path, width=1920, height=1080):
    # Check dimensions before decoding. Compare the original display RGB
    # channels without resampling or applying a second display transform.
    with path.open("rb") as stream:
        header = stream.read(26)
    if (header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR" or
            header[16:26] != struct.pack(">IIBB", width, height, 8, 2)):
        raise ValueError(f"{path} must be a {width}x{height} RGB8 PNG")
    rgb = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", str(path),
                                   "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
    if len(rgb) != width * height * 3:
        raise ValueError(f"incomplete RGB frame from {path}")
    return rgb


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("images", type=Path, help="directory used with --include-preview --save-images")
    parser.add_argument("--report", type=Path, help="verify both images against trial one of the timing JSON")
    parser.add_argument("--preview-image", type=Path, help="use a separately named preview with the same full-rate PNG")
    args = parser.parse_args()
    try:
        row = None
        if args.report:
            timing = json.loads(args.report.read_text())
            row = next((r for r in timing["runs"] if r["size"] == SIZE), None)
            if timing["frame"] != 57 or not row or "preview" not in row:
                parser.error(f"expected a frame 57 timing report with a {SIZE} preview")
        reference = decode(GALLERY)
        result = {
            "frame": 57, "size": SIZE, "units": "8-bit display RGB, peak 255",
            "reference": {**identify(GALLERY), "spp": 48},
        }
        for engine in ("goose_shot", "preview"):
            path = args.images / f"{engine}-{SIZE}.png"
            if engine == "preview" and args.preview_image:
                path = args.preview_image
            image = identify(path)
            if row and image["sha256"] != row[engine]["png_sha256"][0]:
                parser.error(f"{path} does not match trial one in {args.report}")
            image["vs_reference"] = metrics(decode(path), reference)
            result[engine] = image
        if args.report:
            result["timing_report"] = identify(args.report)
    except (OSError, ValueError, KeyError, TypeError, IndexError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
