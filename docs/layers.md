# Multilayer EXR and Cryptomatte

Change a prop's tint and add depth fog in a compositor from one Goose Shot exposure. Each pixel below comes from the same 16-sample EXR loaded into Blender 4.3. The blue block sits in front of the sphere.

| Original | Tint by object name | Add depth fog |
| --- | --- | --- |
| ![Orange sphere and blue block](layers-original.png) | ![Only the sphere turns ochre](layers-tint.png) | ![Fog softens the sphere behind the block](layers-fog.png) |

```sh
./goose-shot orbit --size 960x540 --layers all --still build/orbit.exr
./goose-shot orbit --layers beauty,depth,object --range 0:7 --stills build/plates
./goose-shot orbit --layers beauty,material --transparent --matte-pairs 2 --crop 32,30,192,108 --still build/detail.exr
```

Choose `all` or a comma-separated selection from the table. The film CLI sets the sequence format to EXR. Each frame uses one pose, one geometry setup and one set of primary visibility samples for beauty, normals, emission and IDs. With multiple samples, depth uses an additional center-ray raster step on the same geometry to match `--pass depth`. The output is raw scene data before grading. Use a scene without custom screen effects and leave `--pass`, `--resume`, shutter sampling, pipes and atlases off.

With `--preview` and an open aperture, every layer uses the same
balanced lens samples as preview beauty, even when beauty is omitted.
Standalone data passes use the ordinary aperture pattern. Leave
`--preview` off when comparing them to EXR layers.

[Breakwater](breakwater.md#composite-the-impact-in-blender) uses the same passes to warm airborne spray and add distant haze behind a moving game prop.

## Channel meanings

All channel names start with `ViewLayer.`. The file uses OpenEXR version 2, one part, uncompressed scanlines and float32 channels. The display window covers the whole camera frame. The data window retains the crop's upper-left pixel and inclusive lower-right pixel. Y increases downward in the file. All vectors use Goose Shot's right-handed world with +Y up.

| Selection | EXR pass | Value and background |
| --- | --- | --- |
| `beauty` | `Combined.RGBA` | Scene-linear RGB including HDR highlights. Misses see the environment and alpha is one. With `--transparent`, misses are black, RGB is premultiplied and A is hit coverage. |
| `depth` | `Depth.Z` | Positive distance along the camera axis in scene units at the pixel center, zero for a miss. |
| `normal` | `Normal.XYZ` | Signed world-space shading normal after mapping, averaged over samples with zero for misses. To compare with the standalone encoded pass, multiply that RGB by two and subtract hit coverage from each channel. Normalize the resulting vector before lighting. |
| `emission` | `Emit.RGB` | Scene-linear emitted radiance before lighting, zero on misses. |
| `object` | `CryptoObject00.rgba`, … | Object IDs and coverage, zero on misses. |
| `material` | `CryptoMaterial00.rgba`, … | Material IDs and coverage, zero on misses. |

Each matte pair holds two contributors. Red and blue carry converted IDs. Green and alpha carry their fractions of the total camera sample count. Ranks sort by decreasing coverage, then increasing unsigned ID bits. A masked hole exposes what is behind it. Glass selects the first visible surface. Secondary reflections and refractions contribute to beauty only.

The default three pairs hold up to six contributors of each kind per pixel. Choose one to eight pairs. If a pixel needs more room, rendering reports an error before writing. Increase the pair count or reduce spatial sampling. The uncompressed channels must fit in 512 MiB per frame. A full six-pass 1920×1080 frame at three pairs takes about 277 MiB on disk, plus metadata. The renderer also holds working buffers. Use a crop or fewer passes for larger images.

## Assign durable names

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,4), aim: float3_0 };
    var mesh = Mesh {};
    sphere(mesh,0.8,2);
    let finish = add_material(s,Material { emission: v(3,0.7,0.1) });
    assert(name_material(s,finish,"Glow") == "");
    instance(s,add_mesh(s,mesh),Transform {},finish);
    add_node(s,-1,Transform {},"Pear",0);

    var f = layers::Frame {};
    let cfg = Render { width: 320,height: 180,spp: 8,jobs: 2,transparent: true };
    assert(layers::render(f,s,cfg,layers::Passes {}) == "");
    let center = 90*320+160;
    assert(f.objects[center*f.object_ranks].x == layers::id("Pear"));
    assert(layers::save(f,"build/pear.exr") == "");
}
```

The nearest named scene node, including an ancestor of an unnamed primitive, supplies the object label. The active material's name supplies the material label. Identical names deliberately select a group. Distinct names that collide after ID conversion cause a render error. The embedded manifests map UTF-8 names to the raw eight-digit MurmurHash3_32 hex IDs. The stored float bits use the standard `uint32_to_float32` conversion.

For anonymous instances, Goose Shot derives a label from local positions, topology and transform. Anonymous materials use static surface parameters and map contents. These labels survive inserting unrelated instances. Pose changes, geometry edits and material changes can alter them. Identical anonymous surfaces can group together, including different custom shaders with the same base values. Assign explicit names for animated props and distinct procedural looks.

`layers::render` accepts an optional final `Window`. Its `Passes` selection takes precedence over `Render.pass`. Read the returned error string before using the frame. All arrays are row-major over the crop. An omitted plane has length zero. The first object rank at pixel `i` is `f.objects[i*f.object_ranks]`, a pair of ID and coverage. The corresponding material array uses `f.material_ranks`. The frame stores at most the available instances or materials and sample count per pixel. The writer zero-fills unused file ranks.

## Isolate a subject

For an object EXR, `--matte-paths` labels named instances by their
[escaped node paths](qa.md#follow-a-named-subject). Default mattes
continue to use the nearest name. With only `--layers object` or
`--layers material`, add `--matte-solo NAME` to rasterize just one
object or material group. Use a unique object name or path, or an exact
material name. The complete manifest stays available even if a subject
has no samples. Camera framing, visibility flags and alpha cutouts stay
in effect. The [visibility command](visibility.md) compares these two
exposures and identifies likely blockers.

```sh
./goose-shot game/wayfinder --draft --layers object --matte-paths --still build/full.exr
./goose-shot game/wayfinder --draft --layers object --matte-paths --matte-solo Enamel --still build/alone.exr
```

## Reproduce the Blender check

Run `python3 tests/engine/layers.py` with Blender 4.3 on PATH, or set `BLENDER` to the executable. It builds the Goose fixture, writes `build/tests/layers.exr` and runs the [compositor graph](../tests/engine/layers_blender.py). The original, tint and fog previews land beside the EXR.

In Blender, load that EXR in an Image node. Give a Cryptomatte node the same image, choose `ViewLayer.CryptoObject` and select `Pear`. Use the matte as the factor of a Multiply color mix on Combined. For fog, subtract 4.1 from Depth, multiply by 0.65 and clamp to 0…1. Use that result to mix the tinted image toward a pale blue. The test checks both name selections against every stored weight, including 66 pixels where both props contribute. It also checks that all 3,192 fully covered foreground pixels survive both operations unchanged.
