# Vertex paint and masks

One white material covers the [paper kite](../examples/game/kite.goose).
The artist paints each fold independently. A fourth channel encodes how
freely the paper bends, from a stiff black center to white edges.

| Painted paper | Vertex alpha |
| --- | --- |
| ![Red, orange and teal folds on a diamond kite](kite.png) | ![Grayscale bend mask with a stiff center](kite-alpha.png) |

```sh
scripts/build examples/game/kite.goose
build/kite --allow-files . -- --at f0 --still build/kite.png --export build/kite.glb
build/kite --allow-files . -- --at f0 --input build/kite.glb --pass vertex-alpha --still build/bend.png
```

## Paint a mesh

Call `paint_vertex(mesh, index, float4 { r,g,b,a })` after adding the
vertex. Each channel is linear and lies in [0,1]. An invalid index or
value returns false and leaves the mesh unchanged. The first stroke
fills the other vertices with opaque white. Subsequent vertices default
to white, too. You can also supply `Mesh.colors` directly. Leave it
empty or supply one `float4` per position.

For a split seam, duplicate the shared corner or set
`cage::Model.has_colors` and supply per-corner `color`. Triangulation
splits a shared point wherever corner values disagree. Skinning and
geometric morphs leave the paint attached to its vertices.

## Use the channels

The renderer interpolates RGBA at the ray hit. Albedo multiplies the
linear RGB by the material's `albedo` and the decoded base-color
[texture](textures.md). Pick a pixel with `--pick X,Y --json` to compare
`vertex_rgba` with the combined `albedo` and `alpha`. An unpainted
triangle returns [1,1,1,1] for the vertex sample.

* For cutouts, enable `Material.alpha_mask`. The cutoff compares against
  vertex alpha times material alpha times texture alpha. Cutouts work on
  primary, shadow and reflected rays. For [gradual coverage](textures.md#blended-coverage),
  use `Material.alpha_blend` and increase the samples per pixel.
* For a custom mask, leave the material opaque. The shader can read
  `COLOR_0.a` directly. Use `--pass vertex-alpha` to inspect the raw
  channel on visible surfaces. The kite's bend mask is for inspection and
  engine use. Its authored tail motion uses time.
* In [glTF and GLB](interchange.md), float or normalized unsigned byte and
  short VEC3/VEC4 colors import as linear values. A missing fourth channel
  becomes 1. Export writes float VEC4 for painted primitives, adding
  16 bytes per vertex. Unpainted primitives omit the attribute. Extra
  color sets and animated color deltas are outside this workflow.
