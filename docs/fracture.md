# Fracture a solid block

[Jade](../examples/jade.goose) opens a veined stone to reveal gold faces. A single set of 26 sites
defines the cuts. The camera moves around the block as a short burst of
[rigid-body motion](rigid.md) separates the pieces.

[![A jade block separating into gold-faced shards](gallery/jade.png)](../examples/jade.goose)

```sh
./goose-shot jade --lint
./goose-shot jade --at f46 --size 960x540 --spp 24 --bounces 2 --jobs 4 --still build/jade.png
./goose-shot movie jade build/jade.mp4 --spp 8 --bounces 2
```

## Design the cuts

`fracture::voronoi(dst, size, sites)` fills a `fracture::Block`. Supply full
box dimensions and a slice of `float3` locations relative to the center.
Each location owns the region closer to it than to any other site. Two
sites on opposite sides of the origin split the block in half when they
are equally far from the origin. Cluster sites near a point of impact to
get smaller fragments there. Spread them out elsewhere for larger pieces.

The function returns an empty string on success. A failure returns a
message and leaves the previous block intact.

- Use 1 to 128 distinct, finite sites inside the box or on its boundary.
- The longest dimension must be between `1e-6` and `1e6` scene units.
  The shortest dimension and the distance between any two sites must each
  be at least `1e-5` times the longest dimension.
- Clipping uses double precision. An extremely thin sliver can collapse
  when converted to a mesh. Move a site slightly if the function reports
  an unresolved edge.

Build the block once and keep it across frames. The site order defines the
piece order. `dst.pieces[i]` has the following fields.

| Field | Meaning |
| --- | --- |
| `center` | Center of mass at uniform density, in block coordinates |
| `volume` | Volume in cubic scene units. Multiply by density to get mass |
| `radius` | Distance from the center to the nearest supporting plane |

## Place and shade the pieces

`fracture::mesh(m, dst, i)` appends piece `i` to a `Mesh`, centered on its
own mass center. For the unbroken arrangement, instance each mesh with
`at(dst.pieces[i].center)`. With an animated rigid body, start it at the
block origin plus the piece center and apply `rigid::transform` directly.

Each complete piece has a closed convex surface. A shared cut uses the
same triangles with opposite winding on its two sides. Flat normals and
planar UVs use separate vertices along sharp edges. Points at those edges
coincide within a piece. When reassembling a block, allow for floating
point rounding after adding the individual translations.

The optional fourth argument selects `fracture::Surface.All`, `Outer` or
`Cut`. Separate the latter two into different meshes to apply different
materials with one pose. A buried shard has no outer surface. A single
uncut box has no cut surface. The function returns `false` without
appending geometry if the selection is empty or the index is invalid.
Exterior UVs remain aligned across cuts on the same wall. Jade uses
`use_uv: true` to keep the stone pattern attached during flight.

The default Jade film sets the time of separation and initial velocities
explicitly. Run `./goose-shot jade --set impact=1 --lint` for the same
stone with [breakable bonds and impact events](bonds.md). The
inscribed sphere is a convenient collision proxy for the rigid solver.
Corners can pass through one another or a floor before spheres touch.
The visible ring and stage in this example have no collision bodies.
