"""Run inside Blender 4.3.2, invoked by cutscene.py."""
import json
from math import dist
from pathlib import Path
import sys

import bpy
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Vector

mode, folder = sys.argv[sys.argv.index("--")+1:]
root = Path(folder)


def generate():
    cube = bpy.data.objects["Cube"]
    mat = bpy.data.materials.new(name="Finish")
    mat.use_nodes = True
    cube.data.materials.clear()
    cube.data.materials.append(mat)
    for name in ("camera", "light"):
        bpy.ops.export_scene.gltf(
            filepath=str(root/f"{name}.glb"), export_format="GLB",
            export_cameras=True, export_lights=name == "light", export_tangents=True,
        )


def load(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.fps = 24
    s.render.resolution_x = 960
    s.render.resolution_y = 540
    s.render.resolution_percentage = 100
    bpy.ops.import_scene.gltf(filepath=str(path))
    bpy.context.view_layer.update()
    return s


def project(scene, camera, point):
    p = world_to_camera_view(scene, camera, Vector(point))
    return p.x, 1-p.y, p.z


def capture(path, lights):
    s = load(path)
    camera, = [o for o in s.objects if o.type == "CAMERA"]
    lamps = [o for o in s.objects if o.type == "LIGHT"]
    assert len(lamps) == lights
    values = [
        tuple(axis) for obj in [camera, *lamps] for axis in obj.matrix_world
    ]
    values.append((camera.data.angle_y, camera.data.clip_start, camera.data.clip_end))
    if lamps:
        assert lamps[0].data.type == "POINT"
        values.append((*lamps[0].data.color, lamps[0].data.energy))
    for target in [(0, 0, 0), (1, 0, 0), (-0.5, 0.6, 0.8)]:
        values.append(project(s, camera, target))
    return values


def gltf(v):
    return v.x, v.z, -v.y


def animated(path):
    s = load(path)
    camera = s.objects["View"]
    lamp = s.objects["Follow"]
    assert lamp.data.type == "SPOT" and lamp.parent == camera.parent
    assert camera.parent.name == "Carrier"
    assert abs(lamp.data.spot_size-0.74) < 1e-5
    assert s.objects["Sky"].data.type == "SUN" and s.objects["Fill"].data.type == "POINT"
    rows = json.loads(Path("build/tests/crane-samples.json").read_text())
    for row in rows:
        s.frame_set(round(row["seconds"]*24))
        bpy.context.view_layer.update()
        target = project(s, camera, (0, 0, 0))
        direction = gltf(lamp.matrix_world.to_quaternion() @ Vector((0, 0, -1)))
        center = gltf(lamp.matrix_world.translation)
        diffs = [dist(row[k], p) for k, p in zip(("target", "direction", "center"), (target, direction, center))]
        print(path.name, "time", row["seconds"], "projection, direction, origin errors", diffs)
        assert max(diffs) < 2e-5, (row, target, direction, center)


if mode == "generate":
    generate()
else:
    for label, count in (("camera", 0), ("light", 1)):
        original = capture(root/f"{label}.glb", count)
        output = capture(root/f"{label}-out.glb", count)
        assert max(map(dist, original, output)) < 1e-4, (original, output)
    animated(Path("build/tests/crane.glb").resolve())
    animated(root/"crane-out.glb")
