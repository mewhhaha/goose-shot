"""Check the animation review on small synthetic clips and one real film."""

from array import array
import json
import math
from pathlib import Path
import struct
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
KEYS = 31


def turn(degrees):
    """A rotation around x."""
    half = math.radians(degrees)/2
    return math.sin(half), 0, 0, math.cos(half)


def write(path, knee, *, root=None, foot=None, names=("Hip", "Knee", "Foot"), extra=()):
    """Hip, knee and foot in a chain at 30 keys per second. knee gives degrees at each key."""
    data, views, accessors, samplers, channels = bytearray(), [], [], [], []

    def add(rows, kind):
        blob = array("f", [x for row in rows for x in row]).tobytes()
        views.append({"buffer": 0, "byteOffset": len(data), "byteLength": len(blob)})
        accessors.append({"bufferView": len(views)-1, "componentType": 5126, "count": len(rows), "type": kind})
        data.extend(blob)
        return len(accessors) - 1

    clock = add([(i/30,) for i in range(KEYS)], "SCALAR")
    accessors[clock].update(min=[0], max=[(KEYS-1)/30])
    for node, name, rows, kind in ((1, "rotation", [turn(a) for a in knee], "VEC4"),
                                   (0, "translation", root, "VEC3"), (2, "translation", foot, "VEC3")):
        if rows:
            samplers.append({"input": clock, "output": add(rows, kind)})
            channels.append({"sampler": len(samplers)-1, "target": {"node": node, "path": name}})
    for node, name, mode, times, rows in extra:
        timeline = add([(t,) for t in times], "SCALAR")
        accessors[timeline].update(min=[min(times)], max=[max(times)])
        kind = "VEC3"
        if name == "rotation":
            kind = "VEC4"
        samplers.append({"input": timeline, "output": add(rows, kind), "interpolation": mode})
        channels.append({"sampler": len(samplers)-1, "target": {"node": node, "path": name}})
    doc = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}],
           "nodes": [{"name": names[0], "translation": [0, 1, 0], "children": [1]},
                     {"name": names[1], "translation": [0, -.5, 0], "children": [2]},
                     {"name": names[2], "translation": [0, -.5, 0]}],
           "buffers": [{"byteLength": len(data)}], "bufferViews": views, "accessors": accessors,
           "animations": [{"samplers": samplers, "channels": channels}]}
    text = json.dumps(doc).encode()
    text += b" " * (-len(text) % 4)
    path.write_bytes(struct.pack("<4sII", b"glTF", 2, 28+len(text)+len(data)) + struct.pack("<I4s", len(text), b"JSON")
                     + text + struct.pack("<I4s", len(data), b"BIN\0") + data)


def motion(path, *args, status=0):
    p = sp.run([ROOT / "goose-shot", "motion", path, *args], cwd=ROOT, capture_output=True, text=True)
    assert p.returncode == status, (args, p.returncode, p.stdout[-600:], p.stderr[-600:])
    return json.loads(p.stdout)


def kinds(report):
    return [(f["kind"], f["joint"], f["frame"]) for f in report["findings"]]


def synthetic(tmp):
    clip = tmp / "clip.glb"
    swing = [30*math.sin(math.tau*i/(KEYS-1)) for i in range(KEYS)]
    write(clip, swing)
    report = motion(clip, "--loop", "--planted", "Hip")
    assert report["status"] == "pass" and report["keys"] == KEYS and report["keys_per_second"] == 30
    assert [j["joint"] for j in report["joints"]] == ["Hip", "Knee", "Foot"]
    assert report["joints"][2]["start"] == [0, 0, 0] and not report["holds"]
    # The two ends of the swing are its key poses.
    assert any(abs(k-7.5) <= 1.5 for k in report["key_poses"]) and any(abs(k-22.5) <= 1.5 for k in report["key_poses"])

    # A step that stays, one wrong key, and a bind pose left in the first key.
    write(clip, [a + 25*(i > 14) for i, a in enumerate(swing)])
    assert kinds(motion(clip, status=3)) == [("jump", "Knee", 15)]
    assert not motion(clip, "--max-jump", "60")["findings"]
    write(clip, [a + 25*(i == 8) for i, a in enumerate(swing)])
    assert ("flash", "Knee", 8) in kinds(motion(clip, status=3))
    write(clip, [90 if i == 0 else 10 for i in range(KEYS)])
    assert kinds(motion(clip, status=3)) == [("jump", "Knee", 1)]
    # Two fast swings with a pause between them are not a glitch.
    write(clip, [40*(1-math.cos(math.tau*min(1, max(0, (i-5)/6))))/2 for i in range(KEYS)])
    assert not motion(clip)["findings"]

    write(clip, [40*i/(KEYS-1) for i in range(KEYS)])
    assert kinds(motion(clip, "--loop", status=3)) == [("loop", "Knee", KEYS-1)]
    write(clip, [40*abs(math.sin(math.pi*i/(KEYS-1))) for i in range(KEYS)])
    assert kinds(motion(clip, "--loop", status=3)) == [("loop_speed", "Knee", KEYS-1)]
    # A fast smooth swing turns this sharply at every end, not only at the seam.
    write(clip, [30*math.cos(3*math.tau*i/(KEYS-1)) for i in range(KEYS)])
    assert motion(clip, "--loop")["status"] == "pass"
    # A travelling root may cover ground in a loop, but may not change height.
    walk = [(0, 1, i*.05) for i in range(KEYS)]
    write(clip, swing, root=walk)
    assert motion(clip, "--loop")["status"] == "pass"
    write(clip, swing, root=[(x, y + i*.01, z) for i, (x, y, z) in enumerate(walk)])
    assert kinds(motion(clip, "--loop", status=3)) == [("loop", "Hip", KEYS-1)]

    # The foot holds until key 20, then slides 60 mm.
    write(clip, [0]*KEYS, foot=[(0, -.5, .006*max(0, i-20)) for i in range(KEYS)])
    report = motion(clip, "--planted", "Foot:0-20")
    assert report["status"] == "pass" and report["holds"] == [[0, 20]]
    report = motion(clip, "--planted", "Foot", status=3)
    assert kinds(report) == [("slide", "Foot", KEYS-1)] and abs(report["findings"][0]["metres"]-.06) < 1e-4
    assert motion(clip, "--planted", "Foot", "--max-slide", ".07")["status"] == "pass"

    # A stifle folds and opens like a cat's, then locks straight and folds shut.
    leg = tmp / "leg.glb"
    def stifle(low, high):
        write(leg, [180 - (low+high)/2 + (high-low)/2*math.cos(math.tau*i/(KEYS-1)) for i in range(KEYS)],
              names=("HipL", "StifleL", "HockL"))
    stifle(55, 150)
    report = motion(leg)
    assert report["status"] == "pass" and report["joints"][1]["bend_deg"] == [55, 150]
    stifle(25, 178)
    assert sorted(kinds(motion(leg, status=3))) == [("bend", "StifleL", 0), ("bend", "StifleL", 15)]
    assert motion(leg, "--bend", "20", "180")["status"] == "pass"
    motion(leg, "--bend", "90", "20", status=2)

    assert "Joints: Hip Knee Foot" in motion(clip, "--planted", "Toe", status=2)["message"]
    assert "0-30" in motion(clip, "--planted", "Foot:0-99", status=2)["message"]
    assert "need a film" in motion(clip, "--set", "stage=0", status=2)["message"]
    (tmp / "broken.glb").write_bytes(clip.read_bytes()[:40])
    motion(tmp / "broken.glb", status=2)


def mixed_tracks(tmp):
    path = tmp / "mixed.glb"
    # The hip scale must act *after* the knee rotation. Its vertical
    # position follows a cubic arch over 0.8 seconds and then holds.
    z, p = (0, 0, 0), (0, 1, 0)
    stretch = (0, "scale", "STEP", [0], [(1, 3, 2)])
    curve = (0, "translation", "CUBICSPLINE", [0, .8], [z, p, (0, 5, 0), (0, -5, 0), p, z])
    write(path, [90]*KEYS, extra=[stretch, curve])
    hip, _, foot = motion(path)["joints"]
    assert (hip["low"], hip["high"]) == (1, 2)
    assert foot["start"] == [0, -.5, -1] and foot["high"] == .5

    # Quaternion tangents are derivatives, not unit quaternions.
    # At t=.4 the unnormalized quaternion is (1,0,0,1).
    zero = (0, 0, 0, 0)
    values = [zero, turn(0), (5, 0, 0, 0), (-5, 0, 0, 0), turn(0), zero]
    write(path, [], root=[p]*KEYS, extra=[(1, "rotation", "CUBICSPLINE", [0, .8], values)])
    assert motion(path)["joints"][1]["turn_deg"] == 90

    # Linear rotation moves through 40 degrees at a quarter of the arc,
    # even with the far endpoint written using the opposite sign.
    end = tuple(-n for n in turn(160))
    write(path, [], root=[p]*KEYS, extra=[(1, "rotation", "LINEAR", [0, .8], [turn(0), end])])
    slide, = motion(path, "--planted", "Foot:0-6", status=3)["findings"]
    assert slide["kind"] == "slide" and abs(slide["metres"] - math.sin(math.radians(20))) < .00001

    # Four tenths of a second between two keys is not one short frame.
    # The long step at constant speed passes, a real snap stays visible.
    clock = [0, .1, .2, .6, .7, .8]
    write(path, [], extra=[(1, "rotation", "LINEAR", clock, [turn(120*t) for t in clock])])
    assert motion(path)["joints"][1]["peak_deg_per_s"] == 120
    write(path, [], extra=[(1, "rotation", "LINEAR", clock, [turn(a) for a in (0, 0, 60, 60, 60, 60)])])
    report = motion(path, status=3)
    assert kinds(report) == [("jump", "Knee", 2)] and report["joints"][1]["peak_deg_per_s"] == 600

    # A millimetre-scale helper should not report metre-scale jumps.
    small = (1, "scale", "STEP", [0], [(.001,)*3])
    foot = [(0, -.5, 4*(i == 14)) for i in range(KEYS)]
    write(path, [0]*KEYS, foot=foot, extra=[small])
    assert not motion(path)["findings"]
    large = (1, "scale", "STEP", [0], [(10,)*3])
    foot = [(0, -.5, .2*(i == 14)) for i in range(KEYS)]
    write(path, [0]*KEYS, foot=foot, extra=[large])
    assert any(f["metres"] == 2 for f in motion(path, status=3)["findings"])

    for clock, rows in (([0, .8], values[:-1]), ([0], values[:3]), ([0, 0], values)):
        write(path, [], root=[p]*KEYS, extra=[(1, "rotation", "CUBICSPLINE", clock, rows)])
        motion(path, status=2)


def film(tmp):
    """The mannequin keeps its feet down until it jumps."""
    sheet = tmp.relative_to(ROOT) / "poses.png"
    report = motion("rig/mannequin", "--set", "stage=0", "--planted", "FootL:0-20", "--planted", "FootR:34-90",
                    "--atlas", sheet)
    assert report["status"] == "pass" and report["fps"] == 30 and report["keys"] == 91, report["findings"]
    assert (ROOT / sheet).read_bytes().startswith(b"\x89PNG")
    assert not list((ROOT / "build").glob(".motion-*"))
    jumped = motion("rig/mannequin", "--set", "stage=0", "--range", "14:40", "--planted", "FootL", status=3)
    slide, = jumped["findings"]
    assert slide["kind"] == "slide" and slide["metres"] > .3, slide


if __name__ == "__main__":
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="motion-test-") as directory:
        synthetic(Path(directory))
        mixed_tracks(Path(directory))
        film(Path(directory))
    print("Jumps, flashes, slides, loops, holds and key poses passed")
