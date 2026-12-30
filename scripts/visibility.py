"""Measure a subject's visible area, occlusion and motion in rendered camera samples."""
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from review_image import Image, Parser, command, dimensions, output_dir, read, require
from review_matte import measure, plate

LAUNCHER = Path(__file__).resolve().parents[1] / "goose-shot"


def film(args, options):
    switches = []
    for name in ("draft", "fit"):
        if getattr(args, name):
            switches.append("--" + name)
    for name in ("size", "spp", "jobs", "seed", "variant", "input", "clip", "ortho", "aperture"):
        value = getattr(args, name)
        if value is not None:
            switches.extend(["--" + name, value])
    for param in args.set:
        switches.extend(["--set", param])
    cmd = [LAUNCHER, "run", args.film, *switches, *options]
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode:
        reason = (result.stderr or result.stdout).strip()
        raise ValueError(f"{args.film} failed (exit {result.returncode}): {reason}")
    return result.stdout


def poses(args, length):
    if args.range is not None:
        require(re.fullmatch(r"[0-9]+:[0-9]+", args.range), "expected --range A:B")
        start, end = map(int, args.range.split(":"))
        require(start <= end < length, f"invalid range for {length} frames")
        return range(start, end+1)
    require(re.fullmatch(r"f[0-9]+(?:,f[0-9]+)*", args.at), "expected --at fN or fN,fM")
    indices = [int(x[1:]) for x in args.at.split(",")]
    require(indices == sorted(set(indices)) and indices[-1] < length,
            f"choose increasing distinct poses within {length} frames")
    return indices


def motion(rows, args):
    thresholds = {"rise_px": args.min_rise_px, "move_px": args.min_move_px}
    first, last = rows[0], rows[-1]
    result = {"from_frame": first["frame"], "to_frame": last["frame"]}
    a, b = first["center_px"], last["center_px"]
    result["rise_px"] = a[1]-b[1] if a and b else None
    result["move_px"] = math.dist(a, b) if a and b else None
    for name, minimum in thresholds.items():
        value = result[name]
        if minimum is not None and (value is None or value < minimum):
            last["findings"].append({"kind": "unmeasurable" if value is None else "insufficient_motion",
                                     "metric": name, "minimum": minimum, "observed": value,
                                     "from_frame": first["frame"]})
    return result


def selection(indices):
    return ["--at", ",".join(f"f{i}" for i in indices)]


def exposures(args, info, indices, work):
    material = args.material is not None
    selector = args.material if material else args.object
    layer = "ViewLayer.CryptoMaterial" if material else "ViewLayer.CryptoObject"
    spp = info["spp"]
    pairs = args.matte_pairs or min(3, (spp+1)//2)
    options = ["--layers", "material" if material else "object", "--matte-pairs", str(pairs), "--quiet"]
    if not material:
        options.append("--matte-paths")
    # Keep temporary EXRs bounded even for long sequences. Each pair takes 16 bytes
    # per pixel in each exposure. A single large frame can exceed this batch budget.
    one = info["width"] * info["height"] * 32 * pairs
    batch = max(1, min(32, (256*1024*1024)//one))
    rows = []
    for i in range(0, len(indices), batch):
        group = indices[i:i+batch]
        settings = selection(group) + options
        with tempfile.TemporaryDirectory(dir=work) as tmp:
            full, isolated = Path(tmp)/"scene", Path(tmp)/"solo"
            film(args, [*settings, "--stills", full])
            film(args, [*settings, "--matte-solo", selector, "--stills", isolated])
            for frame in group:
                stem = f"f{frame:06d}"
                with plate(full/(stem+".exr"), layer) as scene, plate(isolated/(stem+".exr"), layer) as solo:
                    require(scene.size == (info["width"], info["height"]), "render size changed during measurement")
                    row, image = measure(scene, solo, selector, material, spp)
                findings = []
                if row["state"] in ("missing", "hidden", "unsampled"):
                    findings.append({"kind": row["state"]})
                else:
                    for key, threshold in [("visible_pixels", args.min_pixels), ("visible_fraction", args.min_visible)]:
                        if row[key] < threshold:
                            findings.append({"kind": "insufficient_coverage", "metric": key,
                                             "minimum": threshold, "observed": row[key]})
                rows.append({"frame": frame, **row, "findings": findings})
                if args.out or findings or frame in (indices[0], indices[-1]):
                    image.save(work/(stem+".png"))
    return rows


def previews(args, rows, work, destination):
    selected = [r for r in rows if args.out or r["findings"]]
    if not args.out and any("from_frame" in f for f in rows[-1]["findings"]) and rows[0] not in selected:
        selected.insert(0, rows[0])
    with output_dir(destination) as output:
        for folder in ("masks", "occlusion"):
            (output/folder).mkdir()
        for i in range(0, len(selected), 32):
            indices = [r["frame"] for r in selected[i:i+32]]
            film(args, [*selection(indices), "--pass", "beauty", "--quiet", "--stills", work/"beauty"])
        shutil.move(work/"beauty", output/"beauty")
        for row in selected:
            name = f"f{row['frame']:06d}.png"
            image = read(work/name)
            mask = bytearray(image.pixels)
            mask[0::4] = mask[2::4] = mask[1::4]
            Image(image.width, image.height, mask, False).save(output/"masks"/name)
            shutil.move(work/name, output/"occlusion"/name)
            row["images"] = {key: key+"/"+name for key in ("beauty", "occlusion", "masks")}


def visibility():
    parser = Parser(prog="goose-shot visibility", description=__doc__, allow_abbrev=False)
    parser.add_argument("film", help="trusted film name or .goose path")
    subject = parser.add_mutually_exclusive_group(required=True)
    subject.add_argument("--object", help="unique instance name or absolute object path")
    subject.add_argument("--material", help="exact material name, grouped across instances")
    when = parser.add_mutually_exclusive_group()
    when.add_argument("--at", default="f0", help="ordered pose list, e.g. f0,f60 (default f0)")
    when.add_argument("--range", help="inclusive frame range A:B")
    parser.add_argument("--min-pixels", type=float, default=1, help="minimum pixel equivalents per pose (default 1)")
    parser.add_argument("--min-visible", type=float, default=0, help="minimum fraction of isolated coverage (0–1)")
    parser.add_argument("--min-rise-px", type=float, help="minimum rise between the first and last poses")
    parser.add_argument("--min-move-px", type=float, help="minimum first-to-last centroid displacement")
    parser.add_argument("--out", type=Path, help="save all poses in a new or empty directory (default failures only)")
    parser.add_argument("--matte-pairs", type=int, help="EXR ID pairs (1–8)")
    parser.add_argument("--set", action="append", default=[], metavar="NAME=VALUE")
    for flag in ("draft", "fit"):
        parser.add_argument("--" + flag, action="store_true")
    for option in ("size", "spp", "jobs", "seed", "variant", "input", "clip", "ortho", "aperture"):
        parser.add_argument("--" + option)
    args = parser.parse_args()
    require(args.object or args.material, "supply a nonempty object or material name")
    require(math.isfinite(args.min_pixels) and args.min_pixels > 0, "min-pixels must be positive and finite")
    require(0 <= args.min_visible <= 1, "min-visible must be in [0,1]")
    require(args.matte_pairs is None or 1 <= args.matte_pairs <= 8, "matte-pairs must be in [1,8]")
    # A film may default to depth, which reports one sample. Layered mattes
    # use the full sample count, as does the beauty preview.
    info = json.loads(film(args, ["--pass", "beauty", "--info"]))
    dimensions(info["width"], info["height"])
    indices = poses(args, info["frames"])
    for value in (args.min_rise_px, args.min_move_px):
        if value is not None:
            require(math.isfinite(value) and value >= 0 and len(indices) >= 2,
                    "motion needs at least two frames and a finite nonnegative threshold")
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build", prefix=".visibility-") as tmp:
        work = Path(tmp)
        rows = exposures(args, info, indices, work)
        movement = motion(rows, args) if len(rows) > 1 else None
        failures = sum(bool(r["findings"]) for r in rows)
        destination = args.out
        if failures or destination:
            destination = destination or Path("build")/work.name[1:]
            previews(args, rows, work, destination)
    return {"status": "fail" if failures else "pass", "film": args.film, "object": args.object,
            "material": args.material, "size": [info["width"], info["height"]], "spp": info["spp"],
            "min_pixels": args.min_pixels, "min_visible": args.min_visible, "motion": movement,
            "min_rise_px": args.min_rise_px, "min_move_px": args.min_move_px,
            "frames": rows, "failed_frames": failures, "out": str(destination) if destination else None}


if __name__ == "__main__":
    raise SystemExit(command("visibility", visibility))
