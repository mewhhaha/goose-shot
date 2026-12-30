"""Find film parameter settings on a reproducible, bounded grid."""
import itertools
import math
import operator
from pathlib import Path
import re
import struct
import subprocess
import tempfile

from review_image import Parser, command, frames, output_dir, read, rectangle, require

LAUNCHER = Path(__file__).resolve().parents[1] / "goose-shot"


def setting(item):
    key, _, value = item.partition("=")
    require(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_.-]*", key) and value, f"expected NAME=VALUE, got {item!r}")
    return key, value


def number(value):
    x = float(value)
    require(math.isfinite(x) and abs(x) <= 3.40282346e38, f"expected a finite float32, got {value}")
    return x


def grid(args):
    require(1 <= args.max_trials <= 256, "max-trials must be in [1,256]")
    fixed, axes = {}, {}
    trials = 1
    for item in args.set:
        key, value = setting(item)
        require(key not in fixed, f"duplicate setting {key}")
        fixed[key] = number(value)
    for item in args.vary:
        key, value = setting(item)
        require(key not in axes and key not in fixed, f"duplicate or fixed parameter {key}")
        parts = value.split(":")
        require(len(parts) == 3, "expected --vary NAME=LOW:HIGH:COUNT")
        lo, hi = map(number, parts[:2])
        count = int(parts[2])
        require(lo < hi and count >= 2, "each axis needs LOW < HIGH and COUNT >= 2")
        trials *= count
        require(trials <= args.max_trials, f"grid exceeds --max-trials {args.max_trials}, reduce COUNT")
        values = [lo] + [float(f"{lo+(hi-lo)*i/(count-1):.10g}") for i in range(1, count-1)] + [hi]
        require(len({struct.pack("f", x) for x in values}) == count, f"{key} steps collapse at float32 precision")
        axes[key] = values
    return fixed, axes


def render(args, settings, options):
    switches = [arg for key, value in settings.items() for arg in ("--set", f"{key}={value}")]
    result = subprocess.run([LAUNCHER, "run", args.film, *switches, *options], capture_output=True, text=True)
    if result.returncode:
        reason = (result.stderr or result.stdout).strip()
        raise ValueError(f"{args.film} failed with {settings} (exit {result.returncode}): {reason}")


def references(args):
    paths = frames(args.reference)
    if args.at is not None:
        require(not args.reference.is_dir() and re.fullmatch(r"f[0-9]+", args.at),
                "--at expects fN with a single reference file")
        paths = {int(args.at[1:]): args.reference}
    images = {}
    pixels = 0
    for frame, path in paths.items():
        image = read(path)
        pixels += image.width * image.height
        require(pixels <= 16777216, "use fewer or smaller references (16,777,216 pixels total)")
        if images:
            require(image.size == size, f"inconsistent reference size at {path}, expected {size}")
        size = image.size
        images[frame or 0] = image
    return images, rectangle(args.region, image)


def evaluate(args, settings, options, images, region, work):
    render(args, settings, [*options, "--stills", str(work), "--format", "png" if args.transparent else "ppm"])
    scores = []
    for frame, ref in images.items():
        path = work / f"f{frame:06d}.{'png' if args.transparent else 'ppm'}"
        actual = read(path)
        require(actual.size == ref.size, f"unexpected render size {actual.size} at frame {frame}")
        a, b = ref.crop(region), actual.crop(region)
        channels = 4 if a.alpha or b.alpha else 3
        error = sum(map(abs, map(operator.sub, a.pixels, b.pixels)))
        scores.append(error / (a.width*a.height*channels))
    return {"settings": settings, "mae": sum(scores)/len(scores), "frame_mae": scores}


def match():
    parser = Parser(prog="goose-shot match", description=__doc__, allow_abbrev=False)
    parser.add_argument("film", help="trusted example or .goose file")
    parser.add_argument("reference", type=Path, help="PNG, P6 PPM or directory of fNUMBER frames")
    parser.add_argument("--vary", action="append", required=True, metavar="NAME=LOW:HIGH:COUNT",
                        help="include both endpoints, repeat for a product grid")
    parser.add_argument("--set", action="append", default=[], metavar="NAME=VALUE", help="hold a control fixed")
    parser.add_argument("--max-trials", type=int, default=32, help="grid limit excluding baseline (default 32, max 256)")
    parser.add_argument("--max-mae", type=float, help="fail if best mean absolute error exceeds this byte value")
    parser.add_argument("--region", metavar="X,Y,W,H", help="measure only this rectangle")
    parser.add_argument("--at", metavar="fN", help="pose for one file (default from fNUMBER stem or f0)")
    parser.add_argument("--out", type=Path, help="new or empty directory for baseline and best PNGs")
    parser.add_argument("--seed", type=int, default=191)
    parser.add_argument("--spp", type=int)
    parser.add_argument("--bounces", type=int)
    parser.add_argument("--jobs", type=int)
    parser.add_argument("--transparent", action="store_true")
    preset = parser.add_mutually_exclusive_group()
    preset.add_argument("--draft", action="store_true")
    preset.add_argument("--preview", action="store_true")
    args = parser.parse_args()
    require(args.max_mae is None or 0 <= args.max_mae <= 255, "max-mae must be in [0,255]")
    fixed, axes = grid(args)
    images, region = references(args)
    width, height = next(iter(images.values())).size
    options = ["--at", ",".join(f"f{i}" for i in images), "--size", f"{width}x{height}", "--seed", str(args.seed)]
    for name in ("spp", "bounces", "jobs"):
        if getattr(args, name) is not None:
            options.extend(["--" + name, str(getattr(args, name))])
    for name in ("transparent", "draft", "preview"):
        if getattr(args, name):
            options.append("--" + name)

    # Ask the actual film to validate both bounds before rendering any trial.
    # This also handles project-specific parameters without parsing help text.
    with output_dir(args.out) as output:
        for index in (0, -1):
            render(args, {**fixed, **{k: v[index] for k, v in axes.items()}}, ["--params"])
        Path("build").mkdir(exist_ok=True)
        baseline = best = None
        trials = []
        grid_settings = (dict(zip(axes, values)) for values in itertools.product(*axes.values()))
        for i, setting in enumerate(itertools.chain([{}], grid_settings)):
            with tempfile.TemporaryDirectory(prefix=".match-", dir="build") as tmp:
                work = Path(tmp)
                result = evaluate(args, {**fixed, **setting}, options, images, region, work)
                if i == 0:
                    baseline = result
                    label = "before"
                else:
                    trials.append(result)
                    if best and result["mae"] >= best["mae"]:
                        continue
                    best = result
                    label = "best"
                if output:
                    for frame, path in frames(work).items():
                        read(path).save(output / f"{label}-f{frame:06d}.png")
    passed = args.max_mae is None or best["mae"] <= args.max_mae
    return {"status": "pass" if passed else "fail", "film": args.film, "reference": str(args.reference),
            "frames": list(images), "region": region, "render_args": options,
            "baseline": baseline, "best": best, "improvement": baseline["mae"] - best["mae"],
            "trials": trials, "max_trials": args.max_trials, "max_mae": args.max_mae,
            "out": str(args.out) if args.out else None}


if __name__ == "__main__":
    raise SystemExit(command("match", match))
