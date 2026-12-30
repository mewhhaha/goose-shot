"""Measure composition, brightness and color against an explicit brief."""
from pathlib import Path
import re

from review_image import Image, Parser, command, frames, output_dir, read, rectangle, require


def linear(byte):
    s = byte / 255
    return s / 12.92 if s <= 0.04045 else ((s + 0.055) / 1.055) ** 2.4


LIGHT = [linear(i) for i in range(256)]
METRICS = {
    "area": "selected fraction of full image",
    "center_x": "horizontal centroid from left",
    "center_y": "vertical centroid from top",
    "luminance": "mean relative luminance",
    "shadows": "fraction below 0.05 luminance",
    "highlights": "fraction above 0.90 luminance",
}


def targets(args):
    chosen = {}
    for key in METRICS:
        value = getattr(args, key)
        if value is not None:
            parts = value.split(":")
            require(len(parts) == 2, f"{key} expects LOW:HIGH")
            low, high = map(float, parts)
            require(0 <= low <= high <= 1, f"{key} needs 0 <= LOW <= HIGH <= 1")
            chosen[key] = [low, high]
    if args.color is not None:
        match = re.fullmatch(r"#?([0-9a-fA-F]{6}):([0-9]{1,3})", args.color)
        require(match and int(match[2]) <= 255, "color expects RRGGBB:TOLERANCE with byte tolerance 0–255")
        chosen["mean_rgb"] = {"rgb": list(bytes.fromhex(match[1])), "tolerance": int(match[2])}
    return chosen


def check(values, chosen):
    findings = []
    for key, target in chosen.items():
        value = values[key]
        finding = {"metric": key, "expected": target, "observed": value}
        if value is None:
            finding["reason"] = "empty_selection"
        elif key == "mean_rgb":
            error = max(abs(a-b) for a, b in zip(value, target["rgb"]))
            if error <= target["tolerance"]:
                continue
            finding.update(reason="outside_tolerance", max_channel_error=error)
        elif value < target[0]:
            finding["reason"] = "below"
        elif value > target[1]:
            finding["reason"] = "above"
        else:
            continue
        findings.append(finding)
    return findings


def sample_key(mask, point):
    require(re.fullmatch(r"[0-9]+,[0-9]+", point), "mask-at expects X,Y")
    x, y = map(int, point.split(","))
    require(x < mask.width and y < mask.height, "mask-at lies outside the first mask")
    offset = 4 * (y*mask.width + x)
    return mask.pixels[offset:offset+3]


def measure(image, region, alpha, mask, key):
    """Use byte weights to retain fractional coverage without double-counting edges."""
    pixels = image.pixels
    weights = bytearray(image.width*image.height)
    x, y, w, h = region
    left, top, right, bottom = image.width, image.height, 0, 0
    mass = red = green = blue = sx = sy = dark = bright = 0
    # Channel histograms keep the mean stable even at exact brightness limits.
    hist = [[0]*256 for _ in range(3)]
    for j in range(y, y+h):
        for i in range(x, x+w):
            p = j * image.width + i
            k = 4 * p
            weight = 255
            if alpha:
                weight = pixels[k+3]
            elif mask:
                if key is not None:
                    if mask.pixels[k:k+3] != key:
                        continue
                else:
                    weight = mask.pixels[k]
                    require(weight == mask.pixels[k+1] == mask.pixels[k+2],
                            "expected a grayscale mask, use --mask-at X,Y with an object pass")
            if not weight:
                continue
            weights[p] = weight
            left, top = min(left, i), min(top, j)
            right, bottom = max(right, i+1), max(bottom, j+1)
            mass += weight
            sx += weight*i
            sy += weight*j
            r, g, b = pixels[k], pixels[k+1], pixels[k+2]
            red += weight*r
            green += weight*g
            blue += weight*b
            hist[0][r] += weight
            hist[1][g] += weight
            hist[2][b] += weight
            light = 0.2126*LIGHT[r] + 0.7152*LIGHT[g] + 0.0722*LIGHT[b]
            if light < 0.05:
                dark += weight
            if light > 0.90:
                bright += weight

    values = dict.fromkeys([*METRICS, "mean_rgb", "bounds"])
    values.update(coverage_px=mass/255, area=mass/(255*len(weights)))
    if mass:
        r, g, b = (sum(n * sample for n, sample in zip(channel, LIGHT))/mass for channel in hist)
        values.update(bounds=[left, top, right-left, bottom-top],
                      center_x=(sx/mass+0.5)/image.width, center_y=(sy/mass+0.5)/image.height,
                      luminance=0.2126*r + 0.7152*g + 0.0722*b, shadows=dark/mass, highlights=bright/mass,
                      mean_rgb=[red/mass, green/mass, blue/mass])
    return values, weights


def review(image, weights, values, stroke):
    """Dim excluded pixels and mark the measured bounds and weighted centroid."""
    pixels = bytearray(image.pixels)
    for p, weight in enumerate(weights):
        start = p*4
        if weight < 255:
            for i in range(start, start+3):
                pixels[i] = pixels[i] * (85+weight) // 340
        pixels[start+3] = 255

    def mark(x, y):
        if 0 <= x < image.width and 0 <= y < image.height:
            offset = 4*(y*image.width+x)
            pixels[offset:offset+3] = stroke

    if values["bounds"]:
        x, y, w, h = values["bounds"]
        size = min(12, max(1, min(w, h)//4))
        for dx in range(size):
            for i in (x + dx, x+w-1-dx):
                mark(i, y)
                mark(i, y+h-1)
            for j in (y + dx, y+h-1-dx):
                mark(x, j)
                mark(x+w-1, j)
        cx = int(values["center_x"]*image.width)
        cy = int(values["center_y"]*image.height)
        for offset in range(-3, 4):
            mark(cx+offset, cy)
            mark(cx, cy+offset)
    return Image(image.width, image.height, pixels, False)


def direction():
    parser = Parser(prog="goose-shot direction", description=__doc__, allow_abbrev=False)
    parser.add_argument("input", type=Path, help="PNG, P6 PPM or directory of fNUMBER frames")
    parser.add_argument("--region", metavar="X,Y,W,H", help="limit selection to this rectangle")
    scope = parser.add_mutually_exclusive_group()
    scope.add_argument("--alpha", action="store_true", help="weight by the input PNG's alpha coverage")
    scope.add_argument("--mask", type=Path, help="grayscale coverage or object pass, single file or sequence")
    parser.add_argument("--mask-at", metavar="X,Y", help="select the RGB key here in the first object mask")
    for metric, help_text in METRICS.items():
        parser.add_argument("--" + metric.replace("_", "-"), metavar="LOW:HIGH", help=help_text + " (0–1)")
    parser.add_argument("--color", metavar="RRGGBB:TOLERANCE", help="mean sRGB target and allowed error per channel")
    parser.add_argument("--out", type=Path, help="new or empty directory for review PNGs")
    args = parser.parse_args()
    chosen = targets(args)
    require(args.mask_at is None or args.mask, "mask-at requires --mask")
    paths = frames(args.input)
    masks = frames(args.mask) if args.mask else None
    if masks and args.mask.is_dir():
        require(paths.keys() == masks.keys(), "input and mask frame numbers must match")
    rows = []
    key = None
    with output_dir(args.out) as output:
        for index, path in paths.items():
            image = read(path)
            require(not args.alpha or image.alpha, f"{path} has no alpha channel")
            region = rectangle(args.region, image)
            mask = None
            row = {"frame": index, "image": str(path), "size": image.size, "region": region}
            if masks:
                mask_path = masks[index] if args.mask.is_dir() else args.mask
                mask = read(mask_path)
                require(mask.size == image.size, f"mask size mismatch {mask_path} vs {path}")
                if args.mask_at is not None and key is None:
                    key = sample_key(mask, args.mask_at)
                row["mask"] = str(mask_path)
            values, weights = measure(image, region, args.alpha, mask, key)
            findings = check(values, chosen)
            row.update(measurements=values, passed=not findings, findings=findings)
            if output:
                stem = f"f{index:06d}-" if index is not None else ""
                row["review"] = stem + "review.png"
                stroke = "ff5b56" if findings else "52e49d" if chosen else "00d9ff"
                review(image, weights, values, bytes.fromhex(stroke)).save(output / row["review"])
            rows.append(row)
    failures = sum(not r["passed"] for r in rows)
    return {"status": "fail" if failures else "pass", "failed_frames": failures, "frames": rows,
            "targets": chosen, "alpha": args.alpha, "mask_rgb": key.hex() if key else None,
            "out": str(args.out) if args.out else None}


if __name__ == "__main__":
    raise SystemExit(command("direction", direction))
