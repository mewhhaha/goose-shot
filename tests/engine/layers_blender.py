"""Blender 4.3 and 5 compositor half of the multilayer EXR round trip."""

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
# Blender 5 composites a node group with an output and shares math nodes with shaders.
modern = not hasattr(s, "node_tree")
if modern:
    tree = s.compositing_node_group = bpy.data.node_groups.new("Composite", "CompositorNodeTree")
    tree.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
else:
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
    if modern:
        node = nodes.new("ShaderNodeMix")
        node.data_type = "RGBA"
        node.blend_type = operation
        ends = {socket.identifier: socket for socket in (*node.inputs, *node.outputs)}
        ends["B_Color"].default_value = (*second, 1)
        link(factor, ends["Factor_Float"])
        link(first, ends["A_Color"])
        return ends["Result_Color"]
    node = nodes.new("CompositorNodeMixRGB")
    node.blend_type = operation
    node.inputs[2].default_value = (*second, 1)
    link(factor, node.inputs[0])
    link(first, node.inputs[1])
    return node.outputs[0]


def math_node(value, operation, other, clamp=False):
    node = nodes.new("ShaderNodeMath" if modern else "CompositorNodeMath")
    node.operation = operation
    node.use_clamp = clamp
    node.inputs[1].default_value = other
    link(value, node.inputs[0])
    return node.outputs[0]


def writer(name):
    node = nodes.new("CompositorNodeOutputFile")
    if modern:
        node.directory = str(directory)
        node.file_name = ""
        node.file_output_items.new("RGBA", name + "0001")  # Blender 4 appends the frame
        node.format.media_type = "IMAGE"
    else:
        node.base_path = str(directory)
        node.file_slots[0].path = name
    return node


def output(socket, name):
    node = writer(name)
    node.format.file_format = "OPEN_EXR"
    node.format.color_mode = "RGBA"
    node.format.color_depth = "32"
    node.format.exr_codec = "NONE"
    link(socket, node.inputs[0])
    if breakwater or name in ("original", "tint", "fog"):
        preview = writer(name)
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
link(fog, nodes.new("NodeGroupOutput" if modern else "CompositorNodeComposite").inputs[0])
bpy.ops.render.render()
