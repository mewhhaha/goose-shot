"""Check frames, marks and side-by-side measurements against legs whose angles are known."""
from bisect import bisect_right
import json
import math
from pathlib import Path
import subprocess as sp
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from motion import Clip, call  # noqa: E402
from review_image import read  # noqa: E402

LEGS = {"near_fore": ("ShoulderR", "ElbowR", "CarpusR", "ForeR"), "far_fore": ("ShoulderL", "ElbowL", "CarpusL", "ForeL"),
        "near_hind": ("HipR", "StifleR", "HockR", "HindR"), "far_hind": ("HipL", "StifleL", "HockL", "HindL")}
GALLOP = ["--set", "animal=0", "--set", "gait=3", "--set", "stage=0"]


def run(name, *args, status=0):
    p = sp.run([ROOT / "goose-shot", name, *map(str, args)], cwd=ROOT, capture_output=True, text=True)
    assert p.returncode == status, (name, args, p.returncode, p.stdout[-800:], p.stderr[-800:])
    return json.loads(p.stdout)


def frames(tmp):
    film = tmp / "film.mp4"
    sp.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=320x180:rate=30:duration=2", "-pix_fmt", "yuv420p", film], check=True)
    out = tmp / "frames"
    report = run("footage", film, "--from", ".5", "--to", "1.3", "--count", 8, "--facing", "left", "--name", "Trot by", "--out", out)
    marks = json.loads((out / "marks.json").read_text())
    assert report["frames"] == 8 and abs(marks["seconds"]-.8) < 1e-9 and marks["facing"] == "left"
    assert marks["frames"][7]["size"] == [320, 180] and read(out / "f8.png").size == (320, 180)
    assert len({(out / f"f{k}.png").read_bytes() for k in range(1, 9)}) == 8, "every frame shows another moment"
    assert "down" in run("footage", out, status=2)["message"]
    # Nothing is marked yet, but the two can still be seen together.
    run("footage", film, "--out", tmp / "no", status=2)
    run("footage", film, "--from", "1", "--to", "9", "--out", tmp / "no", status=2)
    run("footage", film, "--from", "0", "--to", "1", "--out", out, status=2)
    plate = tmp / "plate"
    run("footage", out / "f1.png", "--grid", "4x3", "--cells", "2-5,9", "--out", plate)
    assert read(plate / "f5.png").size == (80, 60) and not (plate / "f6.png").exists()
    assert json.loads((plate / "marks.json").read_text())["seconds"] is None
    run("footage", out / "f1.png", "--grid", "4x3", "--cells", "2-13", "--out", tmp / "no", status=2)
    assert not (tmp / "no").exists()


def filmed(tmp):
    """Mark a dog whose bones are known, as somebody would mark a film of it."""
    glb = tmp / "dog.glb"
    call("rig/footfall", *GALLOP, "--export-animation", str(glb))
    clip = Clip(glb)
    def at(name, t):
        joint, k = clip.world[clip.find(name)], max(0, min(len(clip.times)-2, bisect_right(clip.times, t)-1))
        u = (t-clip.times[k])/(clip.times[k+1]-clip.times[k])
        return [a+u*(b-a) for a, b in zip(joint[k][0], joint[k+1][0])]
    # One stride, from the height of a forepaw.
    low = [at("ForeR", t)[1] for t in clip.times]
    down = [y < min(low)+.01 for y in low]
    lands = [clip.times[k] for k in range(1, len(down)) if down[k] and not down[k-1]]
    period = (lands[-1]-lands[0])/(len(lands)-1)
    count, scale = 16, 300
    folder = tmp / "gallop"
    folder.mkdir()
    blank = ["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=gray:size=640x360", "-frames:v", "1"]
    rows = []
    for k in range(count):
        t = lands[0]+period*k/count
        middle = at("Spine", t)[2]
        pixel = lambda p: [round(320+scale*(p[2]-middle), 1), round(330-scale*p[1], 1)]
        row = {"frame": k+1, "hip": pixel(at("HipR", t)), "shoulder": pixel(at("ShoulderR", t)), "ground": 330, "back": None,
               "far_hip": pixel(at("HipL", t)), "far_shoulder": pixel(at("ShoulderL", t))}
        for leg, names in LEGS.items():
            row[leg] = [pixel(at(n, t)) for n in names[1:]]
        row["down"] = [leg for leg, names in LEGS.items() if at(names[3], t)[1] < min(at(names[3], x)[1] for x in clip.times)+.01]
        rows.append(row)
        sp.run([*blank, folder / f"f{k+1}.png"], check=True)
    write = lambda: (folder / "marks.json").write_text(json.dumps(
        {"version": 1, "name": "Gallop past", "facing": "right", "seconds": period, "frames": rows}))
    write()
    report = run("footage", folder)
    stride = json.loads((folder / "stride.json").read_text())
    assert read(folder / "bones.png").size[0] == 4*424-4 and report["trunk"] and not report["notes"]
    assert -.5 < stride["ahead"] < .5
    assert abs(stride["seconds"]-period) < 1e-9 and stride["phases"][3] == 0 and len(stride["fore"][0]) == 16
    # The fitted stride averages both legs. Each landing is halfway
    # between the last airborne picture and the first grounded one.
    angles = []
    for leg in ("near_fore", "far_fore"):
        k = next(k for k, row in enumerate(rows) if leg in row["down"] and leg not in rows[k-1]["down"])
        t = lands[0]+period*((k-.5) % count)/count
        joints = [at(n, t) for n in LEGS[leg]]
        angles.append([math.degrees(math.atan2(b[2]-a[2], a[1]-b[1])) for a, b in zip(joints, joints[1:])])
    for bone, (near, far) in enumerate(zip(*angles)):
        true = (near+far)/2
        assert abs(stride["fore"][bone][0]-true) < 5, (bone, stride["fore"][bone][0], true)

    same = run("beside", "rig/footfall", folder, *GALLOP)
    assert same["measured"] == 4*count and max(b["mean_deg"] for b in same["bones"]) < 1, same["bones"]
    out = tmp / "sheet.png"
    other = run("beside", glb, folder, "--max-degrees", 2, "--shift", .25, "--bones", "--width", 160, "--columns", 8, "--out", out, status=3)
    assert other["findings"][0]["kind"] == "pose" and read(out).size == (8*164-4, 4*94-4)
    walk = run("beside", "rig/footfall", folder, "--set", "gait=0", "--set", "stage=0", status=3)
    assert max(b["mean_deg"] for b in walk["bones"]) > 20
    run("beside", glb, folder, "--out", out, status=2)
    run("beside", glb, tmp, status=2)
    run("beside", "rig/mannequin", folder, "--set", "stage=0", status=2)

    # A far side that is never seen follows half a stride later in an even gait.
    for row in rows:
        row["far_hind"] = row["far_fore"] = None
        row["down"] = [leg for leg in row["down"] if leg.startswith("near")]
    write()
    assert len(run("footage", folder)["notes"]) == 2
    rows[3]["near_hind"] = [[1, 2], [3, 4]]
    write()
    assert "frame 4 near_hind" in run("footage", folder, status=2)["message"]


def shipped(tmp):
    """The sample photos of a trot, and the first half of them on its own."""
    sample = ROOT / "docs/gallery/horse-trot"
    marks = json.loads((sample / "marks.json").read_text())
    both = []
    for name, count in (("all", 10), ("half", 5)):
        folder = tmp / name
        folder.mkdir()
        for k in range(count):
            (folder / f"f{k+1}.png").write_bytes((sample / f"f{k+1}.png").read_bytes())
        (folder / "marks.json").write_text(json.dumps({**marks, "half": count == 5, "frames": marks["frames"][:count]}))
        both.append((run("footage", folder), json.loads((folder / "stride.json").read_text())))
    (_, every), (report, half) = both
    assert every == json.loads((sample / "stride.json").read_text()), "the sample's stride.json is out of date"
    # Diagonal legs move together, so half a stride tells the whole.
    gap = lambda a, b: min((a-b) % 1, (b-a) % 1)
    assert gap(half["phases"][0], half["phases"][3]) < .1 and gap(half["phases"][0], half["phases"][1]) > .4
    for leg in ("fore", "hind"):
        for a, b in zip(every[leg], half[leg]):
            assert sum(abs(x-y) for x, y in zip(a, b))/len(a) < 12, (leg, a, b)


if __name__ == "__main__":
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="footage-") as folder:
        folder = Path(folder)
        frames(folder)
        shipped(folder)
        filmed(folder)
    print("Frames, marks, bone angles and side-by-side measurements passed")
