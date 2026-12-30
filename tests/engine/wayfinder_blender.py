"""Render three poses of Wayfinder in Blender Cycles, called by wayfinder.py."""
import json
from math import dist, pi
from pathlib import Path
import struct
import sys

import bpy

folder = Path(sys.argv[-1]).resolve()
bpy.ops.wm.read_factory_settings(use_empty=True)
s = bpy.context.scene
s.render.fps = 24
s.render.engine = "CYCLES"
s.cycles.samples = 12
s.cycles.use_denoising = False
s.cycles.max_bounces = 1
s.render.resolution_percentage = 100
s.render.resolution_x = s.render.resolution_y = 384
s.render.image_settings.file_format = "PNG"
s.render.image_settings.color_mode = "RGB"
s.render.image_settings.color_depth = "8"
s.render.dither_intensity = 0
s.view_settings.view_transform = "Standard"
bpy.ops.import_scene.gltf(filepath=str(folder / "rig.glb"), export_import_convert_lighting_mode="SPEC")
bpy.context.view_layer.update()
s.camera, = [o for o in s.objects if o.type == "CAMERA"]
lights = {o.data.type: o for o in s.objects if o.type == "LIGHT"}
assert set(lights) == {"POINT", "SUN"}
point = lights["POINT"]
assert abs(point.data.energy-6.5*4*pi) < 0.001
point.data.shadow_soft_size = 0
lights["SUN"].data.angle = 0
s.world = bpy.data.worlds.new("Sky")
s.world.use_nodes = True
s.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.021, 0.033, 0.055, 1)
face = s.objects["Enamel"]
assert len(face.data.polygons) == 960 and face.active_material.name == "Tide"
assert any(n.type == "NORMAL_MAP" and n.inputs["Color"].is_linked
           for n in face.active_material.node_tree.nodes)
assert s.objects["Rim"].active_material.name == "Brass"


def exported_sign():
    # Wayfinder has a single chart and one glTF tangent handedness.
    data = (folder / "rig.glb").read_bytes()
    size, = struct.unpack_from("<I", data, 12)
    model = json.loads(data[20:20+size])
    node, = [n for n in model["nodes"] if n.get("name") == "Enamel"]
    prim, = model["meshes"][node["mesh"]]["primitives"]
    a = model["accessors"][prim["attributes"]["TANGENT"]]
    v = model["bufferViews"][a["bufferView"]]
    assert a["type"] == "VEC4" and a["componentType"] == 5126
    offset = 28+size+v.get("byteOffset", 0)+a.get("byteOffset", 0)+12
    sign, = {struct.unpack_from("<f", data, offset+i*v.get("byteStride", 16))[0]
             for i in range(a["count"])}
    return sign


def adapt_bitangent():
    # Blender 4.3.2 flips V on import and recomputes tangent signs.
    # Only adjust this material when the bitangent really reversed.
    face.data.calc_tangents()
    local, = {loop.bitangent_sign for loop in face.data.loops}
    authored = exported_sign()
    print("Enamel tangent signs, exported", authored, "Blender", local)
    if local == authored:
        return
    assert local == -authored
    graph = face.active_material.node_tree
    normal, = [n for n in graph.nodes if n.type == "NORMAL_MAP"]
    image = normal.inputs["Color"].links[0].from_socket
    split = graph.nodes.new("ShaderNodeSeparateXYZ")
    join = graph.nodes.new("ShaderNodeCombineXYZ")
    flip = graph.nodes.new("ShaderNodeMath")
    flip.operation = "SUBTRACT"
    flip.inputs[0].default_value = 1
    graph.links.new(image, split.inputs[0])
    graph.links.new(split.outputs[0], join.inputs[0])
    graph.links.new(split.outputs[1], flip.inputs[1])
    graph.links.new(flip.outputs[0], join.inputs[1])
    graph.links.new(split.outputs[2], join.inputs[2])
    graph.links.new(join.outputs[0], normal.inputs["Color"])


def render(frame, label):
    s.frame_set(frame)
    bpy.context.view_layer.update()
    # glTF (+Y up) -> Blender (+Z up)
    assert dist(point.matrix_world.translation, (2.5*frame/24-1.25, -1.2, 0.395)) < 1e-5
    assert dist(s.camera.matrix_world.translation, (0.19, -2.175, 0.11)) < 1e-5
    s.render.filepath = str(folder / f"{label}-{frame}.png")
    bpy.ops.render.render(write_still=True)


for frame in (0, 12, 24):
    render(frame, "raw")
adapt_bitangent()
for frame in (0, 12, 24):
    render(frame, "cycles")
print("Wayfinder camera, moving lamp and Cycles frames passed")
