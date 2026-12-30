"""Subject names, path ambiguity and slot changes in a real film and a small fixture."""
import json
import subprocess as sp


def lines(*args, expected=0):
    p = sp.run(["./goose-shot", *args], text=True, capture_output=True)
    assert p.returncode == expected, (args, p.returncode, p.stdout[-1000:], p.stderr)
    return [json.loads(v) for v in p.stdout.splitlines()]


post = ("rig/postmark", "--draft", "--at", "f30")
slot = None
for mail, name in (("1", "Paper"), ("0", "FingerL0")):
    args = (*post, "--set", "mail=" + mail)
    entries = lines(*args, "--scout", "--json")
    if mail == "1":
        paper, = (e for e in entries if e["object_name"] == "Paper")
        slot = paper["object"]
    obj = next(e for e in entries if e["object"] == slot)
    assert obj["object_name"] == name, obj
    assert obj["object_path"].endswith("/" + name)
    assert len(obj["world_origin"]) == 3
    frame, total = lines(*args, "--qa", "--qa-name", "Paper", "--qa-strict",
                         expected=0 if mail == "1" else 3)
    if mail == "1":
        assert frame["selection"]["object"] == slot and total["issues"] == 0
        hit, = lines(*args, "--pick", "141,187", "--json")
        for key in ("object", "object_name", "object_path", "material_name"):
            assert hit[key] == obj[key], (key, hit, obj)
    else:
        assert frame["selection"]["object"] is None
        assert frame["findings"][0]["reason"] == "missing" and total["issues"] == 1

# The arm extends furthest sideways between the resting and raised poses.
for tall in ("0", "1"):
    for wave, frame in (("0.55", "f47"), ("0.7", "f104")):
        pose, total = lines("rig/postmark", "--at", frame, "--set", "tall=" + tall,
                            "--set", "wave=" + wave, "--qa", "--qa-name", "PalmR",
                            "--qa-margin", "8", "--qa-strict")
        assert pose["selection"]["object_name"] == "PalmR" and total["issues"] == 0

fixture = "tests/fixtures/subjects.goose"
path = "/A~1B~0/Pin"
a, b, summary = lines(fixture, "--qa", "--qa-name", path, "--qa-jump", "1",
                      "--qa-strict", expected=3)
assert [f["selection"]["object"] for f in (a, b)] == [0, 1]
assert [f["selection"]["object_path"] for f in (a, b)] == [path, path]
assert b["findings"][0]["kind"] == "jump" and b["findings"][0]["material_name"] == "Brass"
assert summary["jumps"] == summary["issues"] == 1
a, summary = lines(fixture, "--qa", "--qa-name", "Pin", "--at", "f0", "--qa-strict", expected=3)
assert a["findings"][0]["reason"] == "ambiguous" and a["selection"]["object"] is None
for more in (("--qa-all",), ("--qa-object", "1"), ("--qa-name", "Other")):
    lines(fixture, "--qa", "--qa-name", "Pin", *more, expected=2)
lines(fixture, "--qa-name", "Pin", expected=2)
lines(fixture, "--qa", "--qa-name", "--qa-all", expected=2)
a, summary = lines(fixture, "--qa", "--qa-name", "/Other/--Flag", "--at", "f0", "--qa-strict", expected=3)
assert a["findings"][0]["reason"] == "hidden" and a["selection"]["object_path"] == "/Other/--Flag"
assert summary["issues"] == 1
flat = lines("orbit", "--scout", "--json", "--at", "f12")
assert all(row["object_name"] is None and row["object_path"] is None for row in flat)
print("Named inspection, path escaping, ambiguity and slot-independent QA passed")
