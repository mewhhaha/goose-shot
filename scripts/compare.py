"""Compare two display frames or two Goose Shot stills directories."""
from pathlib import Path

from review_image import Image, Parser, command, frames, output_dir, read, rectangle, require


def analyse(reference, candidate, region, tolerance, maximum, output, stem, pad):
    """Report outliers in full-frame coordinates. The diff is black outside the region."""
    require(reference.size == candidate.size, f"size mismatch {reference.size} vs {candidate.size}")
    x, y, w, h = region
    a, b = reference.pixels, candidate.pixels
    width, height = reference.size
    channels = 4 if reference.alpha or candidate.alpha else 3
    diff = bytearray(b"\0\0\0\xff" * (width*height)) if output else None
    changed = total = peak = 0
    worst = None
    left, top, right, bottom = width, height, 0, 0
    tiles = {}
    for j in range(y, y+h):
        start = 4 * (j*width + x)
        if a[start:start+4*w] == b[start:start+4*w]:
            continue
        for i in range(x, x+w):
            k = 4 * (j*width + i)
            red, green = abs(a[k]-b[k]), abs(a[k+1]-b[k+1])
            blue, alpha = abs(a[k+2]-b[k+2]), abs(a[k+3]-b[k+3])
            delta = max(red, green, blue, alpha)
            total += red + green + blue + alpha
            if delta > peak:
                peak = delta
                worst = {"xy": [i, j], "reference": list(a[k:k+channels]), "candidate": list(b[k:k+channels])}
            if delta > tolerance:
                changed += 1
                left, top = min(left, i), min(top, j)
                right, bottom = max(right, i+1), max(bottom, j+1)
                tile = (i // 32 * 32, j // 32 * 32)
                tiles[tile] = tiles.get(tile, 0) + 1
                if diff is not None:
                    diff[k], diff[k+1] = 255, min(255, delta*4)
            elif diff is not None:
                diff[k+2] = min(255, delta*8)

    passed = changed / (w*h) <= maximum
    hotspots = [{"region": [u, v, min(32, width-u), min(32, height-v)], "changed_pixels": count}
                for (u, v), count in sorted(tiles.items(), key=lambda pair: -pair[1])[:4]]
    result = {
        "passed": passed, "size": reference.size, "region": region, "channels": channels,
        "pixels": w*h, "mae": total / (w*h*channels), "max_error": peak, "worst_pixel": worst,
        "changed_pixels": changed, "changed_fraction": changed / (w*h), "hotspots": hotspots,
        "changed_bounds": [left, top, right-left, bottom-top] if changed else None,
    }
    if output:
        files = {"diff": stem + "diff.png"}
        Image(width, height, diff).save(output / files["diff"])
        if not passed:
            x0, y0 = max(0, left-pad), max(0, top-pad)
            crop = (x0, y0, min(width, right+pad)-x0, min(height, bottom+pad)-y0)
            result["crop"] = crop
            for key, image in [("reference", reference), ("candidate", candidate)]:
                files[key] = stem + key + ".png"
                image.crop(crop).save(output / files[key])
        result["images"] = files
    return result


def compare():
    parser = Parser(prog="goose-shot compare", description=__doc__, allow_abbrev=False)
    parser.add_argument("reference", type=Path, help="PNG, P6 PPM or directory of fNUMBER frames")
    parser.add_argument("candidate", type=Path, help="matching image or frame directory")
    parser.add_argument("--region", metavar="X,Y,W,H", help="limit measurements to this rectangle")
    parser.add_argument("--tolerance", type=int, default=0, help="allowed difference per byte channel (0–255)")
    parser.add_argument("--max-fraction", type=float, default=0, help="allowed fraction over tolerance (0–1)")
    parser.add_argument("--out", type=Path, help="new or empty directory for diff PNGs and failure crops")
    parser.add_argument("--pad", type=int, default=8, help="context around failure crops (default 8 px)")
    args = parser.parse_args()
    require(0 <= args.tolerance <= 255, "tolerance must be in [0,255]")
    require(0 <= args.max_fraction <= 1, "max-fraction must be in [0,1]")
    require(args.pad >= 0, "pad must be nonnegative")
    refs, tests = frames(args.reference), frames(args.candidate)
    sequence = args.reference.is_dir()
    require(sequence == args.candidate.is_dir(), "choose two files or two directories")
    if sequence:
        require(refs.keys() == tests.keys(),
                f"frame mismatch, missing {sorted(refs.keys()-tests.keys())}, extra {sorted(tests.keys()-refs.keys())}")
    results = []
    with output_dir(args.out) as output:
        for (frame, left), right in zip(refs.items(), tests.values()):
            reference = read(left)
            try:
                result = analyse(reference, read(right), rectangle(args.region, reference),
                                 args.tolerance, args.max_fraction, output, f"f{frame:06d}-" if sequence else "",
                                 args.pad)
            except ValueError as error:
                raise ValueError(f"{left} vs {right}: {error}") from error
            results.append({"frame": frame, "reference": str(left), "candidate": str(right), **result})
    failures = sum(not r["passed"] for r in results)
    return {"status": "fail" if failures else "pass", "failed_frames": failures, "frames": results,
            "tolerance": args.tolerance, "max_fraction": args.max_fraction,
            "out": str(args.out) if args.out else None}


if __name__ == "__main__":
    raise SystemExit(command("compare", compare))
