"""Check world-space skinned positions and material data after Blender import."""

import json
from pathlib import Path
import sys

import bpy
import numpy as np  # bundled with Blender


def check_material(mesh, painted):
    shader, = (n for n in mesh.active_material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    color = shader.inputs["Base Color"]
    if not painted:
        assert not color.is_linked
        np.testing.assert_allclose(color.default_value, [*ref["clay"], 1], atol=1e-6)
        return
    link, = color.links
    assert link.from_node.type == "TEX_IMAGE"
    image = link.from_node.image
    w, h = image.size
    assert [w, h] == [ref["width"], ref["height"]] and image.colorspace_settings.name == "sRGB"
    rgba = np.empty((h, w, 4), dtype=np.float32)
    image.pixels.foreach_get(rgba.ravel())
    # Blender's image and UV origins are both at the bottom left.
    rgb = np.rint(rgba[::-1, :, :3] * 255).astype(np.uint8)
    assert rgb.tobytes() == (folder / "texture.rgb").read_bytes()
    corners = np.empty(len(mesh.data.loops), dtype=np.int32)
    mesh.data.loops.foreach_get("vertex_index", corners)
    uv = np.empty((len(corners), 2), dtype=np.float32)
    mesh.data.uv_layers.active.data.foreach_get("uv", uv.ravel())
    uv[:, 1] = 1 - uv[:, 1]
    expected = np.fromfile(folder / "uv.f32", "<f4").reshape(-1, 2)
    np.testing.assert_allclose(uv, expected[corners], atol=1e-6)


def check(name):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 48
    scene.render.fps_base = 1
    if bpy.ops.import_scene.gltf(filepath=str(folder / name)) != {"FINISHED"}:
        raise ValueError(f"Could not import {name}")
    mesh = scene.objects["Silhouette"]
    rig = mesh.find_armature()
    assert {b.name: b.parent.name if b.parent else "" for b in rig.data.bones} == ref["parents"]
    np.testing.assert_allclose(rig.animation_data.action.frame_range, [0, ref["times"][-1]*48], atol=1e-4)
    assert len(mesh.data.polygons) == ref["triangles"]
    check_material(mesh, name == "painted.glb")

    xyz = np.empty((ref["vertices"], 3), dtype=np.float32)

    def vertices(obj):
        obj.data.vertices.foreach_get("co", xyz.ravel())
        matrix = np.array(obj.matrix_world)
        world = xyz @ matrix[:3, :3].T + matrix[:3, 3]
        return world[:, [0, 2, 1]] * [1, 1, -1]  # Blender Z-up to glTF Y-up

    bind = np.fromfile(folder / "bind.f32", "<f4").reshape(-1, 3)
    np.testing.assert_allclose(vertices(mesh), bind, atol=1e-6)
    poses = np.fromfile(folder / "poses.f32", "<f4").reshape(len(ref["times"]), *xyz.shape)
    deps = bpy.context.evaluated_depsgraph_get()
    errors = []
    for time, expected in zip(ref["times"], poses):
        frame = time * scene.render.fps
        scene.frame_set(int(frame), subframe=frame - int(frame))
        actual = vertices(mesh.evaluated_get(deps))
        errors.append(np.linalg.norm(actual - expected, axis=1).max())
    key, peak = np.max(errors[::4]), np.max(errors)
    print(f"Trace Blender {name} peak distance at keys {key:.9f} m, all samples {peak:.9f} m")
    assert peak < .00001


folder = Path(sys.argv[sys.argv.index("--") + 1])
ref = json.loads((folder / "preview.json").read_text())
for asset in ("clay.glb", "painted.glb"):
    check(asset)
print("Trace Blender passed")
