# Terrain fields and seamless tiles

Generate a field once and take rectangular pieces from it. The field stores
one signed float32 world elevation per sample. A tile is an ordinary indexed
`Mesh`. It can share a material with neighboring tiles or travel in its own GLB.
For a surface that deforms underfoot, [press a boot into sand or snow](granular.md)
and use the resulting field with the same sampler and tile builder.

Save this program as `build/hills.goose` in a checkout after setup. Run
`scripts/build build/hills.goose` followed by `build/hills --allow-files . --`.
Preview the result with
`./goose-shot orbit --input build/hills.glb --fit --at f0 --still build/hills.png`.

```goose
import shot from "../src";

fn main() {
    var hills = terrain::Field {};
    let grid = terrain::Grid {
        columns: 65, rows: 65, origin: v(-16, 0, -16),
        spacing: float2 { 0.5, 0.5 }, uv_scale: 0.25
    };
    let shape = terrain::Relief { seed: 79, amplitude: 5, wavelength: 14 };
    print("Height bytes ", terrain::field_bytes(65,65),
          "  per-tile mesh bytes ", terrain::tile_bytes(33,33));
    let err = terrain::build(hills,grid,shape);
    if err != "" { fail(err); }
    var s = Scene {};
    let grass = add_material(s,Material { albedo: v(0.18,0.36,0.09) });
    for z in 2 {
        for x in 2 {
            var tile = Mesh {};
            let issue = terrain::tile(tile,hills,x*32,z*32,33,33);
            if issue != "" { fail(issue); }
            instance(s,add_mesh(s,tile),Transform {},grass);
        }
    }
    let at_center,ok = terrain::sample(hills,float2_0);
    assert(ok);
    print("Elevation ", at_center.height, "  slope in radians ", at_center.slope);
    let saved = save_scene(s,"build/hills.glb");
    if saved != "" { fail(saved); }
}
```

## Coordinates and terrain inputs

Column zero, row zero starts at `origin.xz`. Columns move along +X and rows
along +Z. Spacing is in scene units. The Y component of the origin offsets
all elevations. A flat field is the default. Set `Relief.amplitude` to add
up to that much displacement above or below the base. `wavelength` is the
first octave's lattice spacing. Each successive octave doubles the frequency
and halves the strength. Use 1 to 12 octaves and a `ridge` between 0 (rolling
hills) and 1 (sharp ridges). Noise coordinates are anchored in world space.

For measured terrain, use `terrain::build(field, grid, relief, samples, units)`.
Supply exactly one signed float32 per vertex, row by row. Set `units` to 0.01
for samples in centimetres in a metre-scale world. For a float heightmap,
[load a PFM](images.md#load-a-texture) with `load_hdr` and take the red component
of each pixel in order. Dimensions must match the grid. The elevation is
`origin.y + samples[i] * units + relief offset`. Pass `terrain::Relief {}` to
skip the procedural part. No tone mapping or byte conversion takes place.
`terrain::height_range(field)` returns the minimum, maximum and a success flag.

## Queries and tile borders

`terrain::sample(field, float2 { x,z })` returns a `Ground` record and a success
flag. Coordinates include both outside edges. Queries beyond the field fail.
Height uses the same triangle diagonal as the exported mesh. The normal is
interpolated from smooth vertex normals. Slope is the angle in radians between
that normal and vertical. Query in field space before applying instance transforms.

`terrain::tile(mesh, field, x, z, columns, rows)` appends to a mesh. The first
two indices locate the first sample, and both counts include the last sample.
Advance by 32 cells for a 33-vertex tile. UVs are world X and Z times `uv_scale`,
including negative coordinates. Differences cross tile borders through the
parent field. At the world's edge they are one-sided. When building separate
fields, provide an extra sample beyond each shared boundary and omit that
margin from the exported tiles.

Both size functions return zero for invalid dimensions. Each axis needs at
least two vertices. The optional final `max_bytes` argument to `build` and
`tile` limits the new data payload to 512 MiB by default. Allow additional
memory for existing inputs, allocator capacity and export buffers. If the
grid spacing would lose precision, move the field closer to the origin or
increase spacing. Errors return a diagnostic and preserve prior output.
