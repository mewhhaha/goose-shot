# Bake procedural color into a texture

Use the [multi-channel baker](channel_bake.md) for emission, occlusion, roughness and metallic maps.

Call `bake_texture` after positioning an object and before `save_scene`. It
samples the procedural color on the mesh's UVs and binds a linear RGB image
to that instance. GLB and glTF export then embed the image as an sRGB PNG.

This program can live in `examples/`. It writes a sphere with its marble
veins fixed to the surface, even if another application moves the sphere.

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var ball = Mesh {};
    uv_sphere(ball, 1.0, 64, 32);
    let stone = pattern_texture(scene, Pattern {
        kind: PatternKind.Marble, seed: 17,
        a: v(0.75, 0.79, 0.74), b: v(0.02, 0.07, 0.05),
        scale: v(1.7, 1.7, 1.7)
    });
    instance(scene, add_mesh(scene, ball), at(v(0, 1, 0)),
             Material { albedo: float3_1, texture: stone, roughness: 0.29 });

    let map, err = bake_texture(scene, 0, 512, 256, 4);
    if err != "" { print(err); return; }
    let saved = save_scene(scene, "build/stone.glb");
    if saved != "" { print(saved); return; }
    print("Baked texture ", map, " into build/stone.glb");
}
```

## Choosing a chart and resolution

Select the layout with `material.uv_sets.base_color`. The default is zero.
Use [UV island packing](unwrap.md) to generate a second layout for world-space
maps while preserving overlapping UVs in the first.

`bake_texture(scene, instance_id, width, height, padding = 4)` takes an
index into `scene.instances`. It returns a texture index and an empty error
string on success. A failure returns `-1` and a diagnostic, leaving the
scene unchanged.

- Supply UVs in the unit square. Each covered texel gets one sample at its
  center. Use more pixels for fine grain or narrow islands. Zero-area UV
  triangles contribute no samples. A chart covering no centers is an error.
- World-space wood, marble and noise use the current instance transform.
  Give each surface a distinct area of the chart. The baker rejects overlaps
  detected at texel centers. A box with six identical UV charts can use a
  checker or a pattern with `use_uv: true`, since these depend only on UVs.
- Padding copies neighboring colors into empty texels in eight directions.
  It crosses the outer edges to match repeat sampling. Leave room between
  islands for the requested number of pixels. Unreached texels stay black.
  Use zero to inspect the original coverage.
- The image contains the map's contribution. The material keeps its
  `albedo` multiplier and all surface properties. Scale, rotation and offset
  are folded into the image and reset on the material. If another object
  or variant uses the material, the selected instance receives a copy
  with the same name. Reset a variant preview with `select_variant(scene, "")`
  before baking an overridden instance.
- All other texture slots use the same material UV transform as base
  color. If any of those maps are present, the bake
  accepts only the identity transform. Put UV scaling and offset on the
  procedural `Pattern` itself when other maps must stay aligned.

See [textures](textures.md) for procedural parameters and image size limits,
and [model interchange](interchange.md) for export details. The test
`tests/bake_texture.goose` generates `build/baked-checker.glb` and reads it
back to verify the material and texels.
