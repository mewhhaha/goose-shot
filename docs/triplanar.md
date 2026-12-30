# Texture a rock without UVs

[Outcrop](../examples/game/outcrop.goose) uses the same four tileable
images on five rocks. Moss grows on the horizontal faces. A common
stone image covers the sides. The colored view shows the share of each
projection, with X in red, Y in green and Z in blue.

![Slate boulders with green moss and thin gold-colored veins](outcrop.png)
![The same five boulders with each projection colored by axis](outcrop-axes.png)

```sh
./goose-shot examples/game/outcrop.goose --at f0 --size 640x360 --spp 32 --bounces 2 --jobs 3 --denoise 0.45 --still build/outcrop.png
./goose-shot examples/game/outcrop.goose --at f0 --set axes=1 --pass albedo --size 640x360 --spp 8 --still build/axes.png
./goose-shot examples/game/outcrop.goose --at f0 --set baked=1 --export build/outcrop.glb
```

## Choosing the space and scale

`Material.projection` defaults to `triplanar::Space.UV`. This leaves the
ordinary texture coordinates and their selected UV sets in control.
In the other two modes the renderer projects the position onto YZ,
XZ and XY. All active maps on a material use the same three positions.

- **Object** keeps the pattern attached when the instance moves, rotates,
  changes scale or mirrors. The tile count is measured in local units.
- **World** keeps the same size and alignment across separate pieces
  of terrain. Moving a prop through the scene changes its pattern.

Set `tiles` to repeats per unit, followed by `offset` in tile units.
A value of 2 repeats the image every half unit. The shared material UV
transform applies afterward. Use `--set slide=0.25` in Outcrop and
compare the default to `--set world=1` to see the difference.

The weights are the absolute components of the smooth normal raised
to `sharpness`, then normalized to sum to 1. Values from 1 through 64
are supported. Increase sharpness to narrow the transition. The default
is 4. Supply `x_color`, `y_color` or `z_color` to override the base image
on either side of one axis. The other axes keep `Material.texture`.
Inspect the weights and position with `--pick X,Y --json`.

## Game atlas

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var stone = Mesh {};
    var info = rock::Info {};
    assert(rock::build(stone,info,rock::Profile { levels:2 }) == "");
    stone.uvs.clear();
    let tile,e = texture_linear(s,2,1,[v(0.18,0.12,0.09),v(0.39,0.31,0.29)]);
    assert(e == "");
    let cliff = Material { albedo:float3_1,texture:tile,projection:triplanar::Mapping {
        space:triplanar::Space.Object,tiles:3,sharpness:5 } };
    var charts = unwrap::Layout {};
    let pack = unwrap::Settings { width:512,height:512,density:52,angle:7,target:0 };
    assert(unwrap::pack(stone,charts,pack) == "");
    instance(s,add_mesh(s,stone),Transform {},cliff);
    assert(triplanar::bake(s,0,512,512,2) == "");
    assert(save_scene(s,"build/mapped-rock.glb") == "");
}
```

Skip the [UV packing](unwrap.md) and baking steps for a live render.
A game export needs the baked version. The baker freezes the projection
at the current transform on one instance. It transfers color, emission,
occlusion, metallic, roughness and normal maps together. It leaves the
other instances, vertex tint and source textures available. Pass a final
argument of 1 to bake onto a second chart. Low atlas density loses fine
detail. Leave enough gutter between islands for the chosen padding.

The normal sampler transports each signed axis to the shading normal
along the shortest arc before blending. A neutral normal preserves the
surface direction. Object-space mapping transforms normals with the
inverse transpose, including under nonuniform and negative scale.
The [channel baker](channel_bake.md) encodes the result in the new
tangent frame.

Use opaque lit materials. Bake a projection before adding cutouts,
wear layers, custom graphs, mapped coat or transmission, directional
grain or variants. The live path can read up to three samples per slot.
The baked path returns to regular UV sampling. Use a full `SamplePoint`
with its world normal and object index for programmatic inspection.
The UV-only sampling overload cannot determine a projection direction.
