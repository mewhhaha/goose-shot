"""Check the skinned Footfall Coat at every imported key and optional subframes.

blender -b --factory-startup --python-exit-code 1 \
    --python tests/engine/footfall_coat.py -- --substeps 2 build/dog-run.glb
"""
import argparse
import json
from math import floor, isfinite
from pathlib import Path
import sys

import bmesh
import bpy
from mathutils.bvhtree import BVHTree
import numpy as np  # bundled with Blender


def bind_triangles(mesh):
    if not mesh.polygons:
        raise ValueError("empty Coat bind mesh")
    bm = bmesh.new()
    try:
        bm.from_mesh(mesh)
        for f in bm.faces:
            area = f.calc_area()
            if len(f.verts) != 3 or not isfinite(area) or area <= 0:
                raise ValueError(f"invalid Coat bind triangle {f.index}")
        for e in bm.edges:
            if not e.is_manifold or not e.is_contiguous:
                raise ValueError(f"non-manifold or inconsistently wound Coat bind edge {e.index}")
        # A pinch where two shells meet at one vertex can pass the edge test.
        for v in bm.verts:
            if not v.is_manifold or not v.link_faces:
                raise ValueError(f"non-manifold Coat bind vertex {v.index}")
        pending = [next(iter(bm.verts))]
        seen = set()
        while pending:
            v = pending.pop()
            if v not in seen:
                seen.add(v)
                pending.extend(e.other_vert(v) for e in v.link_edges)
        if len(seen) != len(bm.verts):
            raise ValueError("disconnected Coat bind mesh")
    finally:
        bm.free()
    return [tuple(f.vertices) for f in mesh.polygons]


def check_pose(xyz, triangles, frame):
    if not np.isfinite(xyz).all():
        raise ValueError(f"non-finite Coat coordinates at frame {frame:.7g}")
    tree = BVHTree.FromPolygons(xyz.tolist(), triangles, all_triangles=True)
    # A shared edge or just a shared vertex makes the pair adjacent.
    # Sort each hit so BVH traversal order never changes the reported pair.
    pair = min(((min(a, b), max(a, b)) for a, b in tree.overlap(tree)
                if set(triangles[a]).isdisjoint(triangles[b])), default=None)
    if pair:
        raise ValueError(f"frame {frame:.7g} ({frame / 60:.7g} s) "
                         f"nonadjacent Coat triangles {pair[0]} and {pair[1]} intersect")


def fcurves(animation):
    """Blender 4.4 moved curves into slotted actions. Blender 5 dropped the old list."""
    action = animation.action
    if hasattr(action, "fcurves"):
        return action.fcurves
    return [c for layer in action.layers for strip in layer.strips
            for bag in strip.channelbags if bag.slot_handle == animation.action_slot_handle
            for c in bag.fcurves]


def samples(keys, substeps):
    for start, end in zip(keys, keys[1:]):
        for i in range(substeps):
            yield start + (end - start) * i / substeps
    yield keys[-1]


def check(path, substeps):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 60
    scene.render.fps_base = 1
    if not path.is_file():
        raise ValueError("clip does not exist")
    # glTF stores one vertex per UV island. Rejoin coincident corners
    # with matching normals and weights before checking skin continuity.
    if bpy.ops.import_scene.gltf(filepath=str(path.resolve()), merge_vertices=True) != {"FINISHED"}:
        raise ValueError("could not import clip")
    coat = scene.objects.get("Coat")
    if not coat or coat.type != "MESH":
        raise ValueError("expected a mesh named Coat")
    rigs = [m.object for m in coat.modifiers if m.type == "ARMATURE" and m.object]
    if len(rigs) != 1 or not coat.vertex_groups:
        raise ValueError("expected Coat to be skinned by one armature")
    animation = rigs[0].animation_data
    if not animation or not animation.action:
        raise ValueError("expected an animated Coat armature")
    keys = sorted({p.co.x for c in fcurves(animation) for p in c.keyframe_points})
    if len(keys) < 2:
        raise ValueError("expected at least two armature keys")

    triangles = bind_triangles(coat.data)
    deps = bpy.context.evaluated_depsgraph_get()
    xyz = np.empty((len(coat.data.vertices), 3), dtype=np.float32)
    for frame in samples(keys, substeps):
        scene.frame_set(floor(frame), subframe=frame - floor(frame))
        posed = coat.evaluated_get(deps)
        # Work in mesh space to avoid losing precision to root travel.
        posed.data.vertices.foreach_get("co", xyz.ravel())
        check_pose(xyz, triangles, frame)
    return dict(file=path.name, vertices=len(xyz), triangles=len(triangles),
                keys=len(keys), substeps=substeps, poses=(len(keys) - 1) * substeps + 1,
                intersections=0)


def self_test():
    """Deform one corner of a watertight cube through the opposite face."""
    from unittest import TestCase

    def bind(vertices, faces):
        mesh = bpy.data.meshes.new("Control")
        try:
            mesh.from_pydata(vertices, [], faces)
            return bind_triangles(mesh)
        finally:
            bpy.data.meshes.remove(mesh)

    vertices = [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1),
                (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)]
    faces = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4),
             (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)]
    test = TestCase()
    with test.assertRaisesRegex(ValueError, "non-manifold"):
        bind(vertices, faces[:-1])
    with test.assertRaisesRegex(ValueError, "non-manifold Coat bind vertex"):
        bind(vertices + [(-2 - x, -2 - y, -2 - z) for x, y, z in vertices[1:]],
             faces + [tuple(i + 7 if i else 0 for i in f) for f in faces])
    with test.assertRaisesRegex(ValueError, "disconnected"):
        bind(vertices + [(x + 4, y, z) for x, y, z in vertices],
             faces + [tuple(i + 8 for i in f) for f in faces])

    triangles = bind(vertices, faces)
    xyz = np.array(vertices, dtype=np.float32)
    check_pose(xyz, triangles, 0)
    test.assertEqual(list(samples([0, 0.125, 0.25], 2)), [0, 0.0625, 0.125, 0.1875, 0.25])
    xyz[6] = (0.1, 0.2, -2)
    with test.assertRaisesRegex(ValueError, r"frame 0\.5 .*triangles 0 and 2 intersect"):
        check_pose(xyz, triangles, 0.5)
    print("Footfall coat controls passed", flush=True)


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Run in a fresh background Blender process")
    parser = argparse.ArgumentParser(prog=Path(__file__).name, description=__doc__)
    parser.add_argument("--substeps", type=int, default=1, help="intervals per armature key pair")
    parser.add_argument("--self-test", action="store_true", help="run small synthetic controls")
    parser.add_argument("paths", type=Path, nargs="*")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    if args.substeps < 1:
        parser.error("--substeps must be positive")
    if not args.paths and not args.self_test:
        parser.error("provide a Footfall GLB or --self-test")
    if args.self_test:
        self_test()
    for path in args.paths:
        try:
            print("Footfall coat", json.dumps(check(path, args.substeps)), flush=True)
        except (OSError, RuntimeError, ValueError) as exc:
            sys.exit(f"{path}: {exc}")
