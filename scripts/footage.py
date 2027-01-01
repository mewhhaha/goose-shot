"""Turn a video or photos of a moving animal into the angles of its legs over one stride."""
import json
import math
from pathlib import Path
import re
import shutil
import statistics
import subprocess as sp

from review_image import Image, Parser, command, output_dir, read, require

LEGS = ("near_fore", "far_fore", "near_hind", "far_hind")
BEATS = 16  # angles kept for one stride
SUFFIXES = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff", ".ppm"}
SPAN = re.compile(r"(\d+)-(\d+)")
HOW = ("Pixels from the upper left of each frame. hip and shoulder are the joints, not the outline. "
       "Each leg lists knee, hock and the joint above the toes, or elbow, wrist and the joint above the toes. "
       "On a hoofed animal the last one is the top edge of the hoof, not the fetlock. "
       "near is the side facing the camera. Leave null what is hidden. down lists the legs on the ground. "
       "Optional: back, the middle of the spine, ground, the height of the floor, and far_hip and far_shoulder "
       "where they don't line up with the near ones.")


def ffmpeg(*args, stdin=None):
    require(shutil.which("ffmpeg") and shutil.which("ffprobe"), "install FFmpeg to read videos and photos")
    done = sp.run(["ffmpeg", "-v", "error", "-nostdin" if stdin is None else "-y", "-protocol_whitelist", "file,pipe", *map(str, args)],
                  input=stdin, capture_output=True)
    require(done.returncode == 0, f"FFmpeg could not read this file: {done.stderr.decode(errors='replace').strip()[-400:]}")
    return done.stdout


def probe(path):
    require(shutil.which("ffprobe"), "install FFmpeg to read videos and photos")
    done = sp.run(["ffprobe", "-v", "error", "-protocol_whitelist", "file", "-select_streams", "v:0", "-show_entries",
                   "stream=width,height,duration:format=duration", "-of", "json", str(path)], capture_output=True, text=True)
    require(done.returncode == 0, f"FFmpeg could not read {path}")
    info = json.loads(done.stdout)
    require(info.get("streams"), f"no picture in {path}")
    stream = info["streams"][0]
    return stream["width"], stream["height"], float(stream.get("duration") or info.get("format", {}).get("duration") or 0)


def numbers(text, count, what):
    require(re.fullmatch(r"\d+(?:[,x]\d+)*", text or ""), f"expected {what}")
    values = [int(x) for x in re.split("[,x]", text)]
    require(len(values) == count and min(values[-2:]) > 0, f"expected {what}")
    return values


def pick(text, count):
    """1-12,14 as indices from zero."""
    chosen = []
    for part in text.split(","):
        span = SPAN.fullmatch(part)
        require(span or part.isdigit(), "expected cells such as 1-12 or 8-20,22")
        a, b = map(int, span.groups()) if span else (int(part), int(part))
        require(1 <= a <= b <= count, f"cells run from 1 to {count}")
        chosen += range(a-1, b)
    return chosen


# --- frames ---------------------------------------------------------------

def extract(args, out):
    """Save the frames of one stride, a sheet to read them from and a file to fill in."""
    source = args.source
    crop = ""
    if args.crop:
        x, y, w, h = numbers(args.crop, 4, "--crop X,Y,W,H")
        crop = f"crop={w}:{h}:{x}:{y},"
    fit = f"scale='min({args.width},iw)':-2:flags=area"
    seconds = args.seconds
    if source.is_dir():
        files = sorted((p for p in source.iterdir() if p.suffix.lower() in SUFFIXES),
                       key=lambda p: [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", p.name)])
        files = [files[i] for i in pick(args.cells, len(files))] if args.cells else files
        jobs = [(["-i", p], crop + fit) for p in files]
    elif args.grid:
        columns, rows = numbers(args.grid, 2, "--grid COLUMNSxROWS")
        cells = pick(args.cells, columns*rows) if args.cells else range(columns*rows)
        cut = lambda i: f"{crop}crop=iw/{columns}:ih/{rows}:iw*{i % columns}/{columns}:ih*{i // columns}/{rows},{fit}"
        jobs = [(["-i", source], cut(i)) for i in cells]
    else:
        length = probe(source)[2]
        require(args.end is not None, "give --from and --to, the same pose one stride apart, in seconds")
        require(0 <= args.start < args.end <= length + 1e-3, f"choose --from and --to within 0 and {length:.3f} seconds")
        seconds = seconds or args.end - args.start
        jobs = [(["-ss", f"{args.start + (args.end-args.start)*k/args.count:.6f}", "-i", source], crop + fit)
                for k in range(args.count)]
    require(4 <= len(jobs) <= 48, f"a stride needs 4 to 48 frames, found {len(jobs)}")
    picture = ["-frames:v", 1, "-c:v", "png"]
    if args.grid and not source.is_dir():
        # A scan can be huge, so open it once for all its photos.
        whole = "".join(f"[s{k}]" for k in range(len(jobs)))
        cuts = ";".join(f"[s{k}]{how},format=rgb24[o{k}]" for k, (_, how) in enumerate(jobs))
        ends = [x for k in range(len(jobs)) for x in ("-map", f"[o{k}]", *picture, out / f"f{k+1}.png")]
        ffmpeg("-i", source, "-filter_complex", f"[0:v]split={len(jobs)}{whole};{cuts}", *ends)
    else:
        for k, (read_from, how) in enumerate(jobs):
            ffmpeg(*read_from, "-vf", how + ",format=rgb24", *picture, out / f"f{k+1}.png")
    for k in range(len(jobs)):
        require((out / f"f{k+1}.png").is_file(), f"no frame {k+1} in {source}")
    frames = []
    for k in range(len(jobs)):
        head = (out / f"f{k+1}.png").read_bytes()[16:24]
        size = [int.from_bytes(head[:4], "big"), int.from_bytes(head[4:], "big")]
        frames.append({"frame": k+1, "size": size, "hip": None, "shoulder": None, "back": None, "ground": None,
                       **{leg: None for leg in LEGS}, "down": None})
    marks = {"version": 1, "how": HOW, "name": args.name, "facing": args.facing, "seconds": seconds,
             **({"half": True} if args.half else {}), "frames": frames}
    text = json.dumps(marks, indent=1)
    text = re.sub(r"\[\s+(-?[\d.]+),\s+(-?[\d.]+)\s+\]", r"[\1, \2]", text)
    (out / "marks.json").write_text(text + "\n")
    return marks


# --- marks ----------------------------------------------------------------

def point(value, what):
    if value is None:
        return None
    require(isinstance(value, list) and len(value) == 2 and all(type(x) in (int, float) and abs(x) < 1e5 for x in value),
            f"{what} is a pair of pixels or null")
    return float(value[0]), float(value[1])


def load(folder):
    path = folder / "marks.json"
    require(path.is_file(), f"no marks.json in {folder}. Start with a video or photos and --out")
    require(path.stat().st_size < 1 << 22, "marks.json is larger than 4 MiB")
    marks = json.loads(path.read_text())
    require(isinstance(marks, dict) and marks.get("version") == 1 and isinstance(marks.get("frames"), list), "expected version 1 marks")
    require(4 <= len(marks["frames"]) <= 48, "a stride needs 4 to 48 frames")
    require(marks.get("facing") in ("left", "right"), "facing is left or right")
    seconds = marks.get("seconds")
    require(seconds is None or type(seconds) in (int, float) and .02 <= seconds <= 20, "seconds of one stride must be within 0.02 to 20")
    rows = []
    for k, item in enumerate(marks["frames"]):
        where = f"frame {k+1}"
        require(isinstance(item, dict), f"{where} is not an object")
        row = {name: point(item.get(name), f"{where} {name}") for name in ("hip", "shoulder", "far_hip", "far_shoulder", "back")}
        ground = item.get("ground")
        require(ground is None or type(ground) in (int, float), f"{where} ground is the height of the floor in pixels")
        row["ground"] = ground
        for leg in LEGS:
            value = item.get(leg)
            require(value is None or isinstance(value, list) and len(value) == 3, f"{where} {leg} lists three points")
            row[leg] = value and [point(p, f"{where} {leg}") for p in value]
        down = item.get("down")
        require(down is None or isinstance(down, list) and set(down) <= set(LEGS), f"{where} down lists some of {' '.join(LEGS)}")
        row["down"] = down
        rows.append(row)
    half = marks.get("half", False)
    require(type(half) is bool, "half is true or false")
    return marks, rows


def whole(marks, rows):
    """Both halves of an even gait when the photos show the first one."""
    if not marks.get("half"):
        return rows
    def other(row):
        # The far legs do in the second half what the near ones did in the first.
        twin = {**row, **{leg: row[("far" if leg.startswith("near") else "near")+leg[leg.index("_"):]] for leg in LEGS}}
        for joint in ("hip", "shoulder"):
            if row[joint] and row.get("far_"+joint):
                twin[joint], twin["far_"+joint] = row["far_"+joint], row[joint]
        if row["down"] is not None:
            twin["down"] = [("far" if leg.startswith("near") else "near")+leg[leg.index("_"):] for leg in row["down"]]
        return twin
    return rows+[other(row) for row in rows]


def chain(row, leg):
    """Root, knee, hock and foot of a leg, as far as they are marked."""
    joint = "shoulder" if leg.endswith("fore") else "hip"
    root = leg.startswith("far") and row.get("far_"+joint) or row[joint]
    return [root, *(row[leg] or [None]*3)]


def slopes(row, leg, ahead):
    """Degrees of the three bones from straight down, forwards positive."""
    limb = chain(row, leg)
    return [None if a is None or b is None or a == b else math.degrees(math.atan2(ahead*(b[0]-a[0]), b[1]-a[1]))
            for a, b in zip(limb, limb[1:])]


def fit(samples, waves=6):
    """A smooth closed curve near (phase, value) points, as evenly spaced values.

    Uneven points and hidden stretches are fine. Fast wobbles cost more, and
    the points themselves tell how much: each one should follow from the
    rest (generalised cross-validation). Shaky marks give a calmer curve.
    """
    n, count = 2*waves+1, len(samples)
    basis = lambda t: [1.0] + [f(math.tau*w*t) for w in range(1, waves+1) for f in (math.cos, math.sin)]
    seen = [(basis(t), y) for t, y in samples]
    gram = [[sum(b[i]*b[j] for b, _ in seen)/count for j in range(n)] for i in range(n)]
    right = [sum(b[i]*y for b, y in seen)/count for i in range(n)]
    best = None
    for step in range(9):
        stiff = 5e-6*3**step
        # Solve for the curve and, next to it, for how freely it can bend.
        rows = [gram[i]+[right[i]]+gram[i] for i in range(n)]
        for i in range(1, n):
            rows[i] = rows[i][:i]+[rows[i][i]+stiff*((i+1)//2)**4]+rows[i][i+1:]
        for i in range(n):
            pivot = max(range(i, n), key=lambda k: abs(rows[k][i]))
            rows[i], rows[pivot] = rows[pivot], rows[i]
            rows[i] = [x/rows[i][i] for x in rows[i]]
            for k in range(n):
                if k != i and rows[k][i]:
                    f = rows[k][i]
                    rows[k] = [x-f*y for x, y in zip(rows[k], rows[i])]
        terms = [row[n] for row in rows]
        free = sum(rows[i][n+1+i] for i in range(n))
        off = sum((y-sum(c*x for c, x in zip(terms, b)))**2 for b, y in seen)/count
        score = (off+1e-4)/max(1e-3, 1-free/count)**2
        if best is None or score < best[0]:
            best = score, terms
    return [sum(c*b for c, b in zip(best[1], basis(k/BEATS))) for k in range(BEATS)]


def support(rows, leg):
    """Where the foot lands and its share of the stride on the ground."""
    n = len(rows)
    down = [leg in row["down"] for row in rows]
    starts = [k for k in range(n) if down[k] and not down[k-1]]
    if len(starts) != 1:
        return None
    length = next(k for k in range(1, n+1) if not down[(starts[0]+k) % n])
    return ((starts[0]-.5)/n) % 1, length/n


def unwrap(values):
    out = []
    for x in values:
        if x is not None and out:
            last = next((y for y in reversed(out) if y is not None), None)
            if last is not None:
                x += 360*round((last-x)/360)
        out.append(x)
    return out


def solve(marks, rows):
    """Angles of each bone from touchdown to touchdown, averaged over the two sides."""
    rows = whole(marks, rows)
    n = len(rows)
    ahead = 1 if marks["facing"] == "right" else -1
    require(all(row["down"] is not None for row in rows), "say in every frame which legs are down, [] for none")
    landings = {leg: support(rows, leg) for leg in LEGS}
    notes = []
    for pair in ("fore", "hind"):
        near, far = landings["near_"+pair], landings["far_"+pair]
        require(near or far, f"no {pair} leg is down once and up once. Mark down in every frame")
        if not (near and far):
            # A hidden far leg takes the other half of an even gait.
            known = near or far
            landings["far_"+pair if near else "near_"+pair] = ((known[0]+.5) % 1, known[1])
            notes.append(f"the {'far' if near else 'near'} {pair} leg was never marked down. It is half a stride after the other")
    result = {"version": 1, "name": marks.get("name") or "Moving", "seconds": marks.get("seconds")}
    duty, sizes, seen = {}, {}, {}
    for pair in ("fore", "hind"):
        legs = ["near_"+pair, "far_"+pair]
        duty[pair] = statistics.mean(landings[leg][1] for leg in legs)
        tables = []
        used = {}
        for leg in legs:
            bones = [unwrap(bone) for bone in zip(*[slopes(r, leg, ahead) for r in rows])]
            if any(x is not None for x in bones[0]):
                used[leg] = bones
        for bone in range(3):
            samples = []
            for leg in used:
                # Both sides go through the same motion at their own time. Stretch
                # each so that it leaves the ground at the same moment.
                start, share = landings[leg]
                mine = []
                for k, x in enumerate(used[leg][bone]):
                    if x is not None:
                        own = (k/n-start) % 1
                        own = own*duty[pair]/share if own < share else duty[pair] + (own-share)*(1-duty[pair])/(1-share)
                        mine.append((own, x))
                if samples and mine:
                    shift = 360*round((statistics.mean(x for _, x in samples)-statistics.mean(x for _, x in mine))/360)
                    mine = [(t, x+shift) for t, x in mine]
                samples += mine
            what = f"{('upper', 'middle', 'lower')[bone]} {pair} bone"
            require(len(samples) >= 4, f"mark the {what} in at least four frames")
            phases = sorted(t for t, _ in samples)
            gap = max(b-a for a, b in zip(phases, phases[1:]+[phases[0]+1]))
            require(gap <= .5, f"the {what} is hidden for half of the stride. Mark more frames")
            if gap > .26:
                notes.append(f"the {what} is a guess over {gap:.0%} of the stride")
            tables.append([round(x, 1) for x in fit(samples)])
        result[pair] = tables
        seen[pair] = len(used)
        links = []
        for bone in range(3):
            found = [math.dist(a, b) for r in rows for leg in legs for a, b in [chain(r, leg)[bone:bone+2]]
                     if a is not None and b is not None]
            # Seen from the side a bone can only look shorter than it is.
            links.append(statistics.quantiles(found, n=4)[2] if len(found) > 1 else found[0])
        sizes[pair] = sum(links)
    result["duty"] = [round(duty["fore"], 3), round(duty["hind"], 3)]
    # Where the forefeet stand against the shoulder, in lengths of the leg.
    stands = [ahead*(limb[3][0]-limb[0][0])/sizes["fore"] for r in rows for leg in ("near_fore", "far_fore")
              for limb in [chain(r, leg)] if leg in r["down"] and limb[0] and limb[3]]
    if len(stands) > 1:
        result["ahead"] = round(statistics.mean(stands), 3)
    # How far a foot on the ground falls behind its joint tells the speed.
    back = []
    for k in range(n):
        a, b = rows[k-1], rows[k]
        for leg in LEGS:
            if leg in a["down"] and leg in b["down"]:
                p, q = chain(a, leg), chain(b, leg)
                if p[0] and p[3] and q[0] and q[3]:
                    back.append(ahead*((p[3][0]-p[0][0])-(q[3][0]-q[0][0]))*n/sizes[leg[leg.index("_")+1:]])
    if len(back) >= 3 and statistics.mean(back) > .2:
        result["stride"] = round(statistics.mean(back), 3)
    zero = landings["near_hind"][0]
    near, far = ("L", "R") if marks["facing"] == "left" else ("R", "L")
    order = {("near_"+p if side == near else "far_"+p): i for i, (p, side) in
             enumerate((p, s) for p in ("fore", "hind") for s in "LR")}
    phases = [0.0]*4
    for leg, i in order.items():
        phases[i] = round((landings[leg][0]-zero) % 1, 3) % 1
    result["phases"] = phases
    # The trunk over the ground, in lengths of the straightened leg below it.
    if all(r["ground"] is not None and r["hip"] and r["shoulder"] for r in rows):
        for name, root, pair in (("hips", "hip", "hind"), ("shoulders", "shoulder", "fore")):
            samples = [((k/n-zero) % 1, (r["ground"]-r[root][1])/sizes[pair]) for k, r in enumerate(rows)]
            result[name] = [round(x, 4) for x in fit(samples)]
        backs = []
        for k, r in enumerate(rows):
            if r["back"]:
                a, b, c = r["hip"], r["back"], r["shoulder"]
                angle = lambda p, q: math.atan2(p[1]-q[1], ahead*(q[0]-p[0]))
                backs.append(((k/n-zero) % 1, math.degrees(angle(a, b)-angle(b, c))/2))
        if len(backs) == n:
            # The outline of the back is always a little round. Count from its straightest.
            curve = fit(backs)
            result["back"] = [round(x-min(curve)-1, 1) for x in curve]
    result["pixels"] = {k: round(v, 1) for k, v in sizes.items()}
    return result, notes


# --- pictures -------------------------------------------------------------

def line(image, a, b, color, thick=1.6):
    """A straight line on an RGBA bytearray of (width, height, pixels)."""
    w, h, px = image
    steps = max(1, int(2*math.dist(a, b)))
    r = int(thick)+1
    for k in range(steps+1):
        x = a[0]+(b[0]-a[0])*k/steps
        y = a[1]+(b[1]-a[1])*k/steps
        for j in range(int(y)-r, int(y)+r+1):
            for i in range(int(x)-r, int(x)+r+1):
                if 0 <= i < w and 0 <= j < h and (i+.5-x)**2+(j+.5-y)**2 <= thick*thick:
                    px[4*(j*w+i):4*(j*w+i)+3] = color


COLORS = {"near_fore": bytes((255, 176, 32)), "far_fore": bytes((150, 96, 20)),
          "near_hind": bytes((48, 200, 255)), "far_hind": bytes((24, 104, 140)), "trunk": bytes((240, 240, 240))}


def skeleton(image, row, move=lambda p: p):
    for leg in reversed(LEGS):
        limb = chain(row, leg)
        for a, b in zip(limb, limb[1:]):
            if a and b:
                line(image, move(a), move(b), COLORS[leg])
    spine = [p for p in (row["hip"], row.get("back"), row["shoulder"]) if p]
    for a, b in zip(spine, spine[1:]):
        line(image, move(a), move(b), COLORS["trunk"])


def scaled(path, width, height):
    """A picture fitted into a cell on grey. Returns its pixels, scale and corner."""
    w, h = read(path).size
    s = min(width/w, height/h)
    a, b = max(1, round(w*s)), max(1, round(h*s))
    raw = ffmpeg("-i", path, "-vf", f"scale={a}:{b}:flags=area,pad={width}:{height}:{(width-a)//2}:{(height-b)//2}:0x303438",
                 "-f", "rawvideo", "-pix_fmt", "rgba", "pipe:1")
    require(len(raw) == width*height*4, f"could not scale {path}")
    return bytearray(raw), s, ((width-a)//2, (height-b)//2)


def sheet(cells, width, height, columns):
    """Join RGBA cells, left to right and down."""
    rows = math.ceil(len(cells)/columns)
    gap = 4
    w, h = columns*(width+gap)-gap, rows*(height+gap)-gap
    out = bytearray(b"\xff\xff\xff\xff"*(w*h))
    for k, cell in enumerate(cells):
        x, y = k % columns*(width+gap), k//columns*(height+gap)
        for j in range(height):
            at = 4*((y+j)*w+x)
            out[at:at+4*width] = cell[4*j*width:4*(j+1)*width]
    return Image(w, h, bytes(out), False)


def overlay(folder, rows):
    cells = []
    w, h = read(folder / "f1.png").size
    width, height = 420, max(2, round(420*h/w))
    for k, row in enumerate(rows):
        px, s, (x, y) = scaled(folder / f"f{k+1}.png", width, height)
        skeleton((width, height, px), row, lambda p: (p[0]*s+x, p[1]*s+y))
        cells.append(px)
    return sheet(cells, width, height, min(4, len(cells)))


def footage():
    p = Parser(prog="goose-shot footage", description=__doc__)
    p.add_argument("source", type=Path, help="a video, a folder of photos, a sheet of photos with --grid, or a folder whose marks.json you filled in")
    p.add_argument("--out", type=Path, help="new folder for frames and marks.json")
    p.add_argument("--from", dest="start", type=float, default=0, metavar="SECONDS", help="one pose in the video")
    p.add_argument("--to", dest="end", type=float, metavar="SECONDS", help="the same pose one stride later")
    p.add_argument("--count", type=int, default=12, help="frames over the stride, 4 to 48")
    p.add_argument("--grid", metavar="CxR", help="columns and rows of photos on one sheet")
    p.add_argument("--cells", metavar="1-12", help="which photos make one stride")
    p.add_argument("--crop", metavar="X,Y,W,H", help="part of each source picture to use")
    p.add_argument("--seconds", type=float, help="how long one stride takes, when the source doesn't tell")
    p.add_argument("--half", action="store_true", help="the frames show half a stride of a walk or trot. The other half is its mirror")
    p.add_argument("--facing", choices=["left", "right"], default="right", help="where the animal is heading")
    p.add_argument("--name", default="Moving", help="name of the clip this will make")
    p.add_argument("--width", type=int, default=960, help="widest frame to save")
    args = p.parse_args()
    require(args.source.exists(), f"not found: {args.source}")
    require(4 <= args.count <= 48, "choose 4 to 48 frames")
    require(160 <= args.width <= 1920, "width must be within 160 to 1920")
    require(re.fullmatch(r"[A-Za-z][A-Za-z0-9 _-]{0,31}", args.name), "a name has up to 32 letters, digits, spaces, - or _")
    require(args.seconds is None or .02 <= args.seconds <= 20, "a stride lasts 0.02 to 20 seconds")
    if args.out:
        with output_dir(args.out) as out:
            marks = extract(args, out)
        return {"status": "pass", "frames": len(marks["frames"]), "seconds": marks["seconds"], "marks": str(args.out / "marks.json"),
                "next": f"look at each f*.png in {args.out}, fill in marks.json, then run ./goose-shot footage {args.out}"}
    require(args.source.is_dir(), "choose a new folder with --out")
    marks, rows = load(args.source)
    stride, notes = solve(marks, rows)
    for name in ("stride.json", "bones.png"):
        (args.source / name).unlink(missing_ok=True)
    (args.source / "stride.json").write_text(json.dumps(stride) + "\n")
    overlay(args.source, rows).save(args.source / "bones.png")
    bend = lambda t: [round(180-max(abs(a-b) for a, b in zip(t[0], t[1]))), round(180-min(abs(a-b) for a, b in zip(t[0], t[1])))]
    return {"status": "pass", "stride": str(args.source / "stride.json"), "bones": str(args.source / "bones.png"),
            "duty": stride["duty"], "phases": stride["phases"], "elbow_deg": bend(stride["fore"]), "knee_deg": bend(stride["hind"]),
            "trunk": "hips" in stride, "back": "back" in stride, "notes": notes}


if __name__ == "__main__":
    raise SystemExit(command("footage", footage))
