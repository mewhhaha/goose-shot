"""Make a private, offline comparison of a numbered source sequence and Footfall.

Run from the checkout root. The input must be a local recording you can
use, or the directory containing LaSOT's eight-digit JPEG names. The
result embeds source images. Do not publish it without permission.
"""
import argparse
import base64
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
ANIMALS = ("dog", "cat", "horse")
FEET = ("ForeL", "ForeR", "HindL", "HindR")


def alignment(record, second=False):
    """Align the clocks in source-image units, then pick the nearest film key."""
    if second:
        other = record["second"]
        first = other["start"]
        last = other["end"]
        period = last - first
        lead = other["lead_left"]
        events = other["feet"]
        # The cat's near hind foot is the second hind touchdown.
        # Its far hind is obscured. Use the same foot on the chosen lead.
        origin = first - period * other["clock_phase"]
    else:
        origin = record["source_origin"]
        period = record["source_period"]
        lead = record["lead_left"]
        events = {foot: [values[k]["source_frame"] for k in ("land", "lift")]
                  for foot, values in record["feet"].items()}
        # Keep the original order of the footage through a cycle boundary.
        # The separate historical horse silhouette uses another image clock.
        images = [i for pair in events.values() for i in pair]
        if record["animal"] != "horse":
            images.extend(p["source_frame"] for p in record["comparison"])
        first = min(images)
        last = max(first + period, max(images))

    length = record["period_frames"]
    # Give half-key ties to the next pose. Alternating round-to-even ties
    # would hold every other key for three images at a 2:1 rate.
    keys = [math.floor(((i-origin) % period) * length / period + .5) % length
            for i in range(first, last+1)]
    # Contact flags here refer to 60 Hz skinned poses, not subframe times.
    swap = int(lead != record["lead_left"])
    contacts = {}
    for i, foot in enumerate(FEET):
        pair = record["feet"][FEET[i ^ swap]]
        contacts[foot] = [pair["land"]["key"], pair["lift"]["key"]]
    return dict(animal=record["animal"], second=second, lead=lead, first=first,
                last=last, period=period, length=length, keys=keys, events=events,
                contacts=contacts)


def source_images(source, plan, first_image, work):
    """Decode by image number. Presentation timestamps may be slowed or absent."""
    source = source.resolve()
    count = plan["last"] - plan["first"] + 1
    if source.is_dir():
        if first_image:
            raise ValueError("--first-image applies to videos only")
        sequence = [source / f"{n:08d}.jpg" for n in range(plan["first"], plan["last"]+1)]
        for p in sequence:
            if not p.is_file():
                raise ValueError(f"missing reference image {p.name}")
        return sequence
    if not source.is_file():
        raise ValueError(f"missing local recording {source}")
    start = plan["first"] - first_image
    if start < 0:
        raise ValueError(f"need image {plan['first']} before this recording starts")
    if not shutil.which("ffmpeg"):
        raise ValueError("FFmpeg is required for video input")
    # Keep one output per decoded frame, even when the frame rate varies.
    # FFmpeg 5.1 renamed the option and recent versions reject the old name.
    options = subprocess.run(["ffmpeg", "-v", "error", "-h", "long"], capture_output=True, text=True).stdout
    timing = ["-fps_mode", "passthrough"] if "-fps_mode" in options else ["-vsync", "0"]
    subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-protocol_whitelist", "file",
        "-threads", "1", "-i", str(source), "-map", "0:v:0", "-an", "-filter_threads", "1",
        "-vf", f"trim=start_frame={start}:end_frame={start+count},scale='min(768,iw)':-2",
        *timing, "-threads", "1", "-q:v", "2", "-start_number", "0",
        str(work / "image-%04d.jpg")
    ], check=True)
    sequence = sorted(work.glob("image-*.jpg"))
    if len(sequence) != count:
        raise ValueError(f"expected source images {plan['first']}–{plan['last']}, found {len(sequence)}")
    return sequence


def render(plan, work):
    """Use one unblurred atlas on the matching lead, including the opposite dog lead."""
    name = plan["animal"]
    output = work.relative_to(ROOT) / "stride.png"
    subprocess.run([
        "./goose-shot", "rig/footfall", "--set", f"animal={ANIMALS.index(name)}",
        "--set", "gait=3", "--set", "view=0", "--set", f"lead_left={int(plan['lead'])}",
        "--size", "640x360", "--spp", "2", "--bounces", "1", "--jobs", "2",
        "--columns", "5", "--range", f"0:{plan['length']-1}", "--atlas", str(output)
    ], cwd=ROOT, check=True, stdout=sys.stderr)
    return ROOT / output


def encode(path):
    return base64.b64encode(path.read_bytes()).decode("ascii")


def document(plan, sequence, atlas):
    meta = json.loads(atlas.with_suffix(".json").read_text())
    frames = meta["frames"]
    if (meta["fps"] != 60 or meta["origin"] != "top-left" or
            [r["source"] for r in frames] != list(range(plan["length"])) or
            any(r["rect"][2:] != [640, 360] for r in frames)):
        raise ValueError("unexpected Footfall atlas layout or frame order")
    if len(sequence) != len(plan["keys"]):
        raise ValueError("source frames and mapped keys differ in length")
    # Only numbers, fixed labels and base64 media enter the template.
    payload = dict(plan, rects=[r["rect"] for r in frames],
                   atlas=encode(atlas), images=[encode(p) for p in sequence])
    template = Path(__file__).with_suffix(".html").read_text(encoding="utf-8")
    return template.replace("__STRIDE_DATA__", json.dumps(payload, separators=(",", ":")))


def main():
    parser = argparse.ArgumentParser(description="Review a recording beside a Footfall gallop offline.")
    parser.add_argument("animal", choices=ANIMALS)
    parser.add_argument("source", type=Path, help="Local video or directory of numbered JPEGs")
    parser.add_argument("--second", action="store_true", help="Compare another stride (use the LaSOT cat-9 image directory for the cat)")
    parser.add_argument("--first-image", type=int, default=0,
                        help="Original image number of the first frame in a trimmed video")
    parser.add_argument("--output", type=Path, help="New .html file (defaults to build/)")
    args = parser.parse_args()
    if args.first_image < 0:
        parser.error("--first-image must be nonnegative")
    suffix = "-second" if args.second else ""
    output = args.output or ROOT / "build" / f"review-{args.animal}{suffix}.html"
    if output.suffix.lower() != ".html" or output.exists():
        parser.error("choose a new .html file to keep existing work intact")
    data = ROOT / "docs/site/footfall-reference.json"
    records = json.loads(data.read_text())
    plan = alignment(next(r for r in records if r["animal"] == args.animal), args.second)
    try:
        (ROOT / "build").mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="stride-") as tmp:
            work = Path(tmp)
            sequence = source_images(args.source, plan, args.first_image, work)
            code = document(plan, sequence, render(plan, work))
        with output.open("x", encoding="utf-8") as file:
            file.write(code)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Could not make comparison. {error}\n")
    print(f"{output}  images {plan['first']}–{plan['last']}  {plan['length']} poses")
    print("Contains local reference images. Keep private unless you have permission to share.")


if __name__ == "__main__":
    main()
