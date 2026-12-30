# Wear masks on shared materials

The [camp enamel film](../examples/game/enamel.goose) gives two mugs
the same blue enamel and brass. A two-channel mask holds small chips
in red and larger worn patches in green. The left mug uses 70% of the
red channel. The right uses all of the green.

![Blue enamel mugs with different areas of exposed brass](enamel.png)

| Albedo | Roughness | Metalness |
| --- | --- | --- |
| ![Blue enamel and brass](enamel-albedo.png) | ![Lighter scuffed patches](enamel-roughness.png) | ![White areas of exposed metal](enamel-metallic.png) |

```sh
scripts/build examples/game/enamel.goose
build/enamel --allow-files . -- --at f0 --spp 128 --still build/enamel.png
for pass in albedo roughness metallic; do
  build/enamel --allow-files . -- --at f0 --spp 4 --pass "$pass" --still "build/enamel-$pass.png"
done
build/enamel --allow-files . -- --at f0 --set baked=1 --export build/enamel.glb
```

## Bind an instance

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var plate = Mesh {};
    panel(plate);
    let paint = add_material(s,Material { albedo:v(0.01,0.3,0.4),roughness:0.31 });
    let metal = add_material(s,Material { albedo:v(0.95,0.55,0.23),roughness:0.59,metallic:1 });
    let mask = pattern_texture(s,Pattern { kind:PatternKind.Noise,scale:v(9,8,7),seed:57 });
    instance(s,add_mesh(s,plate),Transform {},paint);
    assert(wear::bind(s,0,metal,wear::Mask { texture:mask,amount:0.7 }) == "");
    assert(wear::bake(s,0,256,256) == "");
    assert(save_scene(s,"build/worn.glb") == "");
}
```

`wear::bind` copies the current instance's paint binding and links the
exposed material by ID. Both source materials and images stay available
to other instances. Use two ordinary lit materials. One layer per
placement is supported. Reset a variant preview before assigning wear.
The live and baked copies retain the paint's display name. Bake a mixed
surface before using its material ID as a variant on another placement.

| Mask | Evaluation |
| --- | --- |
| No texture or vertex selection | Constant 1, so `amount` controls the mixture |
| Image texture | Repeat and bilinear filter at `uv_set` 0 or 1. Load masks with `load_texture(s,path,false)` |
| Procedural texture | Use the selected UVs or object-local position before translation, rotation and scaling |
| `vertex:true` | Requires [vertex paint](vertex_colors.md). Alpha is useful for masking without a visible RGB tint |

Select a `ScalarChannel` of Red, Green, Blue or Alpha. The default is Red.
A missing alpha channel is 1. Add `offset` to the input coordinates to
vary a shared pattern. For UV sampling only X and Y apply.

Clamp the channel to [0,1], optionally invert it with `invert:true`, then
multiply by `amount` in [0,1]. For linear albedo, perceptual roughness and
metalness separately, compute `paint + weight × (metal − paint)`.
Weights 0 and 1 return the source values directly. A weight of 0.5
between roughness 0.31 and 0.59 gives 0.45. Vertex tint multiplies the
result once. The paint controls alpha, coat, emission, normals, IOR,
occlusion and transmission throughout.

## Ship the result

Call `wear::bake` once for each mixed instance before export. The
[channel baker](channel_bake.md) samples the current pose, writes linear
roughness and metallic into green and blue, and exports albedo in sRGB.
Use a non-overlapping chart and sufficient resolution for the smallest
chip. Optional arguments after the size set padding in pixels and the
destination UV set. The glTF needs no custom shader.

`tests/wear_export.py` compares all three live and reimported passes at
192 × 108. The maximum measured absolute differences for the example
were 0.00403 in linear color, 0.00190 in roughness and 0.00182 in
metalness after 8-bit encoding.
