# Convert a mesh in an importer

Use `convert::Builder` to read separate position, normal, UV, color and
polygon streams. Keep the result as an [editable cage](cage.md) for
later loop edits. The same call produces a triangle mesh for rendering
and a map from triangles back to polygon and material IDs.

This example imports a left-handed Z-up triangle in centimetres. The
source stores V increasing upward. Its source normal points along
(0, −2, 1). The corresponding Goose normal points along (0, 1, −2).

```goose
import shot from "../src";

fn main() {
    var b = convert::Builder {};
    let space = convert::Space { up:convert::Axis.Z,left_handed:true,
                                 meters_per_unit:0.01,v_up:true };
    convert::begin(b,"wing.xyz",space);
    convert::point(b,v(10,20,30),1);
    convert::point(b,v(110,20,30),2);
    convert::point(b,v(10,70,130),3);
    convert::normal(b,v(0,-2,1),4);
    convert::uv(b,float2 { 0.15,0.80 },5);
    convert::uv(b,float2 { 0.80,0.65 },6);
    convert::uv(b,float2 { 0.30,0.10 },7);
    convert::polygon(b,[convert::Corner { 0,0,0 },
                        convert::Corner { 1,1,0 },
                        convert::Corner { 2,2,0 }],8);
    var cage_model = cage::Model {};
    var render_mesh = Mesh {};
    var map = cage::RenderMap {};
    if !convert::build(b,cage_model,render_mesh,map) { print(b.error); return; }
    print("Triangle sources ",map.vertices);
}
```

## Source records and indices

Call `begin` once per model with the source filename. It clears the
builder's previous streams. Its final argument is the number of material
slots, default one. Each append returns a zero-based index. Supply a
source line or record number for diagnostics. A polygon's last optional
argument is its material slot. All streams are validated at build time,
so a polygon may refer to a point supplied later.

`convert::Corner` stores the point index and optional UV, normal,
second UV and color indices, in that order. Both UV sets index the same coordinate
table. Use −1 to omit an optional attribute. Missing UVs get (0,0).
Missing normals use area-weighted neighboring faces, or a single face
normal when the last argument to `build` is true. Explicit normals win.
Pass linear RGBA values to `convert::color`. Missing colors default to
opaque white. A point renders once for each distinct combination of
UVs, normals and [vertex colors](vertex_colors.md).
Identical values at different source indices can share a render vertex.
Changing material alone preserves this sharing.

The output cage keeps each polygon, its material and all corner data.
`map.vertices` maps each rendered vertex to a point index. `map.faces`
and `map.materials` give the source polygon and material slot for each
triangle. Use these tables when splitting primitives for export.

## Coordinate conventions

Source position (x, y, z) maps to the following coordinates before
unit conversion. Handedness reflects the destination Z coordinate.

| Declared up | Right-handed | Left-handed |
| --- | --- | --- |
| X | (−y, x, z) | (−y, x, −z) |
| Y | (x, y, z) | (x, y, −z) |
| Z | (x, z, −y) | (x, z, y) |

`meters_per_unit` multiplies each axis. `linear` then applies an optional
column-major 3×3 basis or scale in Goose coordinates. `translation` is
added last in metres. The builder evaluates this transform in double
precision before storing float positions. Normals use the inverse
transpose of the linear transform and are renormalized. A negative
determinant reverses the polygon while preserving corner zero. Declare
`clockwise` for a source using clockwise front faces. It toggles the
reversal independently. Set `v_up` to convert both texture coordinate
streams with V = 1 − V.

## Failure behavior

The destination cage, render mesh and correspondence tables all keep
their previous values if validation fails. Inspect `b.error`, for example
`fold.tpl record 19 [UV] index out of range`. Record zero identifies
model-wide settings. The cage validation also rejects collapsed edges,
invalid winding and nonmanifold fans. A disconnected fan points to the
shared position record. A polygon error points to the source face.
This builder targets editable
manifold surfaces with optional boundaries. A triangle soup with
disconnected fans at one point needs separate logical points.

The [tests](../tests/mesh_convert.goose) compare the complete textured
64×64 triangle against a native mesh, check transformed normals under
two scales and a reflection, and exercise a pair of quads with a seam
on only one shared corner.
