# Biome masks and ground materials

Build a shared atlas from the final [terrain field](terrain.md), then
extract overlapping tiles. Each atlas sample records elevation, slope in
degrees, downhill XZ aspect, moisture, distance to water, seeded noise and
planting exclusion. Paint overrides material weights. Planting exclusions
leave the ground color unchanged.

This valley exports two RGB8 weight maps per tile and a GLB with the
reference material baked into its color, roughness and normal textures.

```goose
import shot from "../src";

fn main() {
    var f = terrain::Field {};
    let g = terrain::Grid { 65,49,v(-8,0,-6),float2 { 0.25,0.25 } };
    let relief = terrain::Relief { seed: 56, amplitude: 0.3, wavelength: 1.8 };
    assert(terrain::build(f,g,relief) == "");
    var moisture: f32[>..] = [];
    var shore: f32[>..] = [];
    var exclusion: f32[>..] = [];
    for &h,i in f.heights {
        let x: f32 = (i%65)*0.25-8;
        let z: f32 = (i/65)*0.25-6;
        let d = abs(x);
        h = h*min(d*0.4,1.0) + 0.23*d - 0.125 + max(0.0,d-4.1-0.8*trig::sin(z))*0.84;
        moisture.push(clamp(1.0-0.32*d,0.0,1.0));
        shore.push(max(0.0,d-0.5));
        exclusion.push(if d < 0.8 { 1 } else { 0 });
    }
    let rules = [
        biome::Layer { name: "Snow", elevation: biome::Band { 3.9,100,0.65 } },
        biome::Layer { name: "Cliff", slope: biome::Band { 45,90,9 } },
        biome::Layer { name: "Gravel", moisture: biome::Band { 0.5,1,0.2 },
                       water: biome::Band { 0,0.55,0.55 } },
        biome::Layer { name: "Grass", aspect: float2 { 1,0 }, influence: 0.18,
                       strength: 0.92, variation: 0.42, vegetation: 0.85 },
        biome::Layer { name: "Dry soil", strength: 0, vegetation: 0.04 },
    ];
    let paint = [biome::Paint { 24*65+18,2,0.75 }];
    var atlas = biome::Atlas {};
    assert(biome::build(atlas,f,rules,moisture,shore,exclusion,paint,4,91,1.2) == "");
    var density: f32[>..] = [];
    assert(biome::density(density,atlas,3));
    let surfaces = [
        biome::Surface { v(0.92,0.97,1),0.49 },
        biome::Surface { v(0.21,0.17,0.13),0.85,v(0,0,1),1.25 },
        biome::Surface { v(0.44,0.34,0.23),0.62,v(0,0,1),1.9 },
        biome::Surface { v(0.15,0.39,0.063),0.82,v(0,0,1),0.35 },
        biome::Surface { v(0.39,0.25,0.12),0.94 },
    ];
    var s = Scene {};
    for x,i in [0,32] {
        let tile = biome::Tile { x,0,33,49 };
        assert(biome::save(atlas,tile,str("build/valley-",i)) == "");
        let baked,err = biome::material(s,atlas,tile,surfaces);
        assert(err == "");
        var mat = baked;
        var m = Mesh {};
        assert(terrain::tile(m,f,x,0,33,49) == "");
        assert(biome::local_uv(m,tile,mat));
        instance(s,add_mesh(s,m),Transform {},mat);
    }
    var water = Mesh {};
    plane(water,1.6,12);
    instance(s,add_mesh(s,water),Transform {},Material { albedo: v(0.025,0.24,0.4), roughness: 0.2 });
    s.suns.push(Sun { v(0.25,-1,0.22),3,v(3.9,3.8,3.5) });
    s.environment = v(0.4,0.46,0.52);
    assert(save_scene(s,"build/biome.glb") == "");
}
```

## Choosing layers

Use 1–16 distinct names. Each `Band` has an inclusive interval and a smooth
feather outside each end. The four bands multiply. A preferred aspect
biases coverage toward slopes facing that direction. Noise varies the
strength in world space with the configured seed and wavelength. A positive
variation favors high noise and a negative one favors low noise.

Layers claim a fraction of the remaining coverage in list order.
The fallback index receives everything left. In the example, the last
layer has strength zero and acts only as the fallback. Each stroke blends
the current weights toward one named layer by the supplied opacity. Later
strokes take precedence. An opaque stroke replaces the previous mixture.
For a paint raster, append a `Paint` for each nonzero sample.

Inspect `atlas.inputs[i]` and `atlas.weights[i * rules.len + layer]` at the
row-major terrain index. `biome::name(atlas, layer)` returns its name.
Omitted moisture defaults to dry, distance to far away and exclusion to zero.
[Runoff](erosion.md) can supply moisture after normalization. For a stream
use the positive part of [corridor](corridor.md) edge distance.

`biome::density` multiplies each weight by its vegetation coverage and
the complement of the exclusion mask. Choose a layer or use −1 for the
sum. Pass this map to [scatter](scatter.md). For world queries,
`biome::sample(atlas, xz, layer, plants)` bilinearly interpolates material
weights or planting density and returns a success flag.

## Importing weights

`biome::save` writes `prefix-0.png`, `prefix-1.png` and so on, then
`prefix.json`. Read the manifest's map list in RGB channel order. Null
channels are zero padding. Load the maps as **linear data**. Disable sRGB
decoding, lossy compression and automatic color adjustments. Divide each
byte by 255. Largest-remainder quantization distributes rounding error
across the entire layer set so all channel bytes at each pixel sum to 255.

The first texel is at minimum world X and Z. Columns increase along +X
and rows along +Z. Apply the manifest transform as
`uv = world_xz * uv_scale + uv_offset` to sample texel centres. Adjacent
tiles include the shared border. Clamp texture addressing at the edges.
Generate mips from the parent map before cutting tiles when a target
renderer filters past tile boundaries.

Far from the origin, a single-precision world transform can lose the
half-texel offset. The example uses `biome::local_uv` on a mesh containing
one terrain tile. It replaces that mesh's UVs with texel centres and
resets the material's UV transform. In an engine, use
`uv = (local_grid_index + 0.5) / size` for the same result.

The [reference material](../src/biome.goose) uses these same bytes to
blend linear albedo and roughness. It perturbs each tangent-space normal
with the shared noise gradient, mixes unit normals and normalizes again.
Normal and roughness maps stay linear. GLB encodes albedo in sRGB.
The [test](../tests/biome.goose) decodes both tiles, checks channel sums
and follows the centre ray of a moving camera across the seam.
