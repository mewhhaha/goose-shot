"""Verify planted meshes and pairs of named landmarks in world space."""

import json
import math
from pathlib import Path
import subprocess as sp
import tempfile

from review_image import Parser, command, require

SHOT = Path(__file__).resolve().parents[1] / "goose-shot"
METRICS = ("gap", "penetration", "slide")
LIMITS = {"max_" + key for key in METRICS}


def unique_fields(items):
    result = {}
    for key, value in items:
        require(key not in result, f"duplicate field {key}")
        result[key] = value
    return result


def fields(obj, keys, context):
    require(isinstance(obj, dict), f"{context} must be an object")
    extra = sorted(obj.keys() - keys)
    require(not extra, f"{context}: unknown fields {extra}")


def number(value, where, minimum=0):
    require(type(value) in (float, int) and minimum <= value <= 1e30,
            f"{where} must be a finite number in [{minimum}, 1e30]")


def read_plan(path):
    plan = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_fields)
    fields(plan, {"version", "units", "contacts"} | LIMITS, "plan")
    require(type(plan.get("version")) is int and plan["version"] == 1, "expected plan version 1")
    require(isinstance(plan.get("units"), str) and plan["units"].strip(), "specify the film's world units")
    windows = plan.get("contacts")
    require(isinstance(windows, list) and 1 <= len(windows) <= 128, "provide 1 to 128 contacts")
    for key in sorted(LIMITS & plan.keys()):
        number(plan[key], key)
    for i, window in enumerate(windows):
        where = f"contacts[{i}]"
        fields(window, {"subject", "start", "end", "plane", "against", "distance"} | LIMITS, where)
        start, end = window.get("start"), window.get("end")
        require(type(start) is int and type(end) is int and 0 <= start <= end <= 2147483647,
                f"{where}: expected integer frames 0 <= start <= end")
        require(("plane" in window) != ("against" in window), f"{where}: choose plane or against")
        for key in ("subject", "against") if "against" in window else ("subject",):
            require(isinstance(window.get(key), str) and window[key].strip(), f"{where}: provide a name or /path for {key}")
        if "plane" in window:
            require("distance" not in window, f"{where}: distance is only for a landmark pair")
            plane = window["plane"]
            fields(plane, {"axis", "value"}, where + ".plane")
            require(plane.get("axis") in ("x", "y", "z", "-x", "-y", "-z"), f"{where}: unknown plane axis")
            number(plane.get("value"), where + ".plane.value", -1e30)
        else:
            require(window["against"] != window["subject"], f"{where}: choose different landmarks")
            number(window.get("distance", 0), where + ".distance")
        for key in sorted(LIMITS):
            window.setdefault(key, plan.get(key))
            number(window[key], where + "." + key)
    first, last = min(w["start"] for w in windows), max(w["end"] for w in windows)
    require(last - first < 4096, "split runs spanning more than 4096 frames")
    require(sum(w["end"] - w["start"] + 1 for w in windows) <= 16384, "split runs over 16384 contact samples")
    return plan, first, last


def scout(args, windows, first, last):
    # Keep only the selected instances. An absent row differs from an
    # ambiguous one. Never silently follow the first of several matches.
    wanted = {w[key] for w in windows for key in ("subject", "against") if key in w}
    frames = {f: {} for f in range(first, last + 1)}
    cmd = [SHOT, "run", args.film, "--scout", "--json", "--range", f"{first}:{last}"]
    for setting in args.set:
        cmd.extend(["--set", setting])
    if args.variant is not None:
        cmd.extend(["--variant", args.variant])
    with tempfile.TemporaryFile() as errors, sp.Popen(cmd, stdout=sp.PIPE, stderr=errors) as proc:
        for line in proc.stdout:
            row = json.loads(line)
            require(isinstance(row, dict) and row.get("type") == "scout" and row.get("frame") in frames,
                    "expected JSON scout records in the requested range")
            frame = frames[row["frame"]]
            for key, is_path in (("object_name", False), ("object_path", True)):
                label = row.get(key)
                if label in wanted and label.startswith("/") == is_path:
                    frame[label] = None if label in frame else row
        if proc.wait():
            errors.seek(0)
            raise ValueError(f"{args.film}: " + errors.read(4096).decode("utf-8", "replace").strip())
    return frames


def subtract(a, b):
    return [x - y for x, y in zip(a, b)]


def measure(window, frame):
    subject = frame[window["subject"]]
    position = subject["world_origin"]
    if "plane" in window:
        plane = window["plane"]
        axis = "xyz".index(plane["axis"][-1])
        reverse = plane["axis"].startswith("-")
        edge = subject["world_bounds"][int(reverse)][axis]
        separation = (plane["value"] - edge) if reverse else (edge - plane["value"])
        # Track the projected pivot, independent of which vertex is lowest.
        point = [p for i, p in enumerate(position) if i != axis]
    else:
        point = subtract(position, frame[window["against"]]["world_origin"])
        separation = math.hypot(*point) - window.get("distance", 0)
    return point, separation


def evaluate(window, frames):
    reference = None
    anchor = None
    failures = []
    worst = {}
    checked = 0
    for f in range(window["start"], window["end"] + 1):
        frame = frames[f]
        reasons = []
        for key in ("subject", "against"):
            if key not in window:
                continue
            label = window[key]
            if label not in frame or frame[label] is None:
                reasons.append({"kind": "missing" if label not in frame else "ambiguous", "selector": label})
        if not reasons:
            row = frame[window["subject"]]
            if "plane" in window and not row.get("world_bounds"):
                reasons.append({"kind": "empty_mesh", "selector": window["subject"]})
            elif "against" in window and row["object"] == frame[window["against"]]["object"]:
                reasons.append({"kind": "same_landmark"})
        if not reasons:
            point, separation = measure(window, frame)
            if reference is None:
                reference, anchor = point, f
            checked += 1
            values = (max(0.0, separation), max(0.0, -separation), math.dist(reference, point))
            for key, value in zip(METRICS, values):
                limit = window["max_" + key]
                if key not in worst or value > worst[key]["value"]:
                    worst[key] = {"frame": f, "value": value}
                if value > limit:
                    reasons.append({"kind": key, "value": value, "limit": limit, "excess": value - limit})
        if reasons:
            failures.append({"frame": f, "reasons": reasons})
    return {"contact": window, "checked": checked, "anchor_frame": anchor, "worst": worst, "failures": failures}


def contacts():
    parser = Parser(prog="goose-shot contacts", description=__doc__)
    parser.add_argument("film")
    parser.add_argument("plan", type=Path, help="version 1 contact plan, e.g. examples/rig/plant.contacts.json")
    parser.add_argument("--set", action="append", default=[], metavar="NAME=VALUE")
    parser.add_argument("--variant")
    args = parser.parse_args()
    plan, first, last = read_plan(args.plan)
    frames = scout(args, plan["contacts"], first, last)
    results = [evaluate(window, frames) for window in plan["contacts"]]
    failed = sorted({item["frame"] for row in results for item in row["failures"]})
    return {"status": "fail" if failed else "pass", "film": args.film, "units": plan["units"],
            "set": args.set, "variant": args.variant, "failed_frames": failed, "contacts": results}


if __name__ == "__main__":
    raise SystemExit(command("contacts", contacts))
