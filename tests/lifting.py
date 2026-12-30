"""Measure the weighted arm from exported GLBs, including its driven geometry."""
import json
import math
from pathlib import Path
import struct
import subprocess
import tempfile

from export_animation import unpack


def pose(path, frame, **settings):
    options = [flag for key, value in settings.items() for flag in ("--set", f"{key}={value}")]
    subprocess.run(["./goose-shot", "rig/catch", "--at", f"f{frame}", *options,
                    "--export", path], check=True)
    doc, data = unpack(path)
    nodes = {n["name"]: n for n in doc["nodes"] if "name" in n}

    def vertices(name):
        primitive, = doc["meshes"][nodes[name]["mesh"]]["primitives"]
        acc = doc["accessors"][primitive["attributes"]["POSITION"]]
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        assert acc["type"] == "VEC3" and acc["componentType"] == 5126
        return [struct.unpack_from("<3f", data, start + i * view.get("byteStride", 12))
                for i in range(acc["count"])]

    hand = nodes["Weight"]
    state = hand["extras"]
    pivot = nodes["ulna"]["translation"]
    axis = [a-b for a, b in zip(hand["translation"], pivot)]
    assert math.isclose(math.hypot(*axis), 0.306, abs_tol=1e-6)
    assert abs(math.atan2(axis[1], axis[0]) - (state["angle_rad"] - 0.46)) < 1e-6
    assert abs(state["time_s"] - frame/30) < 1e-6
    assert abs(state["torque_Nm"]) <= state["strength_Nm"]
    assert abs(state["inertia_kg_m2"] - (0.018 + state["load_kg"]*0.306**2)) < 1e-6
    assert abs(state["gravity_Nm"] + state["load_kg"]*9.81*axis[0]) < 1e-5
    assert abs(state["torque_Nm"] - state["strength_Nm"]*(state["biceps"]-state["triceps"])) < 1e-6
    assert min(state["biceps"], state["triceps"]) == 0
    shapes = {name: vertices(name) for name in ("Biceps", "Triceps", "BicepsTendons", "TricepsTendons")}
    assert all(shapes.values())
    return state, shapes


def moved(a, b):
    assert len(a) == len(b)
    return max(math.dist(x, y) for x, y in zip(a, b))


def check(path):
    normal, rest = pose(path, 60, impact=0)
    weak, _ = pose(path, 60, strength=1, impact=0)
    light, _ = pose(path, 60, load=0.25, impact=0)
    assert normal["target_rad"] == weak["target_rad"] == light["target_rad"]
    assert weak["angle_rad"] < 0.2 and 1.3 < normal["angle_rad"] < light["angle_rad"]
    assert weak["biceps"] == 1 and light["biceps"] < normal["biceps"] < 0.5
    # At the strike the angle is continuous. Changing the sign changes
    # which muscle supplies the braking torque, before the next frame.
    down, flex = pose(path, 60)
    up, braking = pose(path, 60, impact=0.48)
    for hit in (down, up):
        assert hit["angle_rad"] == normal["angle_rad"]
        dv = hit["velocity_rad_s"] - normal["velocity_rad_s"]
        assert abs(dv - hit["impact_Nms"]/hit["inertia_kg_m2"]) < 1e-5
    assert down["biceps"] == 1 and up["triceps"] == 1
    assert down["biceps_radius_m"] > normal["biceps_radius_m"] + 0.003
    assert up["triceps_radius_m"] > normal["triceps_radius_m"] + 0.002
    assert moved(flex["Biceps"], rest["Biceps"]) > 0.003
    assert moved(braking["Triceps"], rest["Triceps"]) > 0.002
    assert flex["Triceps"] == rest["Triceps"]
    # A delayed impulse has no effect before its timestamp.
    later, meshes = pose(path, 60, hit_time=2.2)
    assert later["velocity_rad_s"] == normal["velocity_rad_s"] and meshes == rest
    falling, after = pose(path, 71)
    recovered, _ = pose(path, 90)
    assert falling["angle_rad"] < 0.6 and recovered["angle_rad"] > 1.35
    assert moved(after["BicepsTendons"], rest["BicepsTendons"]) > 0.015
    assert moved(after["TricepsTendons"], rest["TricepsTendons"]) > 0.01
    assert pose(path, 60) == (down, flex)
    print("Catch GLB effort, impulse, load and recovery checks passed")


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory)/"catch.glb")
    log = subprocess.check_output(["./goose-shot", "rig/catch", "--qa", "--qa-name", "Plate1",
                                   "--qa-margin", "4", "--qa-strict"], text=True)
    summary = json.loads(log.splitlines()[-1])
    assert summary["issues"] == 0 and summary["checked"] == 121
