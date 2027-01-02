# Standalone roughness and smoothness

A grayscale roughness map should change the width of a metal highlight
without turning the metal into paint. Use `--map 1.roughness=finish.png`
for a linear grayscale image, or pick a channel explicitly. The material
ID is zero-based.

| Source | CLI slot | Multiplier for `Material.roughness` |
| --- | --- | --- |
| Grayscale roughness | `1.roughness` | Red |
| Green channel | `1.roughness-g` | Green |
| Grayscale smoothness | `1.smoothness` | 1 − red |
| Smoothness in alpha | `1.smoothness-a` | 1 − alpha |

Use `-r`, `-g`, `-b` or `-a` with either slot. Missing alpha is 1.
Choose a single scalar override per material. The CLI decodes these
images as linear data. When loading an image from Goose, pass `false`
to `load_texture`, `texture_rgb` or `texture_rgba` for the same convention.

```sh
mkdir -p build
printf 'P6\n1 1\n255\n\000\200\377' > build/finish.ppm
./goose-shot orbit --size 97x65 --at f0 --pick 48,32 --json --map 1.roughness-g=build/finish.ppm
./goose-shot orbit --at f0 --pass roughness --still build/rough.png --map 1.smoothness-g=build/finish.ppm
```

Orbit's orange sphere has roughness 0.4. Green byte 128 gives
0.4 × 128/255 = 0.200784. Inverting it gives 0.4 × 127/255 = 0.199216.

## Pack a metal surface

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    let id = add_material(s,Material { roughness:0.8,metallic:0.95 });
    let image,issue = texture_rgb(s,3,1,[0,0,0, 128,128,128, 255,255,255],false);
    assert(issue == "");
    assert(roughness_map(s,id,image,ScalarChannel.Red,false) == "");
    let sample = sample_material(s,s.materials[id],float2 { 0.5,0.5 },float3_0);
    assert(abs(sample.roughness-0.8*128/255) < 0.000001 && sample.metallic == 0.95);
}
```

`roughness_map` builds an ordinary [metallic-roughness map](interchange.md#material-textures).
The last argument selects smoothness conversion. Only green is replaced.
An existing packed input supplies red and blue, even when both files
are set in either order on the command line. Without one, red and blue
are 1. The factor, metalness, occlusion, clearcoat maps, UV set and
texture transform are unchanged. The packed image keeps its sampler,
including clamp and mirror choices. If there was no packed image, the
scalar input supplies its sampler. Materials that shared the old image
keep it. All instances sharing the edited material see its new map.

The packer combines matching dimensions, broadcasting any axis of length
one. Other sizes return a diagnostic before changing the binding. Bake
procedural packed textures into images first. File inputs are packed
once per invocation. A film that generates the underlying metallic map
per frame gets a fresh combination for that frame. Both paths use the
same sampler and export the same linear green and blue channels in glTF.
