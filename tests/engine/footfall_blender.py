"""Measure the first stride of one or more imported Footfall runs in Blender 4.3.

blender -b --factory-startup --python-exit-code 1 \
    --python tests/engine/footfall_blender.py -- build/dog-run.glb
"""
import argparse
import json
from math import ceil
from pathlib import Path
import sys

import bpy
import numpy as np  # bundled with Blender

FEET = ("ForeL", "ForeR", "HindL", "HindR")
# Bind shoulder height in metres, name, stride length in 60 Hz frames.
BREEDS = {0.55: ("dog", 18), 0.25: ("cat", 18), 1.4: ("horse", 27)}


def fcurves(animation):
    """Blender 4.4 moved curves into slotted actions. Blender 5 dropped the old list."""
    action = animation.action
    if hasattr(action, "fcurves"):
        return action.fcurves
    return [c for layer in action.layers for strip in layer.strips
            for bag in strip.channelbags if bag.slot_handle == animation.action_slot_handle
            for c in bag.fcurves]


def soles(coat, rig, height):
    # The importer maps glTF Y to Blender Z. In the rest mesh each flat
    # contact patch lies at Z = 0 and belongs to just one foot. Allow
    # submicrometre rounding when Blender reconstructs the bind pose.
    groups = {coat.vertex_groups["Skin_0_" + foot].index: [] for foot in FEET}
    for v in coat.data.vertices:
        if abs(v.co.z) <= 1e-6 * height:
            group, = v.groups
            if group.weight != 1 or group.group not in groups:
                raise ValueError("unexpected sole weights")
            groups[group.group].append(v.index)
    if any(len(indices) < 5 for indices in groups.values()):
        raise ValueError("missing sole vertices")
    # glTF +X remains +X in Blender. Check the named bind and its mesh
    # together, since the landing order below accepts either lead.
    for foot, indices in zip(FEET, groups.values()):
        side = 1 if foot.endswith("L") else -1
        bone = rig.data.bones["Skin_0_" + foot]
        if side * (rig.matrix_world @ bone.head_local).x <= 0:
            raise ValueError(f"{foot} on wrong side of bind")
        if any(side * (coat.matrix_world @ coat.data.vertices[i].co).x <= 0 for i in indices):
            raise ValueError(f"{foot} on wrong side of rest mesh")
        # Forward in the glTF bind (+Z) becomes −Y in Blender. Keep
        # the same forwardmost vertex for the entire contact episode.
        indices.sort(key=lambda i: (coat.matrix_world @ coat.data.vertices[i].co).y)
    return list(groups.values())


def measure_hold(foot, positions, step, height, rolling=False):
    # Contact is determined only at stored keys, leaving interpolation
    # errors visible. A horse may roll onto the front edge after landing.
    z = np.abs(positions[::step, :, 2])
    flat = z.max(axis=1) <= 1e-5 * height
    down = z.min(axis=1) <= 1e-5 * height if rolling else flat
    if rolling and np.any(down & (z[:, 0] > 1e-5 * height)):
        raise ValueError(f"{foot} lost the toe during support")
    land = np.flatnonzero(~down[:-1] & down[1:]) + 1
    if down[0] != down[-1] or len(land) != 1 or not flat[land[0]]:
        raise ValueError(f"{foot} does not complete one contact cycle")
    held = np.flatnonzero(down[:-1] & down[1:])
    if not len(held):
        raise ValueError(f"{foot} never holds the ground")
    at_keys = between = 0.0
    for i in held:
        start = i * step
        if i == 0 or not down[i - 1]:
            anchor = positions[start, :, :2]
        # Check the whole plate while flat and its front edge through
        # breakover. The anchor stays at its original landing position.
        count = len(anchor) if flat[i] and flat[i+1] else 1
        offset = positions[start:start + step + 1, :count, :2] - anchor[:count]
        distance = np.linalg.norm(offset, axis=2)
        at_keys = max(at_keys, distance[-1].max())
        between = max(between, distance[1:-1].max())
    return at_keys, between, 0 if down[0] else land[0]


def measure(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 60
    scene.render.fps_base = 1
    if bpy.ops.import_scene.gltf(filepath=str(path.resolve())) != {"FINISHED"}:
        raise ValueError(f"could not import {path}")
    coat = scene.objects["Coat"]
    rig = coat.find_armature()
    chest = rig.data.bones["Skin_0_Chest"]
    height = round((rig.matrix_world @ chest.head_local).z, 5)
    if height not in BREEDS:
        raise ValueError("expected Footfall's default scale")
    animal, stride = BREEDS[height]
    curves = fcurves(rig.animation_data)
    keys = len(curves[0].keyframe_points)
    density, extra = divmod(keys - 1, 240)
    if extra or not 1 <= density <= 64 or any(len(c.keyframe_points) != keys for c in curves):
        raise ValueError("expected a full four-second Footfall export")
    if any(abs(point.co.x - i / density) > 3e-5
           for i, point in enumerate(curves[0].keyframe_points)):
        raise ValueError("expected uniform keys starting at zero")

    # Include every stored key and midpoint, using at least 32 intervals
    # per original frame so both 60 and 480 Hz get the same sampling grid.
    step = 2 * ceil(16 / density)
    rate = density * step
    patches = soles(coat, rig, height)
    tracks = [[] for _ in FEET]
    lowest = []
    deps = bpy.context.evaluated_depsgraph_get()
    xyz = np.empty((len(coat.data.vertices), 3), dtype=np.float32)
    for t in range(stride * rate + 1):
        scene.frame_set(t // rate, subframe=(t % rate) / rate)
        posed = coat.evaluated_get(deps)
        posed.data.vertices.foreach_get("co", xyz.ravel())
        world = np.array(posed.matrix_world)
        lowest.append((xyz @ world[2, :3]).min() + world[2, 3])
        for track, indices in zip(tracks, patches):
            track.append(xyz[indices] @ world[:3, :3].T + world[:3, 3])

    measurements = [measure_hold(foot, np.array(track), step, height, animal == "horse")
                    for foot, track in zip(FEET, tracks)]
    key_slide, interior_slide, landings = zip(*measurements)
    fore = sorted(landings[:2])
    hind = sorted(landings[2:])
    if hind[0] != 0 or not 0 < hind[1] < fore[0] < fore[1]:
        raise ValueError("expected two hind strikes then two fore strikes in a gallop")
    stored = np.arange(len(lowest)) % step == 0
    z = np.array(lowest)
    return dict(file=path.name, animal=animal, keys=keys, hz=60 * density,
                end_frame=stride, intervals_per_frame=rate,
                key_min_mm=1000 * float(z[stored].min()),
                between_min_mm=1000 * float(z[~stored].min()),
                key_slide_mm=1000 * float(max(key_slide)),
                between_slide_mm=1000 * float(max(interior_slide)))


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Run in a fresh background Blender process")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="+")
    args = parser.parse_args(sys.argv[sys.argv.index("--")+1:])
    for path in args.paths:
        row = measure(path)
        print("Footfall", json.dumps(row, allow_nan=False), flush=True)
        if row["key_min_mm"] < -0.05 or row["key_slide_mm"] > 0.05:
            raise ValueError(f"{path} lost contact at stored keys")
