# Frosted and etched glass

![Sunset behind an etched window with a clear circular aperture and fine radial lines](solstice.png)

The sunset in [Solstice](../examples/game/solstice.goose) is a printed
panel behind a closed slab. A roughness mask keeps the center and the
fine rays clear. Both sides of the slab use the same planar coordinates
so the etched regions line up.

```sh
./goose-shot examples/game/solstice.goose --at f0 --spp 32 --denoise 0.8 --still build/solstice.png
./goose-shot examples/game/solstice.goose --at f0 --set ideal=1 --spp 32 --denoise 0.8 --still build/clear.png
./goose-shot examples/game/solstice.goose --at f0 --export build/solstice.glb
```

## Material controls

Set `Material.rough_transmission` to `true` for a closed dielectric
in air. Use outward winding, a nonzero `transmission`, `metallic:0`
and an `ior` above 1. Start with `albedo:float3_1` for colorless glass.
A tint applies once, at entry. Allow **at least three bounces** to see
a surface behind the two interfaces. Internal reflections need more.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var slab = Mesh {};
    box(slab,v(1.4,1,0.04));
    let glass = Material { albedo:float3_1,roughness:0.31,ior:1.48,
        transmission:1,rough_transmission:true };
    instance(s,add_mesh(s,slab),Transform {},glass);
    assert(save_scene(s,"build/glass.glb") == "");
}
```

The roughness factor multiplies the linear green channel of
`metallic_roughness_texture`. You can also [supply a grayscale
map](roughness.md). The sampled value sets both the width of the
reflected highlight and the spread of the transmitted directions.
A zero in the mask leaves the transmitted ray ideal. At nonzero
roughness the sampler uses the same GGX widths as reflection, including
the 0.02 roughness floor and optional [brushed direction](fibers.md).
Clearcoat has its own roughness. The red channel of
`transmission_texture` controls how much light can pass through.

Leave `rough_transmission` off to keep smooth refraction regardless of
the reflected highlight. Opaque and index-matched materials need no
extra sampling. The glass mode is stored in
`material.extras.gooseShotRoughTransmission` as version 1. A GLB or
glTF without this key retains ideal refraction in Goose. The standard
glTF transmission, IOR and metallic-roughness fields remain usable by
other engines. They choose their own refraction model.

## Sampling and checks

A visible GGX microfacet supplies the normal for Snell refraction.
The implementation accounts for Smith masking, the change in Schlick
transmission between the macro surface and sampled facet, and the
radiance change at entry and exit. Total internal reflection redirects
the transmissive share about that facet. This is single scattering at
each interface. Forward shadow rays remain opaque. Nested media, caustic
light transport and dispersion are outside this model.

[The grid test](../tests/frost.goose) measures the difference between
the mean bright and dark cells divided by their sum at 48 samples per
pixel. Contrast was 1.000 at roughness 0, 0.208 at 0.24, and 0.009 at
0.62. The test samples both sides of each boundary. It also checks
57,344 entry and exit samples across grazing angles, the expected
fraction of internally reflected rays at normal incidence and exact
zero-roughness and opaque controls. A white furnace check combines
reflected and transmitted energy at three grazing angles and four
indices of refraction. Both lobes use complementary Schlick weights
even below IOR 1.5.

The rough path samples an extra disk per transmitted ray. The number of
continuation rays stays the same, but strongly blurred or reflective
regions can need more samples for a clean image. On one worker of an
AMD EPYC 9V74, a 256×144, 12-sample, four-bounce Solstice PFM took
960 ms with rough transmission and 812 ms with ideal transmission.
These are medians of seven warmed renders per mode, alternating order
after a warmup. The gallery image uses 512 samples at 720×405 with
`--denoise 0.96`.
