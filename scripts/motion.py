"""Review an animation: single-frame jumps and flashes, sliding feet, impossible bends, loop seams, holds and key poses."""

from array import array
from bisect import bisect_right
import json
import math
from pathlib import Path
import re
import statistics
import struct
import subprocess as sp
import sys
import tempfile

from review_image import Parser, command, require

SHOT = Path(__file__).resolve().parents[1] / "goose-shot"
IDENTITY = {"translation": (0.0, 0.0, 0.0), "rotation": (0.0, 0.0, 0.0, 1.0), "scale": (1.0, 1.0, 1.0)}
PLANTED = re.compile(r"(.+?)(?::(\d+)-(\d+))?")
# Flesh stops the elbow and the stifle of a cat, dog or horse before they
# fold shut, and neither locks straight. Real cats use 54 to 151 degrees.
LEGS = ("Shoulder", "Elbow", "Carpus"), ("Hip", "Stifle", "Hock")


def read_glb(path):
    raw = path.read_bytes()
    require(len(raw) >= 28 and raw[:4] == b"glTF", f"{path}: expected a GLB file")
    size, = struct.unpack_from("<I", raw, 12)
    require(raw[16:20] == b"JSON" and 28 + size <= len(raw), f"{path}: damaged GLB header")
    return json.loads(raw[20:20 + size]), memoryview(raw)[28 + size:]


def floats(doc, data, index):
    acc = doc["accessors"][index]
    width = {"SCALAR": 1, "VEC3": 3, "VEC4": 4}.get(acc["type"])
    require(acc["componentType"] == 5126 and width and "sparse" not in acc, "expected plain float animation tracks")
    view = doc["bufferViews"][acc["bufferView"]]
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    require(view.get("byteStride", 4 * width) == 4 * width, "expected packed animation tracks")
    end = start + 4 * width * acc["count"]
    require(acc.get("count", 0) > 0 and end <= len(data), "animation track outside the file")
    values = array("f", bytes(data[start:end]))
    if sys.byteorder == "big":
        values.byteswap()
    if width == 1:
        return list(values)
    return [tuple(values[i:i + width]) for i in range(0, len(values), width)]


def multiply(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (aw*bx + ax*bw + ay*bz - az*by, aw*by - ax*bz + ay*bw + az*bx,
            aw*bz + ax*by - ay*bx + az*bw, aw*bw - ax*bx - ay*by - az*bz)


def rotate(q, p):
    x, y, z, w = q
    tx, ty, tz = 2*(y*p[2] - z*p[1]), 2*(z*p[0] - x*p[2]), 2*(x*p[1] - y*p[0])
    return (p[0] + w*tx + y*tz - z*ty, p[1] + w*ty + z*tx - x*tz, p[2] + w*tz + x*ty - y*tx)


def unit(q):
    size = math.sqrt(sum(x*x for x in q))
    require(math.isfinite(size) and size > 1e-6, "invalid or zero rotation in the clip")
    return tuple(x/size for x in q)


def angle(a, b):
    """Degrees between two unit rotations."""
    c = abs(sum(x*y for x, y in zip(a, b)))
    s = math.sqrt(sum(x*x for x in multiply((-a[0], -a[1], -a[2], a[3]), b)[:3]))
    return math.degrees(2*math.atan2(s, c))


def transform(axes, v):
    """Apply the three columns of a joint's linear transform to an offset."""
    x, y, z = v
    return tuple(x*a + y*b + z*c for a, b, c in zip(*axes))


def interpolate(a, b, u, rotation):
    if rotation:
        a, b = unit(a), unit(b)
        dot = sum(x*y for x, y in zip(a, b))
        if dot < 0:
            b = tuple(-x for x in b)
        # glTF LINEAR rotations follow the shorter great-circle arc.
        if abs(dot) < .99999:
            theta = math.acos(abs(dot))
            left, right = math.sin((1-u)*theta), math.sin(u*theta)
            return tuple((left*x + right*y)/math.sin(theta) for x, y in zip(a, b))
    return tuple(x + u*(y-x) for x, y in zip(a, b))


class Clip:
    """Local TRS and world (origin, axes) at each stored key."""

    def __init__(self, path, index=0):
        doc, data = read_glb(path)
        clips = doc.get("animations", [])
        require(0 <= index < len(clips), f"{path}: no animation {index}")
        clip = clips[index]
        nodes = doc["nodes"]
        parent = [-1] * len(nodes)
        for i, node in enumerate(nodes):
            for child in node.get("children", []):
                parent[child] = i
        tracks, times = {}, set()
        for channel in clip["channels"]:
            target = channel["target"]
            if target["path"] not in IDENTITY:
                continue  # morph weights
            sampler = clip["samplers"][channel["sampler"]]
            mode = sampler.get("interpolation", "LINEAR")
            require(mode in ("LINEAR", "STEP", "CUBICSPLINE"), f"unknown interpolation {mode}")
            clock = floats(doc, data, sampler["input"])
            values = floats(doc, data, sampler["output"])
            require(isinstance(clock[0], float) and clock[0] >= 0 and
                    all(math.isfinite(t) for t in clock) and all(a < b for a, b in zip(clock, clock[1:])),
                    "expected increasing animation times")
            require(isinstance(values[0], tuple) and len(values[0]) == len(IDENTITY[target["path"]]),
                    "animation values do not match the target")
            count = len(clock)
            if mode == "CUBICSPLINE":
                require(count >= 2, "cubic animation needs at least two keys")
                count *= 3
            require(count == len(values), "animation track lengths differ")
            tracks[target["node"], target["path"]] = clock, values, mode
            times.update(clock)
        self.times = sorted(times)
        require(2 <= len(self.times) <= 20000, "expected 2 to 20000 animation keys")

        order = []
        def visit(i):
            order.append(i)
            for child in nodes[i].get("children", []):
                visit(child)
        for i, p in enumerate(parent):
            if p < 0:
                visit(i)
        # Follow the skeleton: animated nodes and named nodes between them.
        used = {i for i, _ in tracks}
        for i in list(used):
            while parent[i] >= 0:
                i = parent[i]
                used.add(i)
        # Hands and sockets move with their parent even without a track.
        used |= {i for i in order if parent[i] in used and nodes[i].get("name")
                 and not nodes[i].keys() & {"mesh", "camera", "extensions", "matrix"}}
        skins = {j for skin in doc.get("skins", []) for j in skin["joints"]}
        duplicates = self.duplicates(doc, skins, used)
        self.joints = [i for i in order if i in used and i not in duplicates]
        self.parent = parent
        self.animated = {i for i, _ in tracks}
        self.name = {i: nodes[i].get("name") or f"node_{i}" for i in order}
        self.local, self.world = {i: [] for i in used}, {i: [] for i in used}
        for t in self.times:
            for i in order:
                if i not in used:
                    continue
                node = nodes[i]
                require("matrix" not in node, "expected joints with translation and rotation")
                pose = [self.sample(tracks.get((i, key)), t, key, node.get(key, rest))
                        for key, rest in IDENTITY.items()]
                self.local[i].append(pose)
                # A rotated child of a stretched parent can have skew axes.
                # Multiplying scales separately would move feet and sockets.
                p, q, (x, y, z) = pose
                axes = (rotate(q, (x, 0, 0)), rotate(q, (0, y, 0)), rotate(q, (0, 0, z)))
                if parent[i] >= 0:
                    origin, basis = self.world[parent[i]][-1]
                    p = tuple(a+b for a, b in zip(origin, transform(basis, p)))
                    axes = tuple(transform(basis, axis) for axis in axes)
                self.world[i].append((p, axes))

    @staticmethod
    def duplicates(doc, skins, used):
        """Goose exports a second hierarchy for some skins. Report the named one once."""
        names = {doc["nodes"][i].get("name") for i in used if i not in skins}
        return {i for i in skins if re.sub(r"^Skin_\d+_", "", doc["nodes"][i].get("name", "")) in names}

    @staticmethod
    def sample(track, t, key, rest):
        if track is None:
            return unit(rest) if key == "rotation" else tuple(rest)
        clock, values, mode = track
        i = bisect_right(clock, t) - 1
        if i < 0 or i == len(clock) - 1 or mode == "STEP" or clock[i] == t:
            j = max(i, 0)
            if mode == "CUBICSPLINE":
                j = 3*j+1
            value = values[j]
        else:
            dt = clock[i+1] - clock[i]
            u = (t - clock[i]) / dt
            if mode == "CUBICSPLINE":
                # Tangents are derivatives per second. Cubic rotations use
                # their authored signs and are normalized only at the end.
                a, outgoing, incoming, b = values[3*i+1:3*i+5]
                v = 1-u
                value = tuple((1+2*u)*v*v*x + (1+2*v)*u*u*y + dt*u*v*(v*m-u*n)
                              for x, y, m, n in zip(a, b, outgoing, incoming))
            else:
                value = interpolate(values[i], values[i+1], u, key == "rotation")
        return unit(value) if key == "rotation" else value

    def shift(self, joint, a, b):
        """Size of a local translation in metres, without the parent's own motion."""
        start, end = self.local[joint][a][0], self.local[joint][b][0]
        if start == end:
            return 0.0
        parent = self.parent[joint]
        if parent < 0:
            return math.dist(start, end)
        step = tuple(y-x for x, y in zip(start, end))
        # Measure in both poses in case the parent changed scale.
        return max(math.hypot(*transform(self.world[parent][k][1], step)) for k in (a, b))

    def find(self, name):
        found = [i for i in self.joints if self.name[i] == name]
        require(len(found) == 1, f"{'ambiguous' if found else 'unknown'} joint {name!r}. "
                f"Joints: {' '.join(self.name[i] for i in self.joints)}")
        return found[0]


def spikes(steps, floor, ratio, speeds=None):
    """Steps faster than both neighbours and the joint's usual fast steps.

    A smooth swing has none. Neither has the small twitch between two fast swings.
    An end step has one neighbour to judge it by, so it must stand out further.
    """
    if speeds is None:
        speeds = steps
    found = []
    usual = sorted(speeds)[int(.9*(len(speeds) - 1))] if speeds else 0
    for i, speed in enumerate(speeds):
        near = [speeds[j] for j in (i-1, i+1) if 0 <= j < len(speeds)]
        limit = ratio if len(near) == 2 else 3*ratio
        if steps[i] > floor and speed > limit*max(near, default=0) and speed >= usual:
            found.append(i)
    return found


def flashes(steps, back, floor, ratio, speeds):
    """Single wrong keys: the joint leaves and returns to where it was. back[i] spans steps i and i+1."""
    found = []
    for i, span in enumerate(back):
        near = max(speeds[i-1] if i else 0, speeds[i+2] if i + 2 < len(speeds) else 0)
        there = min(steps[i], steps[i+1])
        if there > floor and min(speeds[i], speeds[i+1]) > ratio*near and there > ratio*span:
            found.append(i)
    return found


def key_poses(energy, count):
    """The first and last key and the strongest turning points of the motion between them."""
    last = len(energy)
    smooth = [statistics.mean(energy[max(0, i-1):i+2]) for i in range(len(energy))]
    scored = []
    for i in range(1, len(smooth) - 1):
        if smooth[i] <= smooth[i-1] and smooth[i] < smooth[i+1]:
            # How far the motion must speed up on both sides to leave this pose.
            left, right, j, k = smooth[i], smooth[i], i, i
            while j > 0 and smooth[j-1] >= smooth[i]:
                j -= 1
                left = max(left, smooth[j])
            while k + 1 < len(smooth) and smooth[k+1] >= smooth[i]:
                k += 1
                right = max(right, smooth[k])
            scored.append((min(left, right) - smooth[i], i))
    peak = max(smooth)
    chosen = [i for gain, i in sorted(scored, reverse=True) if gain > .05*peak][:max(0, count-2)]
    # Steps sit between keys. Take the nearer key and always keep both ends.
    return sorted({0, last, *(i + (energy[i] < energy[i-1]) for i in chosen)})


def bends(clip):
    """The angle inside each elbow and stifle of a four-legged animal, at every key."""
    names = {clip.name[i]: i for i in clip.joints}
    for leg in LEGS:
        for side in "LR":
            limb = [names.get(part + side) for part in leg]
            if None in limb:
                continue
            angles = []
            for root, bend, end in zip(*(clip.world[i] for i in limb)):
                a, b = ([x-y for x, y in zip(p[0], bend[0])] for p in (root, end))
                spread = math.hypot(*a) * math.hypot(*b)
                angles.append(math.degrees(math.acos(max(-1, min(1, sum(x*y for x, y in zip(a, b))/spread)))) if spread else 90)
            yield limb[1], angles


def review(clip, args):
    times, joints = clip.times, clip.joints
    last = len(times) - 1
    rate = last / (times[-1] - times[0])
    # Key reduction removes redundant samples along a steady movement.
    # Check jump sizes in degrees or metres, compare speed per second.
    intervals = [b-a for a, b in zip(times, times[1:])]
    frame = lambda i: round(times[i]*args.fps) if args.fps else i
    points = [clip.world[i][0][0] for i in joints]
    size = max(max(p[a] for p in points) - min(p[a] for p in points) for a in range(3))
    require(size > 0 and math.isfinite(size), "the skeleton has no size")
    findings, rows = [], []
    energy = [0.0] * last
    for i in joints:
        local, world = clip.local[i], clip.world[i]
        turns = [angle(a[1], b[1]) for a, b in zip(local, local[1:])]
        shifts = [clip.shift(i, k, k+1) / size for k in range(last)]
        turn_speed = [v/dt for v, dt in zip(turns, intervals)]
        shift_speed = [v/dt for v, dt in zip(shifts, intervals)]
        for k, dt in enumerate(intervals):
            energy[k] += math.dist(world[k][0], world[k+1][0]) / (size*dt)
        if i in clip.animated:
            backs = ([angle(a[1], b[1]) for a, b in zip(local, local[2:])],
                     [clip.shift(i, k, k+2) / size for k in range(last-1)])
            for unit_name, scale, digits, steps, speeds, back, floor in (
                    ("degrees", 1, 2, turns, turn_speed, backs[0], args.max_jump),
                    ("metres", size, 4, shifts, shift_speed, backs[1], args.max_jump/180)):
                for kind, found in (("jump", spikes(steps, floor, 3, speeds)),
                                    ("flash", flashes(steps, back, floor, 3, speeds))):
                    findings += [{"kind": kind, "joint": clip.name[i], "frame": frame(k+1),
                                  unit_name: round(steps[k]*scale, digits)} for k in found]
        quickest = max(range(last), key=turn_speed.__getitem__)
        rows.append({"joint": clip.name[i], "start": [round(x, 4) for x in world[0][0]],
                     "low": round(min(w[0][1] for w in world), 4), "high": round(max(w[0][1] for w in world), 4),
                     "turn_deg": round(max(angle(local[0][1], p[1]) for p in local), 1),
                     "peak_deg_per_s": round(turn_speed[quickest], 1), "peak_frame": frame(quickest+1)})

    least, most = args.bend
    for i, angles in bends(clip):
        row = next(r for r in rows if r["joint"] == clip.name[i])
        row["bend_deg"] = [round(min(angles), 1), round(max(angles), 1)]
        for worst, wrong in ((min(angles), min(angles) < least), (max(angles), max(angles) > most)):
            if wrong:
                findings.append({"kind": "bend", "joint": clip.name[i], "frame": frame(angles.index(worst)),
                                 "degrees": round(worst, 1)})

    for text in args.planted:
        name, start, end = PLANTED.fullmatch(text).groups()
        i = clip.find(name)
        a, b = int(start or 0), int(end) if end else frame(last)
        held = [k for k in range(last+1) if a <= frame(k) <= b]
        require(a <= b <= frame(last) and held, f"{text}: choose frames within 0-{frame(last)}")
        anchor = clip.world[i][held[0]][0]
        slide, at = max((math.dist(anchor, clip.world[i][k][0]), k) for k in held)
        if slide > args.max_slide:
            findings.append({"kind": "slide", "joint": name, "frame": frame(at), "metres": round(slide, 5)})

    if args.loop:
        for i in joints:
            local = clip.local[i]
            a, b = local[0], local[-1]
            gap = angle(a[1], b[1])
            shift = clip.shift(i, 0, last)
            if clip.parent[i] < 0:
                shift = abs(b[0][1] - a[0][1])  # a travelling root may cover ground
            if gap > 1 or shift > .005*size:
                findings.append({"kind": "loop", "joint": clip.name[i], "frame": frame(last),
                                 "degrees": round(gap, 2), "metres": round(shift, 4)})
                continue
            # Matching poses can still change speed or direction at the seam.
            before, after = angle(local[-2][1], b[1]), angle(a[1], local[1][1])
            step = lambda q, r: multiply((-q[0], -q[1], -q[2], q[3]), r)
            change = angle(step(local[-2][1], b[1]), step(a[1], local[1][1]))
            # A fast stride turns as sharply just before and after the seam.
            nearby = max((angle(step(local[k-1][1], local[k][1]), step(local[k][1], local[k+1][1]))
                          for k in (1, last-1) if 0 < k < last), default=0)
            if change > max(args.max_jump/3, .5*max(before, after), 2*nearby):
                findings.append({"kind": "loop_speed", "joint": clip.name[i], "frame": frame(last),
                                 "degrees_before": round(before, 2), "degrees_after": round(after, 2)})

    quiet, holds, start = .02*max(energy), [], None
    for k in range(last + 1):
        if k < last and energy[k] <= quiet:
            start = k if start is None else start
        elif start is not None:
            if times[k] - times[start] >= .3:
                holds.append([frame(start), frame(k)])
            start = None
    findings.sort(key=lambda f: (f["frame"], f["joint"]))
    return {"status": "fail" if findings else "pass", "keys": last+1, "keys_per_second": round(rate, 3),
            "size": round(size, 4), "findings": findings, "holds": holds,
            "key_poses": [frame(k) for k in key_poses(energy, args.poses)], "joints": rows}


def call(film, *args):
    result = sp.run([SHOT, "run", film, *args], capture_output=True, text=True)
    require(result.returncode == 0, f"{film}: {(result.stderr or result.stdout)[-2048:].strip()}")
    return result.stdout


def motion(argv=None):
    parser = Parser(prog="goose-shot motion", description=__doc__)
    parser.add_argument("film", help="film name, .goose file or animated .glb")
    parser.add_argument("--set", action="append", default=[], metavar="NAME=VALUE")
    parser.add_argument("--range", metavar="A:B", help="film frames to review")
    parser.add_argument("--clip", type=int, default=0, help="animation in a GLB")
    parser.add_argument("--planted", action="append", default=[], metavar="JOINT[:A-B]",
                        help="a joint that must stay in place, for all frames or A to B")
    parser.add_argument("--max-slide", type=float, default=.005, metavar="METRES")
    parser.add_argument("--max-jump", type=float, default=6, metavar="DEGREES",
                        help="smallest single-frame turn to report when it stands out from its neighbours")
    parser.add_argument("--bend", type=float, nargs=2, default=(30, 170), metavar=("LEAST", "MOST"),
                        help="degrees inside an animal's elbow or stifle, folded and straight")
    parser.add_argument("--loop", action="store_true", help="the last frame must lead into the first")
    parser.add_argument("--poses", type=int, default=8, help="key poses to pick for the contact sheet")
    parser.add_argument("--atlas", type=Path, metavar="PNG", help="render the key poses of a film")
    args = parser.parse_args(argv)
    require(2 <= args.poses <= 24, "choose 2 to 24 key poses")
    require(args.max_slide >= 0 and args.max_jump > 0, "limits must be positive")
    require(0 <= args.bend[0] < args.bend[1] <= 180, "expected --bend LEAST MOST within 0 to 180")
    require(all(PLANTED.fullmatch(p) for p in args.planted), "expected --planted JOINT or JOINT:A-B")
    settings = [part for item in args.set for part in ("--set", item)]
    args.fps = 0
    if args.film.endswith(".glb"):
        require(not (args.set or args.range or args.atlas), "--set, --range and --atlas need a film")
        report = review(Clip(Path(args.film), args.clip), args)
        return {"clip": args.film, **report}
    info = json.loads(call(args.film, "--info", "--json"))
    args.fps = info["fps"]
    # Films write only inside the project, so stage the clip there.
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build", prefix=".motion-") as stage:
        target = Path(stage) / "clip.glb"
        span = ["--range", args.range] if args.range else []
        call(args.film, *settings, *span, "--export-animation", str(target))
        report = review(Clip(target), args)
    if args.atlas:
        frames = ",".join(f"f{k}" for k in report["key_poses"])
        args.atlas.parent.mkdir(parents=True, exist_ok=True)
        call(args.film, *settings, "--draft", "--at", frames, "--columns", "4", "--atlas", str(args.atlas))
        report["atlas"] = str(args.atlas)
    return {"film": args.film, "set": args.set, "fps": args.fps, **report}


if __name__ == "__main__":
    raise SystemExit(command("motion", motion))
