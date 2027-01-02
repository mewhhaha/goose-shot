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

## Baking into an offline editor's atlas

[The portable module](site/goose-bake.mjs) exposes the colour extension
used by Trace in browsers and Node. It takes the editor's existing charts
in pixel coordinates. It never loads an image or chooses a colour space.

![From left to right, the covered texels, padded colours and a second channel](gallery/portable-bake.png)

The green and orange rectangles overlap. Each chart reserves one side of
the diagonal for its colours and a second plane. The dark gap left by
the triangles is gone after padding. Rebuild with
`node tests/portable_bake.mjs` and inspect `build/portable-bake.png`.

```js
import {rasterUV, padTexels} from './docs/site/goose-bake.mjs'

const width = 64, height = 32
const queue = new Uint32Array(width * height)
const mask = new Uint8Array(queue.length)
const roughness = new Float32Array(queue.length)
let count = 0
const cost = rasterUV([4, 4, 48, 4, 32, 24], width, height, (x, y, a, b, c) => {
  const i = y * width + x
  if (!mask[i]) queue[count++] = i
  mask[i] = 1
  roughness[i] = a * .1 + b * .7 + c * .4
}, {budget: 2048})
padTexels({width, height, queue, count, mask,
           copy(to, from) { roughness[to] = roughness[from] }})
```

- `rasterUV` samples centres, clips to the atlas and visits both windings
  in row order. It includes shared edges. A callback can keep the first
  sample, overwrite it, or flag overlaps. Use the native baker for its
  half-open edge rule and wrapping gutters. A triangle without a covered
  centre emits no samples. Decide how to handle these at chart level.
- The returned cost counts the bounding rectangle's texels. Pass the
  remaining budget per triangle to stop before excess work. Optional
  `epsilon` tolerates small negative barycentric weights. A supplied
  `determinant` is the signed twice-area in pixel space, useful if the
  caller already computed it before translating the UVs.
- The default `sampleOffset` of 0.5 puts samples at texel centres.
  Supply 0 when the caller already translated the coordinates by
  half a texel. Values from 0 to 1 shift both axes together.
- `padTexels` visits left, right, up and down in breadth-first order. Seed
  each covered pixel once. A tie goes to the earlier seed. Use a reusable
  Int32 or Uint32 queue with space for the whole chart. The returned count
  includes the seeds. A nonzero mask is occupied and is copied with the
  texel. The mask can hold packed colours if zero means empty.
- For a finite gutter, set `distance` to a nonnegative integer.
  Each step reaches four-connected neighbours from the previous step.
  Zero leaves only the seeds. Omit the option for full propagation.
- Optional `x, y, w, h` restrict the flood to a rectangle. `allow(i)` can
  restrict it further to a chart's reserved region. Include all seeds
  there. Unreachable pixels, holes and other islands stay untouched.

## Signed crossings through a grid

Use `rasterCrossings` in an offline volume bake to visit every layer in a
column, including the back of a closed mesh. Supply packed XYZ positions
and triangle indices. X and Y are grid coordinates with rows increasing
downward. Keep Z in the desired depth unit. Rays run parallel to +Z.

```js
import {rasterCrossings} from './docs/site/goose-bake.mjs'

const width = 64, height = 32
const winding = new Int32Array(width * height)
const length = new Float64Array(width * height)
const cost = rasterCrossings(mesh, width, height, (x, y, z, sign, face) => {
  const i = y * width + x
  winding[i] += sign
  length[i] -= sign * z
}, {budget: 1_000_000})
```

- `sign` is the XY determinant sign, +1 for clockwise triangles in these
  image coordinates. `face` starts at zero. Callbacks arrive in triangle
  order, then row order. Collect and sort the depths for explicit spans.
- The example assumes entry faces have positive sign. Reverse the sign
  of the length for opposite winding. On an oriented, watertight mesh a
  complete ray finishes at zero winding. A signed sum counts overlapping
  solids with multiplicity. For a union, integrate the spans with nonzero
  winding. Check open borders and inconsistent face orientations separately.
- A shared edge between adjacent triangles with matching projected winding
  belongs to one face. An axis-aligned rectangle includes its high X and Y
  edges. Coincident surfaces each contribute. Constant Z planes return that
  exact Z, including ties on a slice boundary. The sampler rechecks
  uncertain edges, nearly singular projections and half-depth ties with
  integer arithmetic so switching corner order preserves the occupied slice.
- The default `sampleOffset` of 0.5 selects cell centres. Values from 0 to 1
  shift both axes together. Zero-area projections are skipped. To skip very
  thin faces, set `minArea` in absolute twice-area units. The default is 0.
  Use finite values and project into grid space before sampling.
- The return value counts the clipped bounding rectangles, including both
  ends. The optional integer `budget` is checked before each face. On a
  budget error, earlier callbacks have already run. Discard partial results.

Run `node tests/portable_crossings.mjs` to reproduce this thickness map of
the Trace cat. Measuring only the outer span fills the air between the legs
and body. The signed sum agrees with an independent sorted-ray measurement.

| Outer span | Sorted rays | Signed crossings |
| --- | --- | --- |
| ![Outer span](gallery/crossings-envelope.png) | ![Sorted rays](gallery/crossings-reference.png) | ![Signed crossings](gallery/crossings-signed.png) |
