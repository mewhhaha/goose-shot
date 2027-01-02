"""Bind the carved sample cat through the public command, then review its clips."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from png_reader import read_png

ROOT = Path(__file__).resolve().parent.parent


def run(tool, *args, expected=0, worker=None):
    env = {**os.environ, **({"SHOT_WORKER": worker} if worker else {})}
    done = subprocess.run([ROOT / "goose-shot", tool, *map(str, args)], cwd=ROOT, capture_output=True, text=True, env=env)
    assert done.returncode == expected, (args, done.returncode, done.stdout, done.stderr)
    return json.loads(done.stdout)


def glb(path):
    data = path.read_bytes()
    assert data[:4] == b"glTF"
    size = struct.unpack_from("<I", data, 12)[0]
    return json.loads(data[20:20 + size])


def main(tmp):
    cat, out, proof = tmp / "cat.glb", tmp / "walk.glb", tmp / "walk.png"
    run("carve", ROOT / "docs/gallery/carve-sheet.jpg", "--out", cat, "--height", "0.5",
        "--triangles", "6000", "--detail", "112")
    report = run("bind", cat, "--out", out, "--proof", proof)
    assert report["status"] == "pass" and report["kind"] == "cat" and report["tail"] and len(report["joints"]) == 37
    joints = report["joints"]
    assert {"Belly", "HaunchL", "RibR"} <= set(joints) and joints["ShoulderL"][0] > 0 > joints["ShoulderR"][0] and joints["Head"][2] > joints["Pelvis"][2]
    assert [clip["name"] for clip in report["clips"]] == ["Walk", "Trot", "Run", "Leap"]
    # Keep the solver samples so the exported paws clear the floor between keys.
    for clip in report["clips"]:
        assert abs(clip["frames"] - 1 - 240 * clip["seconds"]) <= 1.01, clip
    speeds = [clip["speed"] for clip in report["clips"][:3]]
    leap = report["clips"][3]
    assert 0.2 < speeds[0] < speeds[1] < speeds[2] < 6 and [clip["loop"] for clip in report["clips"]] == [True, True, True, False] and all(clip["miss"] < 1e-4 for clip in report["clips"])
    # It lands on the shelf, forepaws first.
    assert abs(leap["edge"][1] - leap["shelf"]) < 0.01 and leap["leaves"] < leap["lands"][0] < leap["lands"][1] < leap["seconds"]
    assert 1.5 < leap["push"] < 7 and 1 < leap["speed"] < 6
    before, after = glb(cat), glb(out)
    assert len(after["images"]) == len(before["images"]) == 1
    assert len(after["skins"][0]["joints"]) == 37 and [a["name"] for a in after["animations"]] == ["Walk", "Trot", "Run", "Leap"]
    rows = read_png(proof, 3)
    assert len(rows) == 520 and len(rows[0]) == 3 * 960
    # The report's own review commands hold for every clip.
    def review(item):
        index, clip = item
        words = clip["check"].split()
        assert words[:2] == ["./goose-shot", "motion"] and any(w.startswith("Fore") and ":" in w for w in words)
        assert run("motion", *words[2:], worker=f"bind-{index}")["status"] == "pass"
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(review, enumerate(report["clips"])))

    # Games move the actor themselves.
    still = run("bind", cat, "--out", tmp / "still.glb", "--clips", "walk", "--in-place")
    assert still["in_place"] and "--planted" not in still["clips"][0]["check"]
    travel = [run("motion", path, "--clip", "0", worker="bind-0")["joints"][0]["start"] for path in (out, tmp / "still.glb")]
    assert travel[0] == travel[1]
    ends = [a["extras"]["goose_motion"]["displacement"][2] for a in (after["animations"][0], glb(tmp / "still.glb")["animations"][0])]
    assert abs(ends[0] - 2 * report["clips"][0]["stride"]) < 1e-4 and abs(ends[1]) < 1e-4

    # Another shelf, and the older name of the run. A leap always travels.
    low = run("bind", cat, "--out", tmp / "low.glb", "--clips", "gallop,leap", "--shelf", "0.6", "--in-place")
    assert [clip["name"] for clip in low["clips"]] == ["Run", "Leap"] and abs(low["clips"][1]["shelf"] - 0.6) < 1e-5
    assert "--planted" not in low["clips"][0]["check"] and "--planted" in low["clips"][1]["check"]
    assert "--loop" not in low["clips"][1]["check"]
    # The leading elbow must open smoothly at the 60 cm shelf from the guide.
    review((1, low["clips"][1]))

    # A standing horse without bones gets a horse's gaits and the steps of
    # a film. The bones stay close to the photos those steps came from.
    horse, filmed, trot = tmp / "horse.glb", tmp / "filmed.glb", "docs/gallery/horse-trot"
    subprocess.run([ROOT / "goose-shot", "rig/footfall", "--set", "animal=2", "--set", "gait=-1", "--export", horse], cwd=ROOT, check=True, capture_output=True)
    gaits = run("bind", horse, "--like", "horse", "--out", filmed, "--stride", f"{trot}/stride.json")
    assert gaits["kind"] == "horse" and [clip["name"] for clip in gaits["clips"]] == ["Walk", "Trot", "Gallop", "Filmed Trot"]
    assert gaits["clips"][0]["speed"] < gaits["clips"][1]["speed"] < gaits["clips"][2]["speed"]
    assert {"HaunchL", "ArmR", "Belly"} <= set(gaits["joints"]) and len(gaits["joints"]) == 37
    assert all("--max-slide" in clip["check"] for clip in gaits["clips"])
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(review, enumerate(gaits["clips"])))
    for clip in ("Trot", "Filmed Trot"):
        near = run("beside", filmed, trot, "--clip", clip)
        assert near["status"] == "pass" and near["measured"] > 20, near
    assert run("beside", filmed, trot, "--clip", "Walk", expected=3)["findings"]
    assert "stride" in run("bind", horse, "--out", tmp / "no.glb", "--stride", f"{trot}/marks.json", expected=2)["message"]

    # Say what to change, and leave the files alone.
    old = out.read_bytes()
    assert "already exists" in run("bind", cat, "--out", out, expected=2)["message"]
    assert "--turn 90" in run("bind", cat, "--out", out, "--force", "--turn", "90", expected=2)["message"]
    new = tmp / "new.glb"
    assert "model not found" in run("bind", tmp / "none.glb", "--out", new, expected=2)["message"]
    assert "clips expects" in run("bind", cat, "--out", new, "--clips", "walk,jog", expected=2)["message"]
    assert "other than the model" in run("bind", cat, "--out", cat, "--force", expected=2)["message"]
    assert "detail" in run("bind", cat, "--out", new, "--detail", "9", expected=2)["message"]
    assert "shelves between" in run("bind", cat, "--out", new, "--shelf", "3", expected=2)["message"]
    assert "only a cat" in run("bind", cat, "--out", new, "--like", "horse", "--clips", "leap", expected=2)["message"]
    (tmp / "text.glb").write_text("not a model")
    run("bind", tmp / "text.glb", "--out", new, expected=2)
    assert out.read_bytes() == old and not new.exists() and not list(tmp.glob(".bind-*"))


if __name__ == "__main__":
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as folder:
        # The report prints a command that is split on spaces.
        main(Path(folder).relative_to(ROOT))
    print("Bound the carved cat, reviewed its walk, trot, run and leap and refused bad input")
