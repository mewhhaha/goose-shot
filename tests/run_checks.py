"""Regression cases for the independent Footfall GLB checker."""

from concurrent.futures import ProcessPoolExecutor
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from cat9 import compare, summary
import cat_fore
import cat_hock
import cat_legs
from cli import run
from export_animation import unpack
import greyhound
import jockey
from run_export import measure

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import motion

ANIMALS = ("dog", "cat", "horse")


def export(path, animal, gait=3, lead=0):
    run("--set", "stage=0", "--set", f"animal={animal}", "--set", f"gait={gait}",
        "--set", f"lead_left={lead}", "--export-animation", path,
        film="examples/rig/footfall")


def displaced(path, out, *, sole, key=2):
    """Raise one foot in the bind palette, or slide the root for one key."""
    doc, data = unpack(path)
    buf = bytearray(path.read_bytes())

    def shift(index, k, row_size, component):
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        base = len(buf) - len(data) + view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        pos = base + k*view.get("byteStride", row_size) + 4*component
        value, = struct.unpack_from("<f", buf, pos)
        struct.pack_into("<f", buf, pos, value + .01)

    if sole:
        # Keep every motion key intact. Only a checker evaluating skin
        # positions will see that the left forefoot never reaches the floor.
        skin, = doc["skins"]
        joints = [doc["nodes"][i]["name"] for i in skin["joints"]]
        shift(skin["inverseBindMatrices"], joints.index("Skin_0_ForeL"), 64, 13)
    else:
        clip, = doc["animations"]
        outputs = set()
        for channel in clip["channels"]:
            target = channel["target"]
            name = doc["nodes"][target["node"]]["name"]
            if name in ("Pelvis", "Skin_0_Pelvis") and target["path"] == "translation":
                outputs.add(clip["samplers"][channel["sampler"]]["output"])
        assert outputs
        for index in outputs:
            shift(index, key, 12, 0)
    out.write_bytes(buf)


def check_gallop(tmp, animal):
    path = tmp / f"{animal}.glb"
    export(path, ANIMALS.index(animal))
    result = measure(path, animal)
    assert result["key_count"] == 241
    assert result["reach"]["span"] > 2 * result["tuck"]["span"]
    if animal != "horse":
        assert result["max_crossover"]["crossover"] > 0
        assert result["tuck"]["arch"] > result["reach"]["arch"]
    windows = {w["kind"] for w in result["flights"]}
    assert "gathered" in windows
    if animal == "dog":
        assert "extended" in windows
        rows = greyhound.compare(result)
        (field, count, mean, largest), = greyhound.summary(rows)
        assert field == "tail_lift" and count == 16
        assert mean < .07 and largest < .15, (mean, largest)
        assert result["cycle"][16][field] > 0 > result["cycle"][6][field]
    if animal == "horse":
        # Project the skinned hoof walls. These thresholds guard this
        # particular gallop and the manual Jockey observations.
        rows = jockey.compare(path)
        assert len(rows) == 100 and len({r["image"] for r in rows}) == 52
        limits = {"fold": (23, 6), "unfold": (7, 8), "reach": (11, 7),
                  "hock": (31, 7), "support": (10, 6), "nod": (18, 1.7)}
        for stage, count, mean, largest in jockey.summary(rows):
            n, threshold = limits[stage]
            assert count == n and mean < threshold, (stage, count, mean, largest)
        shoes = jockey.compare(path, shoes=True)
        assert len(shoes) == 26 and len({r["image"] for r in shoes}) == 11
        front, hind = jockey.summary(shoes)
        assert front[:2] == ("fore_shoe", 15) and front[2] < 32, front
        assert hind[:2] == ("hind_shoe", 11) and hind[2] < 47, hind


def smooth(path):
    """No leg joint may cover most of its travel between two keys."""
    clip = motion.Clip(path)
    worst = 0
    for name in (part + side for side in "LR" for part in
                 ("Shoulder", "Elbow", "Carpus", "Fore", "Hip", "Stifle", "Hock", "Hind")):
        turns = clip.local[clip.find(name)]
        steps = [motion.angle(a[1], b[1]) for a, b in zip(turns, turns[1:])]
        assert not motion.spikes(steps, 15, 3), (path.name, name)
        worst = max(worst, *steps)
    return worst


def check_cat(tmp):
    path = tmp / "left.glb"
    export(path, 1, lead=1)
    # An earlier fit matched the picks but turned the wrist 84° in one key.
    assert smooth(path) < 50
    cmd = [sys.executable, "tests/run_export.py", "cat", path, "--json"]
    report = json.loads(subprocess.check_output([*cmd, "--lead-left"]))
    assert report["feet"]["HindL"]["land"]["key"] == 0
    assert report["comparison"] and report["period_frames"] == len(report["cycle"]) == 18
    # Guard the fitted take. These are regressions for this particular
    # recording and coat, not biological limits on other cats.
    limits = {"tail_drop": (26, .11), "tail_reach": (26, .10), "arch": (24, .02),
              "span": (24, .11), "rump_rise": (24, .08)}
    measurements = compare(report)
    assert len(measurements) == 124
    for field, count, mean, largest in summary(measurements):
        n, threshold = limits[field]
        assert count == n and mean < threshold, (field, mean, largest)
    # Each picked corner is a measurement of a visible outline. A pad
    # tip alone provides no wrist angle. Preserve missing observations.
    cat_legs.self_test()
    cat_fore.self_test()
    legs = cat_legs.compare(path, report)
    assert len(legs) == 178 and len({r["image"] for r in legs}) == 27
    assert {r["field"] for r in legs} >= {"fore_fold_deg", "hind_height_h", "fore_pad_pitch_deg"}
    # A paw hanging straight below a folded wrist, or a hind leg landing
    # on a high hock, exceeds these limits.
    limits = {"fore_fold_deg": 29, "fore_reach_deg": 6, "fore_shaft_deg": 21,
              "fore_drop_h": .045, "hind_height_h": .045, "hind_lead_h": .13,
              "hind_shaft_deg": 11, "hind_shaft_h": .035, "hind_land_deg": 9,
              "hind_swing_deg": 4}
    errors = {field: mean for field, _, mean, _ in cat_legs.summary(legs)}
    for field, threshold in limits.items():
        assert errors[field] < threshold, (field, errors[field])
    sections = cat_fore.compare(path, report)
    assert len(sections) == 44 and len({r["image"] for r in sections}) == 7
    # The current reach falls short of the outer arm cut in image 1649.
    # Filling that gap must not silently allow a different cut to vanish.
    missing = [(r["image"], r["field"], r["station_h"]) for r in sections if r["skin_h"] is None]
    assert missing in ([], [(1649, "arm", round(60/cat_fore.H, 4))]), missing
    assert all((r["delta_h"] is None) == (r["skin_h"] is None) for r in sections)
    assert sum(n for _, _, n, *_ in cat_fore.summary(sections)) == len(sections) - len(missing)
    hocks = cat_hock.compare(path, report)
    assert {r["stage"] for r in hocks} == {"approach", "load", "rise", "push"}
    assert len(cat_hock.observations()) == 15
    for r in hocks:
        if r["stage"] == "load":
            assert .10 < r["height_h"] < .23, (r["key"], r["height_h"])
    assert all(r["tail_drop"] > 0 for r in report["cycle"])
    wrong = subprocess.run(cmd, capture_output=True, text=True)
    assert wrong.returncode == 1 and "differs by" in wrong.stderr and not wrong.stdout


def check_rejected(tmp):
    changed = tmp / "edited.glb"
    for label, message in (("trot", "repeat"), ("floating", "never"), ("sliding", "slipped"),
                           ("rolling", "slipped")):
        animal = "horse" if label == "rolling" else "dog"
        if label == "rolling":
            # Only the leading forefoot holds at f20. Moving the root
            # here must be caught even as the heel rises off the floor.
            displaced(tmp / "horse.glb", changed, sole=False, key=20)
        elif label == "trot":
            export(changed, 0, gait=2)
        else:
            displaced(tmp / "dog.glb", changed, sole=label == "floating")
        try:
            measure(changed, animal)
        except ValueError as exc:
            assert message in str(exc), (label, exc)
        else:
            raise AssertionError(f"accepted a {label} clip")


def check(tmp):
    """Run the independent exports together. The edited clips reuse two of them."""
    with ProcessPoolExecutor(4) as pool:
        jobs = [pool.submit(check_gallop, tmp, animal) for animal in ANIMALS]
        for job in [*jobs, pool.submit(check_cat, tmp)]:
            job.result()
    check_rejected(tmp)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory).resolve().relative_to(Path.cwd()))
    print("Footfall GLB running checks passed")
