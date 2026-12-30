# Digital clay

![The cub at stroke five and the finished head seen from two angles](clay.png)

The [cub](../bench/clay_form.goose) starts as a sphere. One mirrored dab builds both cheeks. A pair of strokes adds and hollows the ears. A pull raises the nose, then a soft mask protects its tip while the sockets, smile and polish go in. The left head stops after the pull. The center and right show the same nine strokes. Recreate this image with `scripts/build bench/clay.goose && build/clay --allow-files . --allow-fork --`.

## Start a session

```goose
import shot from "../src";

fn main() {
    var s = clay::Session {};
    let grid = clay::Grid { voxel: 0.03125,feature: 0.075 };
    let p,ok = clay::plan(grid);
    assert(ok && !p.thin && p.bytes < 16000000);
    assert(clay::sphere(s,grid,float3_0,0.8) == "");

    let x = clay::Plane { v(1,0,0) };
    let cheeks = clay::Brush { tool: clay::Tool.Add,radius: 0.38,strength: 0.34,mirror: x };
    assert(clay::stroke(s,cheeks,[v(0.39,-0.17,0.69)]) == "");
    let drag = clay::Brush { tool: clay::Tool.Pull,radius: 0.24,strength: 0.94 };
    assert(clay::stroke(s,drag,[v(0,-0.06,0.77),v(0,-0.07,0.96)]) == "");
    assert(clay::save(s,"build/head.clay") == "");

    var head = Mesh {};
    let detail,err = clay::remesh(head,s);
    assert(err == "" && !detail.thin);
    var scene = Scene {};
    instance(scene,add_mesh(scene,head),Transform {},Material { albedo: v(0.622,0.245,0.141) });
    assert(save_scene(scene,"build/head.glb") == "");
}
```

All positions, radii, widths and plane offsets use scene units. The grid spans `lo` to `hi`, defaulting to a cube from −1.5 to 1.5. Set generous margins. Every sample on the outer boundary must remain strictly positive. A stroke that would cut through this margin rolls back, even if it has already stamped several times.

- Use `clay::field(s,grid) { q => sdf::torus(q,0.65,0.25) }` for a negative-inside scalar field. The callback runs once per grid sample. A signed distance in scene units gives predictable brush depths.
- Use `clay::from_mesh(s,mesh,grid)` for a closed solid. Exact coincident positions across UV splits are welded for validation. A nearest-triangle search uses double-precision projection and a weighted normal at shared corners and edges. Give all shells consistent orientation, reversing any cavity walls. Open or non-manifold inputs fail. Self-intersections and intersecting shells are unsupported. Voxelization takes geometry only.
- Read the current interpolated field with `clay::sample(s,q)`. Coordinates outside the volume clamp to the nearest boundary. The brush field retains a zero surface but its magnitude can depart from exact Euclidean distance after edits.

## Brush controls

Pass one or more points to `clay::stroke`. Each segment is resampled into equal intervals of at most `radius * spacing`. Strength is per stamp. Smaller spacing builds up more clay on a long path. Keep `spacing` in 0.01–1, strength above zero and at most one, and falloff between zero and one. Falloff controls the fraction of the radius occupied by a smooth feather. Zero gives a flat disk in cross section.

| Tool | Effect |
| --- | --- |
| Add, Carve | Decrease or increase the field by radius times effective strength |
| Pull | Advect by the path motion using trilinear interpolation. Supply at least two distinct points |
| Smooth | Blend toward the six-neighbor mean, sampling the pre-stamp field |
| Mask, Unmask | Raise protection toward the stamp weight or cap it at one minus that weight |

Masks live in the volume and affect later strokes. A value of one freezes the sample exactly. Set up to three perpendicular reflection planes with `mirror`, `mirror2` and `mirror3`. Plane normals are normalized and a positive offset moves the plane along its unit normal. Overlapping copies stamp once. The closest copy wins, averaging tied pull vectors on the seam.

## Revisions and memory

`clay::undo(s)` and `clay::redo(s)` walk a sparse per-dab change log. Both return false at the corresponding end of history. A successful new stroke after undo discards the redo branch. `clay::checkpoint(mark,s)` fills a `clay::Checkpoint` with the current field, mask, cursor and command prefix signature. `clay::restore(s,mark)` returns false if the base or an earlier command has changed. Treat session arrays and checkpoints as read-only.

`clay::replace(s,0,brush,path)` rebuilds from the sampled base, replaying later commands including the redo branch, and keeps the original cursor. A failed edit leaves the previous session intact. `clay::save` writes a versioned little-endian project with a checksum, sampled base, brush parameters, original paths and cursor. `clay::load(s,path)` replays the commands and rebuilds the deltas. Remesh again after editing to refresh any exported geometry.

`plan` rounds cell counts up to fit both bounds, with 2–2048 cells per axis. The result gives actual per-axis steps, sample count, and `bytes` for the base field, live field and mask at 12 bytes per sample. The default 256 MiB session budget also charges 160 bytes per stroke, 12 per path point and 16 per changed sample per stamp. Override with `max_bytes` on initialization, loading or resampling. A stroke visits only its mirrored bounding boxes. Inspect `visited`, `changes` and `dabs` on each stroke. The limit is 65,536 path points, 65,536 intervals and 100 million box visits per stroke.

These are data budgets. Allocator capacity, input files, temporary arrays, staging sessions, mesh extraction, BVH construction and any checkpoints are additional. Each checkpoint stores 8 bytes per sample. The surface-net index buffer uses `plane_bytes`.

## Resolution

- Set `Grid.feature` to the narrowest detail you want to keep. `Plan.thin` warns when that detail spans fewer than two steps along the coarsest axis. Remeshing also considers the smallest active modeling brush diameter. This is a sampling warning. A tight gap or shallow ridge can disappear even when the flag is clear.
- `clay::remesh(mesh,s,voxel)` reconstructs the common zero surface. Overlapping additions join automatically. Zero or omitted voxel size uses the current samples directly. A different size samples the live field without changing history. Triangle connectivity, outward winding across shared edges and closed boundary are checked before replacing the output. Empty or ambiguous cells that give an invalid surface call for a smaller step or local smoothing. The generated planar UVs are for preview. Author the final topology and maps after sculpting.
- `clay::resample(dst,s,voxel)` interpolates the base onto a new grid and replays all strokes for further editing. If the sample counts stay the same, it copies the original samples exactly. A new resolution changes the smoothing neighborhood. A finer grid can sharpen replayed brush detail, but cannot recover features missing from the original sampled base.
- At very large coordinates, adjacent samples can round to the same point. `plan` rejects these grids. Move the sculpt closer to the origin or choose a larger voxel.
