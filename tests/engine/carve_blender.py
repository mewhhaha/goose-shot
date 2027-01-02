"""Follow the imported material links and compare the unmodified normal pixels."""

from pathlib import Path
import sys

import bpy
import numpy as np


def source(node, socket):
    link, = node.inputs[socket].links
    return link.from_node


folder = Path(sys.argv[-1])
bpy.ops.wm.read_factory_settings(use_empty=True)
assert bpy.ops.import_scene.gltf(filepath=str(folder / "applied.glb")) == {"FINISHED"}
mesh, = (o for o in bpy.context.scene.objects if o.type == "MESH")
# Blender derives its own tangents from the UVs after flipping V.
# Check that the normal PNG means the same thing on every UV island.
mesh.data.calc_tangents()
assert {loop.bitangent_sign for loop in mesh.data.loops} == {1}
shader, = (n for n in mesh.active_material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
normal = source(shader, "Normal")
assert normal.type == "NORMAL_MAP" and normal.space == "TANGENT"
assert normal.inputs["Strength"].default_value == 1
image = source(normal, "Color").image
assert image.colorspace_settings.name == "Non-Color" and list(image.size) == [1024, 1024]
pixels = np.empty((1024, 1024, 4), dtype=np.float32)
image.pixels.foreach_get(pixels.ravel())
reference = np.fromfile(folder / "normals.rgb", dtype=np.uint8).reshape((1024, 1024, 3))
np.testing.assert_allclose(pixels[::-1, :, :3] * 255, reference, atol=1e-4)
print("Carve Blender passed")
