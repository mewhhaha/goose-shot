"""Exercise contact windows on the real retargeted walk and moving pins."""

import json
from pathlib import Path
import subprocess as sp
import tempfile


def run(film, path, status=0):
    p = sp.run(["./goose-shot", "contacts", film, path], capture_output=True, text=True)
    assert p.returncode == status, (film, p.returncode, p.stdout[:1200], p.stderr)
    report = json.loads(p.stdout)
    assert report["version"] == 1 and report["command"] == "contacts"
    assert report["status"] == {0: "pass", 3: "fail", 2: "error"}[status]
    return report


def check(tmp):
    source = Path("examples/rig/plant.contacts.json")
    walk = run("rig/plant", source)
    assert walk == run("rig/plant", source)
    assert len(walk["contacts"]) == 4 and walk["units"] == "m"
    for contact in walk["contacts"]:
        assert contact["checked"] == 15 and not contact["failures"]
        assert contact["anchor_frame"] in (0, 15)
        assert contact["worst"]["slide"]["value"] < 0.01
    plan = json.loads(source.read_text())
    path = tmp / "contact plan.json"

    def changes(*contacts, status=3, film="rig/plant"):
        path.write_text(json.dumps({**plan, "contacts": contacts}))
        return run(film, path, status)

    base = plan["contacts"][0]
    low = dict(base, plane={"axis": "y", "value": -0.05})
    high = dict(base, plane={"axis": "y", "value": 0.05})
    wrong = changes(low, high)
    assert wrong["failed_frames"] == list(range(15))
    for row, kind in zip(wrong["contacts"], ["gap", "penetration"]):
        assert len(row["failures"]) == 15 and row["worst"][kind]["value"] > 0.039
        assert all([r["kind"] for r in f["reasons"]] == [kind] for f in row["failures"])
    late = changes(dict(base, end=29))
    assert min(late["failed_frames"]) >= 15
    assert late["contacts"][0]["worst"]["slide"]["value"] > 0.05

    fixture = "tests/fixtures/subjects.goose"
    pair = {"start": 0, "end": 1, "subject": "/A~1B~0/Pin", "against": "/Other/Pin",
            "distance": 0.5 ** 0.5}
    pins = changes(pair, film=fixture)
    assert pins["failed_frames"] == [1]
    result = pins["contacts"][0]
    assert result["worst"]["slide"] == {"frame": 1, "value": 1}
    assert [r["kind"] for r in result["failures"][0]["reasons"]] == ["slide"]
    changes(dict(pair, max_slide=1), film=fixture, status=0)
    missing = changes(dict(pair, subject="Gone"), dict(pair, subject="Pin"),
                      dict(pair, subject="/Other/Pin", against="Pin"), film=fixture)
    assert [w["failures"][0]["reasons"][0]["kind"] for w in missing["contacts"]] == [
        "missing", "ambiguous", "ambiguous"]
    for change in ({"max_gap": -1}, {"end": False}, {"subject": 1}, {"max_slip": 0.2},
                   {"plane": {}}, {"end": 4096}, {"start": 8, "end": 2}):
        bad = changes({**pair, **change}, film=fixture, status=2)
        assert "message" in bad
    path.write_text('{"version":1,"version":2}')
    assert "duplicate" in run(fixture, path, 2)["message"]


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        check(Path(directory))
    print("contact checks passed")
