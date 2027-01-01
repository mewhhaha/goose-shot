"""Put an animation next to photos or a film of a real animal, pose by pose."""
from bisect import bisect_right
import json
import math
import os
from pathlib import Path
import re
import statistics
import struct
import subprocess as sp
import tempfile

from footage import LEGS, chain, ffmpeg, load, scaled, sheet, skeleton, slopes, solve, whole
from motion import Clip, call, read_glb
from review_image import Parser, command, read, require

ROOT = Path(__file__).resolve().parent.parent
BONES = {"fore": ("shoulder to elbow", "elbow to wrist", "wrist to paw"),
         "hind": ("hip to knee", "knee to hock", "hock to paw")}
JOINTS = {"fore": ("Shoulder", "Elbow", "Carpus", "Fore"), "hind": ("Hip", "Stifle", "Hock", "Hind")}


def tool():
    worker = os.environ.get("SHOT_WORKER")
    folder = Path("build") / "workers" / worker if worker else Path("build")
    exe = (folder / "beside_tool").resolve()
    env = {**os.environ, "SHOT_WASM_CACHE": os.environ.get("SHOT_WASM_CACHE", str(folder / ".goosew"))}
    done = sp.run([ROOT / "scripts" / "build", ROOT / "scripts" / "beside.goose", exe], capture_output=True, text=True, env=env)
    require(done.returncode == 0, f"unable to build the side view: {done.stderr.strip()[-2000:]}")
    return exe


class Actor:
    """The legs of a skeleton seen from the side, at any second of its clip."""

    def __init__(self, path, index, near):
        clip = Clip(path, index)
        far = "R" if near == "L" else "L"
        try:
            limbs = {f"{side}_{pair}": [clip.find(j + hand) for j in JOINTS[pair]]
                     for side, hand in (("near", near), ("far", far)) for pair in ("fore", "hind")}
        except ValueError as error:
            raise ValueError("beside needs a four-legged skeleton from bind or quad") from error
        self.times = [t-clip.times[0] for t in clip.times]
        # Distance ahead and height of each joint at every key.
        self.limbs = {leg: [[(pose[0][2], pose[0][1]) for pose in clip.world[j]] for j in joints] for leg, joints in limbs.items()}
        self.stride = self.repeat()

    def points(self, leg, t):
        t = min(max(t, 0), self.times[-1])
        k = min(bisect_right(self.times, t), len(self.times)-1)-1
        u = (t-self.times[k])/(self.times[k+1]-self.times[k])
        return [(a[0]+u*(b[0]-a[0]), a[1]+u*(b[1]-a[1])) for a, b in ((joint[k], joint[k+1]) for joint in self.limbs[leg])]

    def slopes(self, leg, t):
        p = self.points(leg, t)
        return [math.degrees(math.atan2(b[0]-a[0], a[1]-b[1])) for a, b in zip(p, p[1:])]

    def at(self, phase):
        """Seconds of a share of the first stride."""
        return phase % 1*self.stride

    def repeat(self):
        """Seconds until all legs are back where they started."""
        length, n = self.times[-1], min(400, 2*len(self.times))
        step = length/n
        poses = [[x for leg in self.limbs for x in self.slopes(leg, k*step)] for k in range(n+1)]
        def apart(lag):
            picks = range(0, n+1-lag, max(1, (n+1-lag)//24))
            return statistics.mean(abs(turned(x-y)) for k in picks for x, y in zip(poses[k], poses[k+lag]))
        gaps = [apart(lag) for lag in range(1, n+1)]
        require(max(gaps) > 3, "the legs of this clip hardly move")
        # The first time they return, past the peak of being somewhere else.
        limit = max(2.5, .12*max(gaps))
        away = next(k for k, x in enumerate(gaps) if x > 3*limit or x == max(gaps))
        for k in range(away, n):
            if gaps[k] <= limit and gaps[k] <= gaps[k-1] and (k+1 == n or gaps[k] <= gaps[k+1]):
                # Between the samples the lowest point lies on a parabola.
                a, b, c = gaps[k-1], gaps[k], gaps[k+1] if k+1 < n else gaps[k-1]
                return min(length, (k+1+(.5*(a-c)/(a-2*b+c) if a-2*b+c > 1e-9 else 0))*step)
        return length


def turned(x):
    return (x+180) % 360-180


def match(actor, marked, n):
    """The share of a stride that fits the first photo best."""
    def error(shift):
        return statistics.mean(abs(turned(x-y)) for k, leg, seen in marked
                               for x, y in zip(seen, actor.slopes(leg, actor.at(k/n+shift))) if x is not None)
    best = min((k/48 for k in range(48)), key=error)
    return min((best+k/480 for k in range(-10, 11)), key=error) % 1


def pick_clip(path, wanted):
    """The index of a clip, and a name for it. Films export clips without one."""
    data = path.read_bytes()
    doc = read_glb(path)[0]
    clips = doc.get("animations", [])
    require(clips, f"{path.name} has no animation")
    names = [c.get("name") or f"Clip {i}" for i, c in enumerate(clips)]
    if wanted is None or wanted in names:
        index = names.index(wanted) if wanted else 0
    else:
        require(wanted.isdigit() and int(wanted) < len(names), f"no clip {wanted!r}. Clips: {', '.join(names)}")
        index = int(wanted)
    if not clips[index].get("name"):
        clips[index]["name"] = names[index]
        text = json.dumps(doc).encode()
        text += b" "*(-len(text) % 4)
        rest = data[20+struct.unpack_from("<I", data, 12)[0]:]
        path.write_bytes(struct.pack("<4sIII4s", b"glTF", 2, 20+len(text)+len(rest), len(text), b"JSON")+text+rest)
    return index, names[index]


def draw(args, work, exe, name, actor, marks, rows, pictures, when):
    """Render each pose at the size and place of its photo and join them."""
    n = len(rows)
    facing = marks["facing"]
    ahead = 1 if facing == "right" else -1
    # Show both animals at the same size and place where the marks allow it.
    fw, fh = read(pictures[0]).size
    width, height = args.width, max(2, round(args.width*fh/fw))
    points = {leg: [actor.points(leg, t) for t in when] for leg in LEGS}
    limb = {pair: sum(math.dist(a, b) for a, b in zip(points["near_"+pair][0], points["near_"+pair][0][1:])) for pair in BONES}
    size = None
    if all(r["down"] is not None for r in rows):
        try:
            size = solve(marks, rows)[0]["pixels"]
        except ValueError:
            pass  # too few marks for a stride can still show a pose
    per_metre = statistics.mean(size[pair]/limb[pair] for pair in BONES) if size else fh/(2.6*limb["hind"])
    lines = []
    for k, (row, t) in enumerate(zip(rows, when)):
        z = (points["near_fore"][k][0][0]+points["near_hind"][k][0][0])/2
        y = (points["near_fore"][k][0][1]+points["near_hind"][k][0][1])/2
        if size and row["hip"] and row["shoulder"]:
            z -= ahead*((row["hip"][0]+row["shoulder"][0])/2-fw/2)/per_metre
            y += ((row["hip"][1]+row["shoulder"][1])/2-fh/2)/per_metre
        else:
            y = .42*fh/per_metre
        lines.append((t, y, z, fh/per_metre))
    (work / "poses.txt").write_text("".join("%.6f %.6f %.6f %.6f\n" % x for x in lines))
    done = sp.run([exe, "--allow-files", ".", "--allow-fork", "--", "in.glb", name, "poses.txt", str(width), str(height), facing],
                  cwd=work, capture_output=True, text=True)
    require(done.returncode == 0, done.stderr.strip()[-1000:] or "the side view stopped without a message")
    photos, ours = [], []
    for k, row in enumerate(rows):
        px, s, (x, y) = scaled(pictures[k], width, height)
        shot = bytearray(read(work / f"o{k+1}.png").pixels)
        if args.bones:
            skeleton((width, height, px), row, lambda p: (p[0]*s+x, p[1]*s+y))
            to = lambda p: (width/2+ahead*(p[0]-lines[k][2])*per_metre*width/fw, height/2-(p[1]-lines[k][1])*per_metre*width/fw)
            pose = {leg: [to(p) for p in points[leg][k][1:]] for leg in LEGS}
            for side in ("far", "near"):
                limbs = {leg: pose[leg] if leg.startswith(side) else None for leg in LEGS}
                skeleton((width, height, shot), {**limbs, "hip": to(points[side+"_hind"][k][0]), "shoulder": to(points[side+"_fore"][k][0])})
        photos.append(px)
        ours.append(shot)
    cells = []
    columns = min(args.columns, n)
    blank = bytearray(b"\xff"*(4*width*height))
    for k in range(0, n, columns):
        for block in (photos[k:k+columns], ours[k:k+columns]):
            cells += block + [blank]*(columns-len(block))
    sheet(cells, width, height, columns).save(args.out)
    if args.movie:
        seconds = marks.get("seconds") or actor.stride
        rate = max(4, min(30, n/seconds))
        w, h = width//2*2, height//2*2
        raw = b"".join(bytes(a)+bytes(b) for a, b in zip(photos, ours))*(3 if args.movie.suffix == ".mp4" else 1)
        codec = ["-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p"] if args.movie.suffix == ".mp4" else \
                ["-c:v", "libwebp_anim", "-loop", "0", "-quality", "75"]
        args.movie.unlink(missing_ok=True)
        ffmpeg("-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{width}x{2*height}", "-r", f"{rate:.3f}", "-i", "pipe:0",
               "-vf", f"crop={w}:{2*h}:0:0", *codec, args.movie, stdin=raw)


def beside():
    p = Parser(prog="goose-shot beside", description=__doc__)
    p.add_argument("subject", help="an animated .glb, a film name or a .goose file")
    p.add_argument("reference", type=Path, help="a folder made by ./goose-shot footage. Marked joints are measured")
    p.add_argument("--out", type=Path, help="new PNG, photos above and the animation below. Without it only the bones are measured")
    p.add_argument("--clip", help="name or number of the animation in the GLB")
    p.add_argument("--set", action="append", default=[], metavar="NAME=VALUE", help="a setting of the film")
    p.add_argument("--shift", type=float, help="share of a stride from the start of the clip to the first photo (default: the best fit of the marks)")
    p.add_argument("--max-degrees", type=float, default=20, help="largest mean difference of a bone that passes")
    p.add_argument("--bones", action="store_true", help="draw the bones over both")
    p.add_argument("--movie", type=Path, help="new .mp4 or .webp that plays both together")
    p.add_argument("--columns", type=int, default=6)
    p.add_argument("--width", type=int, default=320, help="pixels per picture")
    p.add_argument("--force", action="store_true", help="replace existing outputs")
    args = p.parse_args()
    require(args.reference.is_dir(), "the reference is a folder made by ./goose-shot footage VIDEO --out FOLDER")
    require(args.out or not args.movie, "choose a sheet with --out as well")
    require(args.out is None or args.out.suffix == ".png", "the sheet is a .png file")
    require(args.movie is None or args.movie.suffix in (".mp4", ".webp"), "the movie is a .mp4 or .webp file")
    require(1 <= args.columns <= 12 and 120 <= args.width <= 960, "choose 1 to 12 columns of 120 to 960 pixels")
    require(args.shift is None or 0 <= args.shift < 1, "shift is a share of a stride from 0 up to 1")
    for path in filter(None, (args.out, args.movie)):
        require(args.force or not path.exists(), f"output already exists: {path}. Add --force to replace it")
        path.parent.mkdir(parents=True, exist_ok=True)
    marks, rows = load(args.reference)
    n = len(rows)
    span = len(whole(marks, rows))  # photos in a full stride
    pictures = [args.reference / f"f{k+1}.png" for k in range(n)]
    require(all(f.is_file() for f in pictures), f"frames f1.png to f{n}.png belong in {args.reference}")
    facing = marks["facing"]
    ahead = 1 if facing == "right" else -1
    exe = tool() if args.out else None
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build", prefix=".beside-") as work:
        work = Path(work)
        if args.subject.endswith(".glb"):
            require(not args.set, "--set needs a film")
            require(Path(args.subject).is_file(), f"model not found: {args.subject}")
            (work / "in.glb").write_bytes(Path(args.subject).read_bytes())
        else:
            require(args.clip is None, "--clip needs a GLB")
            call(args.subject, *(x for item in args.set for x in ("--set", item)), "--export-animation", str(work / "in.glb"))
        index, name = pick_clip(work / "in.glb", args.clip)
        actor = Actor(work / "in.glb", index, "R" if facing == "right" else "L")
        marked = [(k, leg, slopes(row, leg, ahead)) for k, row in enumerate(rows) for leg in LEGS]
        marked = [item for item in marked if any(x is not None for x in item[2])]
        shift = args.shift if args.shift is not None else match(actor, marked, span) if marked else 0
        when = [actor.at(k/span+shift) for k in range(n)]

        table, findings = [], []
        for pair, labels in BONES.items():
            for side in ("near", "far"):
                for bone, label in enumerate(labels):
                    off = [(turned(actor.slopes(leg, when[k])[bone]-s[bone]), k+1) for k, leg, s in marked
                           if leg == f"{side}_{pair}" and s[bone] is not None]
                    if not off:
                        continue
                    mean = statistics.mean(abs(x) for x, _ in off)
                    worst = max(off, key=lambda x: abs(x[0]))
                    row = {"leg": f"{side}_{pair}", "bone": label, "mean_deg": round(mean, 1),
                           "worst_deg": round(worst[0], 1), "photo": worst[1], "photos": len(off)}
                    table.append(row)
                    if mean > args.max_degrees:
                        findings.append({"kind": "pose", **row})

        if args.out:
            draw(args, work, exe, name, actor, marks, rows, pictures, when)
    report = {"status": "fail" if findings else "pass", "clip": name, "shift": round(shift, 4),
              "stride_seconds": round(actor.stride, 4), "measured": len(marked), "findings": findings, "bones": table}
    if args.out:
        report["sheet"] = str(args.out)
    if args.movie:
        report["movie"] = str(args.movie)
    if not marked:
        report["note"] = "no joints are marked, so nothing was measured. Look at the sheet, or fill in marks.json"
    return report


if __name__ == "__main__":
    raise SystemExit(command("beside", beside))
