"""Generate Breakwater's pier, dolly and lighting in Blender 4.3.2."""
import json
from math import cos, sin, tau
from pathlib import Path
import sys

import bpy
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Vector

destination = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
bpy.ops.wm.read_factory_settings(use_empty=True)
s = bpy.context.scene
s.name = "Breakwater"
s.render.fps = 24
s.frame_start = 0
s.frame_end = 48
s.render.resolution_x = 512
s.render.resolution_y = 288
s.render.resolution_percentage = 100


def xyz(x, y, z):
    # Author in the +Y-up shot space. Blender uses +Z up.
    return Vector((x, -z, y))


def material(name, color, roughness, metal=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    pbr = m.node_tree.nodes["Principled BSDF"].inputs
    pbr["Base Color"].default_value = (*color, 1)
    pbr["Metallic"].default_value = metal
    pbr["Roughness"].default_value = roughness
    return m


def finish(name, mat, radius):
    o = bpy.context.object
    o.name = name
    o.data.materials.append(mat)
    bevel = o.modifiers.new("Edge", "BEVEL")
    bevel.width = radius
    bevel.segments = 2
    bpy.ops.object.modifier_apply(modifier=bevel.name)


def board(name, p, size, mat):
    bpy.ops.mesh.primitive_cube_add(size=1, location=xyz(*p))
    bpy.context.object.dimensions = [abs(c) for c in xyz(*size)]
    bpy.ops.object.transform_apply(scale=True)
    finish(name, mat, 0.012)


prototypes = {}


def repeat(name, p):
    if name not in prototypes:
        return False
    o = prototypes[name].copy()
    o.location = xyz(*p)
    s.collection.objects.link(o)
    return True


def post(name, p, radius, height, mat):
    if repeat(name, p):
        return
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=radius, depth=height, location=xyz(*p))
    finish(name, mat, min(height/6, 0.013))
    prototypes[name] = bpy.context.object


hull = material("Pitch", (0.023, 0.047, 0.066), 0.52)
wood = material("Cedar", (0.32, 0.122, 0.038), 0.64)
worn = material("Ash", (0.47, 0.234, 0.11), 0.76)
paint = material("Ivory", (0.82, 0.77, 0.57), 0.46)
iron = material("Iron", (0.051, 0.075, 0.095), 0.36, 0.55)
board("Rail", (0, 0.156, -1.485), (8, 0.272, 0.765), hull)
for j in range(5):
    board("Plank", (0, 0.332, -1.173-0.155*j), (8, 0.08, 0.147), wood if j % 3 else worn)
for x in (-3.55, -1.58, 0.92, 3.08):
    post("Pile", (x, 0.065, -1.105), 0.138, 1.085, wood)
    post("Band", (x, 0.508, -1.105), 0.141, 0.093, paint)
    post("Cap", (x, 0.621, -1.105), 0.144, 0.057, iron)
    post("Collar", (x, 0.153, -1.105), 0.145, 0.133, iron)
    for h in range(3):
        coil = (x, 0.392+h*0.024, -1.105)
        if repeat("Lashing", coil):
            continue
        bpy.ops.mesh.primitive_torus_add(major_radius=0.151, minor_radius=0.013,
            major_segments=24, minor_segments=6, location=xyz(*coil))
        bpy.context.object.name = "Lashing"
        bpy.context.object.data.materials.append(worn)
        prototypes["Lashing"] = bpy.context.object
for i in range(-8, 9):
    post("Peg", (i*0.374, 0.373, -1.152), 0.016, 0.009, iron)


def prop(name, data):
    obj = bpy.data.objects.new(name, data)
    s.collection.objects.link(obj)
    return obj


def lamp(name, kind, energy, color):
    data = bpy.data.lights.new(name, kind)
    data.energy = energy
    data.color = color
    return prop(name, data)


def aim(obj, eye, target):
    obj.location = eye
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = (target-eye).to_track_quat("-Z", "Y")


s.camera = camera = prop("Dolly", bpy.data.cameras.new("River"))
camera.data.lens = 39
camera.data.clip_start = 0.05
camera.data.clip_end = 90
sun = lamp("Sunset", "SUN", 2.5, (1.0, 0.72, 0.475))
aim(sun, xyz(-2.9, 3.6, 1.45), xyz(0, 0, 0))
lamp("Bounce", "POINT", 105, (0.29, 0.71, 1)).location = xyz(1.7, 1.55, 1.03)
rim = lamp("Wake", "POINT", 116, (0.45, 0.87, 1))
for f, eye, target in [
    (0, (1.30, 2.38, 3.81), (-0.29, 0.91, 0)),
    (7, (1.125, 1.98, 3.35), (-0.14, 0.67, 0)),
    (12, (0.93, 1.49, 2.88), (0, 0.221, 0)),
    (18, (0.62, 1.29, 2.50), (0.099, 0.187, 0)),
    (31, (-0.08, 1.49, 2.07), (0.18, 0.098, 0)),
    (48, (-0.77, 1.87, 1.78), (0.234, 0.046, 0)),
]:
    s.frame_set(f)
    aim(camera, xyz(*eye), xyz(*target))
    camera.keyframe_insert("location")
    camera.keyframe_insert("rotation_quaternion")
    rim.location = xyz(-0.88*cos(tau*f/96), 1.26+0.19*sin(tau*f/96), -0.81)
    rim.keyframe_insert("location")
s.frame_set(0)
bpy.ops.export_scene.gltf(
    filepath=str(destination), export_format="GLB", export_apply=False,
    export_cameras=True, export_lights=True, export_animation_mode="SCENE",
    export_frame_range=True, export_anim_scene_split_object=False,
)

# Optional source measurements for the engine test, taken directly in
# Blender before reloading the file in another tool.
if len(sys.argv) > sys.argv.index("--")+2:
    rows = []
    for frame in range(s.frame_end+1):
        s.frame_set(frame)
        m = camera.matrix_world
        direction = m.to_quaternion() @ Vector((0, 0, -1))
        projected = world_to_camera_view(s, camera, Vector((0, 0, 0)))
        convert = lambda p: (p.x, p.z, -p.y)
        rows.append(dict(eye=convert(m.translation), direction=convert(direction),
                         wake=convert(rim.matrix_world.translation),
                         target=(projected.x, 1-projected.y, projected.z)))
    Path(sys.argv[-1]).write_text(json.dumps(rows))
