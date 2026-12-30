"""Optional Blender + Khronos check of both glTF lobes across two importers."""

from math import isclose, tau
import os
from pathlib import Path
from subprocess import run
import sys

ROOT = Path(__file__).resolve().parents[2]
FOLDER = ROOT / "build" / "fibers-blender"
CASES = ("brushed", "velvet", "combined")
BRUSH = "KHR_materials_anisotropy"
SHEEN = "KHR_materials_sheen"


def blender_fixtures():
    import bpy

    mat = bpy.data.materials.new(name="Finish")
    mat.use_nodes = True
    cube = bpy.data.objects["Cube"]
    cube.data.materials.clear()
    cube.data.materials.append(mat)
    pins = mat.node_tree.nodes.get("Principled BSDF").inputs
    for name in CASES:
        pins["Anisotropic"].default_value = 0.65 if name != "velvet" else 0
        pins["Anisotropic Rotation"].default_value = 0.2 if name != "velvet" else 0
        pins["Sheen Weight"].default_value = 0.5 if name != "brushed" else 0
        pins["Sheen Roughness"].default_value = 0.4
        bpy.ops.export_scene.gltf(
            filepath=str(FOLDER / f"{name}.glb"), export_format="GLB",
            export_cameras=True, export_lights=False, export_tangents=True,
        )


def blender_check():
    import bpy

    for name in CASES:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=str(FOLDER / f"{name}-out.glb"))
        cube, = [ob for ob in bpy.context.scene.objects if ob.type == "MESH"]
        mat = cube.data.materials[0]
        bsdf, = [node for node in mat.node_tree.nodes if node.type == "BSDF_PRINCIPLED"]
        a, t, w, r = [bsdf.inputs[key].default_value for key in
                      ("Anisotropic", "Anisotropic Rotation", "Sheen Weight", "Sheen Roughness")]
        print(f"{name} in Blender {bpy.app.version_string}: anisotropy {a:.4f}, "
              f"turns {t:.4f}, sheen {w:.4f}, roughness {r:.4f}")
        assert isclose(a, 0.65 if name != "velvet" else 0, abs_tol=1e-5)
        if a:
            assert isclose(t, 0.2, abs_tol=1e-5)
        assert bool(w) == (name != "brushed")
        if w:
            assert isclose(r, 0.4, abs_tol=1e-5)


def verify():
    sys.path.insert(0, str(ROOT / "tests"))
    from export_animation import unpack

    def execute(*args):
        run(args, cwd=ROOT, check=True)

    def blender(mode):
        execute(os.environ.get("BLENDER", "blender"), "-t", "2", "-b", "--factory-startup", "--python-exit-code",
                "1", "--python", __file__, "--", mode)

    FOLDER.mkdir(parents=True, exist_ok=True)
    blender("generate")
    program = FOLDER / "convert"
    execute("scripts/build", "examples/orbit.goose", program.relative_to(ROOT))
    outputs = []
    for name in CASES:
        src = FOLDER / f"{name}.glb"
        dst = FOLDER / f"{name}-out.glb"
        execute(program, "--allow-files", ".", "--allow-fork", "--", "--at", "f0",
                "--input", src.relative_to(ROOT), "--export", dst.relative_to(ROOT))
        before = unpack(src)[0]["materials"][0]["extensions"]
        doc, _ = unpack(dst)
        after = doc["materials"][0]["extensions"]
        assert (BRUSH in before) == (BRUSH in after) == (name != "velvet")
        assert (SHEEN in before) == (SHEEN in after) == (name != "brushed")
        if BRUSH in before:
            assert "TANGENT" in doc["meshes"][0]["primitives"][0]["attributes"]
            for ext in (before, after):
                assert isclose(ext[BRUSH]["anisotropyStrength"], 0.65, abs_tol=1e-5)
                assert isclose(ext[BRUSH]["anisotropyRotation"], tau * 0.2, abs_tol=1e-5)
        if SHEEN in before:
            assert before[SHEEN]["sheenColorFactor"] == after[SHEEN]["sheenColorFactor"]
            for ext in (before, after):
                assert isclose(ext[SHEEN]["sheenRoughnessFactor"], 0.4, abs_tol=1e-5)
        outputs.append(dst)
    execute("node", "tests/engine/validate.cjs", "2.0.0-dev.3.10", *outputs)
    blender("reload")


if __name__ == "__main__":
    if "--" in sys.argv:
        {"generate": blender_fixtures, "reload": blender_check}[sys.argv[-1]]()
    else:
        verify()
