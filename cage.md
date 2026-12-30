# Editable polygons and edge loops

For formats with separate index streams or different units and axes,
use the [mesh conversion builder](mesh_convert.md).

Use a `cage::Model` as the editable source for a render mesh. A sleeve
needs a logical point at the UV seam even though the renderer needs both
U = 0 and U = 1 there. Keep one position and store the two values on
the corners of adjacent faces.

![A support loop at 24%, the same loop at 82%, and two cuffs bridged with a twist](cage.png)

[Render this comparison](../bench/cage.goose) to inspect the support
loop in orange. Only actual cage edges are drawn. The diagonal used for
a shaded quad never participates in edge selection.

## Cut a twelve-sided sleeve

```goose
import shot from "../src";

fn main() {
    var arm = cage::Model {};
    let sections = [cage::Section { v(0,0,0),0.38 },
                    cage::Section { v(0,1,0),0.49 },
                    cage::Section { v(0,2,0),0.43 }];
    assert(cage::tube(arm,sections,12) == "");
    var support = cage::Selection {};
    assert(cage::cut(arm,support,cage::Pair { 0,12 },0.24) == "");
    assert(arm.points.len == 48 && support.edges.len == 12);
    assert(cage::slide(arm,support,0.82) == "");

    var render_mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(render_mesh,map,arm) == "");
    assert(render_mesh.positions.len == 52);
    assert(save_mesh(render_mesh,"build/sleeve.glb") == "");

    var remap = cage::Remap {};
    assert(cage::dissolve(arm,support,remap) == "");
    assert(arm.points.len == 36 && arm.faces.len == 24);
}
```

`tube` appends one row of points per section in increasing Y. Point 0
and point 12 belong to adjacent rows. `select_ring` crosses each incident
quad to the opposite edge. The resulting 12 parallel rails follow the
direction of that first pair. `cut` adds one logical point on each rail
and returns a directed loop through the new points. Fractions run from
the first endpoint to the second and must lie strictly inside (0, 1).

`slide` evaluates an absolute fraction along the neighboring rails. For
a manually selected loop, zero is the side whose outgoing half-edge
follows the loop. Continuous corner data interpolates across the rails.
An existing split across the selected edges retains each side's data.

`dissolve` joins each pair of quads into one and refuses to erase a UV,
normal or material discontinuity across the loop. It compacts indices.
`remap.points` maps old IDs to new ones, with −1 for removed points.
`remap.faces` maps both old halves to their joined polygon. An isolated
cut followed by dissolve restores the original point IDs and face order.

## Bridge open cuffs

Build two separate tubes in one model and call `select_loop` on a
boundary edge of each. Supply both selections to
`cage::bridge(model,added,cuff_a,cuff_b,twist,material)` with
`var added: i64[>..] = []`. The open ends need closed, equally sized
boundary loops. The operation matches their winding and rotates the
second start by a signed number of edges. For the right sleeve above the
selected edges are (12, 13) and (24, 25), with a twist of two edges.

The new strip copies UVs, optional UV1 and normals from the adjacent
corners. Material defaults to the first cuff's slot. A twist can stretch
the parameterization when the cuff seams start in different places.
The new face indices appear in `added`. Existing face and point indices
stay stable. The operations validate a candidate before publishing it.
On failure they return a diagnostic string and leave the cage and
selection outputs unchanged.

## Author and inspect topology

Call `point` to append positions, `face` to append a list of
`Corner { vertex,uv,normal,uv1 }` entries, or `quad` for four point IDs.
Set `has_uv1` when authoring a second UV set. Each face owns a contiguous
range of corners and a material slot. Call `seal` after building or directly
editing the arrays. It constructs and validates the following tables.

| Field | Lookup |
| --- | --- |
| `heads[v]` | First outgoing corner, or −1 for an unused point |
| `half[c]` | Face, previous and next corner, edge, sibling at the same vertex and opposite twin (−1 on the boundary) |
| `edges[e]` | Endpoint IDs and the one or two incident corners |
| `areas[f]` | Oriented area vector summed over the polygon |
| `triangles` | Derived triangle indices into the original corner array |

Use `find` with an endpoint pair to resolve a current edge index. A
`Selection` stores directed pairs so rebuilding adjacency leaves unaffected
selections addressable. Boundary seeds follow the perimeter. Interior
loops stop at boundaries, non-quads and poles where the vertex degree
differs from four. Rings stop at non-quads and boundaries. A cut rejects
a non-quad that would need splitting. Sliding and dissolving require
both adjacent quad strips. Open strips can end at a boundary. Collapsed
faces, inconsistent winding, edges with more than two faces and disconnected
vertex fans fail validation. The cage assumes simple polygon boundaries
and does not test distant faces for self-intersection.

`from_obj` reads geometry from OBJ bytes, including independent and
negative position, UV and normal indices. It preserves polygon boundaries,
flips OBJ V into image space and assigns numeric slots to `usemtl` names
in order of appearance. Multiword material names keep their spaces.
Slot 0 is unassigned. OBJ groups, smoothing
directives and external material libraries are outside this geometry
reader. Explicit normals survive on the owning corners. Missing normals
use area-weighted smoothing, or polygon normals when the final
`triangulate` argument is true. The derived mesh splits at differences in
corner attributes. `RenderMap` links render vertices back to logical IDs
and triangles back to face IDs and material slots for later grouping.

Use [Catmull–Clark subdivision](subdivision.md) for a smooth preview
or final mesh with per-edge creases. The original points, polygons
and selections remain available for the next edit.
