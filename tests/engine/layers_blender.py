"""Blender 4.3 compositor half of the multilayer EXR round trip."""

from pathlib import Path
import sys

import bpy

args = sys.argv[sys.argv.index("--")+1:]
breakwater = args[:-2] == ["breakwater"]
source, directory = (Path(arg).resolve() for arg in args[-2:])
s = bpy.context.scene
s.render.engine = "CYCLES"
s.cycles.samples = 1
s.cycles.use_denoising = False
s.render.resolution_percentage = 100
s.render.resolution_x, s.render.resolution_y = (512, 288) if breakwater else (161, 113)
s.render.film_transparent = True
s.use_nodes = True
tree = s.node_tree
nodes = tree.nodes
nodes.clear()
link = tree.links.new
img = bpy.data.images.load(str(source))
image = nodes.new("CompositorNodeImage")
image.image = img
assert image.layer == "ViewLayer"
color = image.outputs["Combined"]


def select(layer, name):
    node = nodes.new("CompositorNodeCryptomatteV2")
    node.source = "IMAGE"
    node.image = img
    node.layer_name = f"ViewLayer.Crypto{layer}"
    assert node.has_layers and node.layer_name == f"ViewLayer.Crypto{layer}"
    node.matte_id = name
    assert name in node.entries.keys()
    link(color, node.inputs["Image"])
    return node.outputs["Matte"]


def mix(first, factor, second, operation):
    node = nodes.new("CompositorNodeMixRGB")
    node.blend_type = operation
    node.inputs[2].default_value = (*second, 1)
    link(factor, node.inputs[0])
    link(first, node.inputs[1])
    return node.outputs[0]


def math_node(value, operation, other, clamp=False):
    node = nodes.new("CompositorNodeMath")
    node.operation = operation
    node.use_clamp = clamp
    node.inputs[1].default_value = other
    link(value, node.inputs[0])
    return node.outputs[0]


def output(socket, name):
    node = nodes.new("CompositorNodeOutputFile")
    node.base_path = str(directory)
    node.file_slots[0].path = name
    node.format.file_format = "OPEN_EXR"
    node.format.color_mode = "RGBA"
    node.format.color_depth = "32"
    node.format.exr_codec = "NONE"
    link(socket, node.inputs[0])
    if breakwater or name in ("original", "tint", "fog"):
        preview = nodes.new("CompositorNodeOutputFile")
        preview.base_path = str(directory)
        preview.file_slots[0].path = name
        preview.format.file_format = "PNG"
        preview.format.color_mode = "RGBA"
        preview.format.color_depth = "8"
        link(socket, preview.inputs[0])


if breakwater:
    spray = select("Object", "Spray")
    buoy = select("Object", "Lifebuoy")
    canvas = select("Material", "Canvas")
    tint = mix(color, spray, (0.95, 0.30, 0.07), "ADD")
    distance = math_node(image.outputs["Depth"], "SUBTRACT", 3.2)
    density = math_node(distance, "MULTIPLY", 0.48, clamp=True)
    fog = mix(tint, density, (0.23, 0.44, 0.61), "MIX")
    for value, label in [(spray, "spray"), (buoy, "buoy"), (canvas, "canvas"), (density, "haze")]:
        output(value, label)
else:
    pear = select("Object", "Pear")
    ceramic = select("Material", "Ceramic")
    tint = mix(color, pear, (0.25, 1.0, 0.4), "MULTIPLY")
    distance = math_node(image.outputs["Depth"], "SUBTRACT", 4.1)
    density = math_node(distance, "MULTIPLY", 0.65, clamp=True)
    fog = mix(tint, density, (0.38, 0.48, 0.63), "MIX")
    output(pear, "rear")
    output(ceramic, "front")

for value, label in [(color, "original"), (tint, "tint"), (fog, "fog")]:
    output(value, label)
link(fog, nodes.new("CompositorNodeComposite").inputs[0])
bpy.ops.render.render()
