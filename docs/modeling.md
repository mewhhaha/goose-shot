# Modeling in Goose

A `Mesh` holds indexed triangles in a right-handed space with Y up. Builders
append geometry. Put several shapes in one mesh to move them together, or add
them separately for different materials. `add_mesh` stores a copy in the scene
and returns an ID you can instance many times.

Here's a turned vessel with two brass bands. The shallow return to the center
creates the inside of the vessel. The profile uses `(radius, height)` pairs.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var cup = Mesh {};
    let profile = [float2 { 0, 0 }, float2 { 0.47, 0 }, float2 { 0.55, 0.12 },
                   float2 { 0.73, 1.1 }, float2 { 0.70, 1.13 }, float2 { 0.65, 1.1 },
                   float2 { 0.48, 0.17 }, float2 { 0, 0.13 }];
    lathe_profile(cup, profile, 96, 50.0, true);
    instance(s, add_mesh(s, cup), Transform {}, Material {
        albedo: v(0.13, 0.34, 0.32), clearcoat: 0.5
    });

    var band = Mesh {};
    ring(band, 0.54, 0.58, 0.051, 0.006, 96);
    let strip = add_mesh(s, band);
    let brass = add_material(s, Material {
        albedo: v(0.85, 0.5, 0.14), metallic: 1.0, roughness: 0.17
    });
    instance(s, strip, at(v(0, 0.16, 0)), brass);
    instance(s, strip, at(v(0, 0.23, 0)), brass);
    point_light(s, v(-2.0, 3, 3), v(45, 40, 35));
}

fn main() { film(Film { title: "Turned vessel" }, draw); }
```

Passing a `Material` to `instance` creates a fresh material slot for that
placement. `add_material` stores a copy and returns a zero-based ID for the
current scene. Here both bands use that ID, so editing
`s.materials[brass].roughness` changes both. Recreate IDs after clearing
the scene or loading a replacement.

[Endgame](../examples/endgame.goose) uses slot 0 for all 32 light squares
and slot 1 for the dark ones. Try `--map 0=tile.png` to change the light
squares together. Slots 2 through 5 hold walnut, white marble, gold and the
backdrop. GLB export shares one mesh per combination of mesh and material
IDs, reusing geometry across different finishes.

All sizes are in scene units. The first and last columns of a closed UV chart
can refer to the same physical seam through distinct indices. The top of
a texture has V = 0. A vertex at index `i` carries `positions[i]`,
`normals[i]` and `uvs[i]`. Each `int3` in `faces` gives three zero-based
indices in counterclockwise order as seen from the front.

## Shape builders

All rows below take `m: Mesh&` first. Dimensions use `f32`, counts use `i64`.
Supply positive sizes and at least three radial sides.

| Call | Geometry |
| --- | --- |
| `panel(m)` | Unit XY square facing +Z |
| `plane(m, width, depth)` | Centered XZ rectangle facing +Y |
| `rectangle(m, center, u, v)` | Full edge vectors, normal along `cross(u, v)` |
| `cyclorama(m, width, front, back, radius, height)` | Floor at Y = 0 from Z = front, a curved cove, then a vertical wall at Z = back |
| `box(m, size)` | Centered box with full side lengths in a `float3` |
| `rounded_box(m, size, radius, segments)` | Same bounds with rounded edges and corners |
| `cylinder(m, radius, height, segments, cap)` | Centered Y cylinder with optional planar ends |
| `sphere(m, radius, subdivisions)` | UV sphere with 8 × 2ⁿ latitude bands and twice as many sides. Level 0 has 224 triangles, level 6 has 1,046,528 |
| `uv_sphere(m, radius, sides, bands)` | Explicit radial and latitude counts |
| `torus(m, major, minor, sides, bands)` | Centerline radius followed by tube radius |
| `ring(m, inner, outer, height, bevel, segments)` | Annulus with a rectangular section and rounded corners |
| `lathe(m, path, segments)` | Smooth Y revolution with uniform V steps per profile point |
| `lathe_profile(m, path, segments, crease_deg, arc_uv)` | Split normals where the turn exceeds the threshold in degrees. Enable `arc_uv` for uniform spacing by profile distance |

For an existing hard-surface mesh, [bevel individual edges](bevel.md) or
select by dihedral angle. This also handles triangulated panels.

Walk a lathe profile up the outside and down the inside. Repeat its first
point at the end to close a loop. A zero radius creates a fan at the axis.
For a cyclorama, leave room for both flat spans by choosing
`front > back + radius` and `height > radius`.

## Curves and surfaces

A sweep transports the circular section along its path. It distributes any
remaining rotation over the length of a closed loop. For a varying radius,
pass `SweepPoint { center, radius }` records instead of centers and omit the
separate radius argument.

```goose
var tube = Mesh {};
let knots = [v(-1.0, 0, 0), v(-0.2, 1, 0), v(0.4, 0.6, 0.4), v(1, 0, 0)];
let path = spline(knots, 12, false);
sweep(tube, path, 0.05, 16, true);
```

`spline(points, steps, closed)` samples a Catmull–Rom curve through the
specified controls. For a closed curve, give each control once. The result
ends with the first sample, so a sweep will close without caps. Avoid
instant reversals and keep the tube radius smaller than the local bend.

Use `loft(m, points, columns, LoftOptions {})` to connect supplied profiles.
Flatten rows into one `float3` array with `columns` points per row. Set
`closed_u: false` for an open sheet or `closed_v: true` to join the final row
back to the start. Give each closed dimension once, without the repeated
seam. The option `cap: true` closes planar convex ends with a triangle fan.
Arrange rows so that the tangent along each row crossed with the tangent
toward the next row points out.

## Editing

`subdivide(m, levels)` splits each triangle into four per pass, sharing edge
midpoints and preserving UV seams. Give a low-resolution shape more vertices
before bending it. `twist(m, radians_per_unit)` rotates it around Y according
to height and transforms the normals along with the surface.

```goose
var column = Mesh {};
rounded_box(column, v(0.5, 2, 0.5), 0.06, 3);
subdivide(column, 3);
twist(column, 1.1);
```

Use `recompute_normals(m)` after editing positions by hand. It averages
area-weighted face normals at each shared index. Split edges retain
independent shading.

To reduce a finished static mesh for a game, [build levels of detail](lod.md)
from triangle budgets or ratios. Level zero keeps the full source.

## Boolean sculpture

See [digital clay](clay.md) to start with a field and edit it locally with replayable brushes.
[Pinna](pinna.md) builds a sleeve from either clay or extruded polygons,
checks elbow flexion and bakes the textured game asset.

See [Estuary](../examples/estuary.goose) for a complete film. Its limestone
form has two through-holes, one threaded with a swept copper loop. The film
caches the stone mesh because the camera moves around a stationary subject.
Try `--set roughness=0.24` for a more polished surface.

A signed distance function is negative inside a solid. Subtract the center
from the query point to position a shape. This example blends a rounded box
and a sphere and drills a vertical hole.

```goose
var part = Mesh {};
let report = sdf::surface(part, -float3_1, float3_1, 96) { p =>
    let body = sdf::box(p, v(0.6, 0.4, 0.6), 0.1);
    let foot = sdf::sphere(p + v(0, 0.3, 0), 0.48);
    let bore = sdf::cylinder(p, 0.18, 1.0);
    sdf::smooth_subtract(sdf::smooth_union(body, foot, 0.16), bore, 0.08)
};
print(report.vertices, " vertices, ", report.triangles, " triangles");
```

- `sdf::sphere(p, radius)`, `sdf::box(p, half_extents, rounding)`,
  `sdf::cylinder(p, radius, half_height)`, `sdf::torus(p, major, minor)`
  and `sdf::capsule(p, start, end, radius)` return distances.
- `sdf::union(a, b)`, `sdf::intersect(a, b)` and `sdf::subtract(a, b)` combine
  two distances. The `smooth_union`, `smooth_intersect` and `smooth_subtract`
  variants take a third argument for blend width in scene units.
  `sdf::shell(distance, thickness)` builds a shell centered on the surface.
- `sdf::surface` uses surface nets. It samples eight-cell tiles near the
  surface, places one vertex per mixed-sign cell and joins them across
  sign-changing edges. Where two sheets pass through one cell, each gets
  its own vertex. Temporary storage uses two layers of cell indices
  and pairs of sample planes for active tiles. The returned report contains
  `tiles`, `active_tiles`, `samples`, `vertices` and `triangles`.
- For independent axis counts, replace `96` with
  `sdf::Grid { cells: int3 { 96, 64, 96 } }`. Leave a margin of empty cells
  around a closed object. The surface stops at the grid boundary. Features
  thinner than a cell can disappear or create ambiguous connections. Use
  several cells across the smallest detail. UVs are projected onto XY.
- The callback must return finite, repeatable values. By default, distances
  may change by at most one unit per unit of movement. This bound lets the
  mesher reject empty tiles. For faster-changing custom fields set
  `lipschitz` on the grid to a valid upper bound. Use `lipschitz: 0.0`
  to sample every tile when the bound is unknown.

## Extract and combine parts

Take one prop from an imported scene and build a mirrored pair. For a
sample input, run `./goose-shot orbit --at f12 --export model.glb`. The
first object is the hoop. Save this program in `films/pair.goose` and run
`./goose-shot films/pair.goose` to write the two hoops as one mesh.

```goose
import shot from "../src";

fn main() {
    var source = Scene {};
    let loaded = load_scene(source,"model.glb");
    if loaded.len > 0 { fail(loaded); }
    var part = Mesh {};
    let picked = extract_mesh(part,source,source.instances[0].mesh);
    if picked.len > 0 { fail(picked); }
    var pair = Mesh {};
    for side in [-1,1] {
        let pose = Transform { translation: v(side*1.1,0,0), scale: v(side,1,1) };
        let added = append_transformed(pair,part,pose);
        if added.len > 0 { fail(added); }
    }
    let saved = save_mesh(pair,"build/pair.glb");
    if saved.len > 0 { fail(saved); }
}
```

Pass `item.mesh` to get an independent local copy with zero-based face
indices. Pass `item` itself to bake its placement in world space. With
[`load_scene_at`](interchange.md#sample-a-transform-animation), both forms
include the sampled morph and skin deformation. Use `twist` or
[`rig::skin`](rigging.md) on the copy before adding it to the assembly.

Both functions return an empty string on success. A malformed source or
invalid transform leaves the destination unchanged. Copies keep UVs and
triangle order. Mirroring swaps the last two corners of each face. Normals
use the inverse transpose and normal maps derive their tangents from the
result. The combined mesh has one material per instance. Keep separate
instances to retain distinct finishes.

## Give a sheet thickness

`solidify(m, thickness, offset)` replaces a mesh with two skins and walls
around each open boundary. Use it after shaping a tube or sampling
[`sim::cloth`](simulation.md). The default offset of 0 centers the skins.
Set it to −1 to keep the original front, or +1 to keep the original back.
This bent tube keeps its outside diameter as the wall grows inward.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var tube = Mesh {};
    let path = spline([v(-0.8,0.31,0.62), v(-0.8,0.31,-0.21), v(-0.53,0.5,-0.82),
                       v(0.15,0.83,-0.95), v(0.78,1.1,-0.28), v(0.7,1.2,0.53)], 12, false);
    sweep(tube, path, 0.31, 48, false);
    let issue = solidify(tube, 0.085, -1.0);
    if issue.len > 0 { fail(issue); }
    var low = tube.positions[0].y;
    for p in tube.positions { low = min(low,p.y); }
    instance(s, add_mesh(s, tube), at(v(0,-low,0)), Material {
        albedo: v(0.81,0.28,0.07), metallic: 0.62, roughness: 0.27
    });
    var stage = Mesh {};
    cyclorama(stage, 24, 6, -6, 2, 8);
    instance(s, add_mesh(s, stage), Transform {}, Material { albedo: v(0.03,0.05,0.08) });
    let aim = v(0,0.63,0);
    area_light(s, v(-2,3,4), aim, v(0,1,0), 2, 3, v(150,132,110));
    area_light(s, v(2,3,-2), aim, v(0,1,0), 3, 1, v(85,115,175));
    s.camera = orbit(aim, 4.2, 0.25*f.time-0.25, 1.15, 30);
}

fn main() {
    film(Film { title: "Double bend", grade: Grade { denoise: 0.9, denoise_passes: 2 } }, draw);
}
```

Equal positions share an angle-weighted displacement, even at split normals
and UV seams. The skins retain their UVs. Each rim gets a strip with U along
the perimeter and V across the thickness. Supply a positive thickness, an
offset in [−1, 1] and consistent winding. An empty string signals success.
Degenerate faces and non-manifold vertices or edges return an error without
changing the mesh. Keep thickness small around folds and narrow gaps.
Distant parts of the surface can still intersect.
