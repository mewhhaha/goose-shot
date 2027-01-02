# From an image or clip to a moving model

[Open Trace](https://mewhhaha.github.io/goose-shot/trace.html) · [Sample project](site/trace-cat.json) · [Reference video](gallery/trace-cat.mp4) · [Still](gallery/trace-cat.png)

Try **Play** on the tabby. The source view shows the estimated bones and
the preview shows the skinned mesh. Drag the preview to see how much
depth the silhouette implies. Turn off **Project colors** to inspect the
surface in one colour. Drag the tail tip in **Pose** and step across the
new key. **Undo** restores the original.

## Draw on a local clip

1. **Open** a photo or short clip. Use a side view, a steady camera and a
   plain background. A transparent PNG works well. Scrub to a frame with
   space between the limbs and choose **Set rest** before drawing.
2. In **Mask**, adjust the threshold, paint missing pieces and erase
   shadows or background. Check between the paws and around the chin,
   ears and tail. A bridge of even a few pixels can join two limbs.
3. In **Draw**, start with a root inside the pelvis, then mark the spine,
   chest, neck and head. Select an existing joint to branch. Name each
   joint. For a cat trace the hip, forward knee, backward hock and paw.
   Trace the shoulder, elbow, wrist and paw on the foreleg. Mark near
   and far legs separately. **Suggest rig** offers [two starting estimates](trace-rigs.md).
   In **Move**, check every joint on the rest frame. Editing this skeleton
   changes the bind pose and clears incompatible motion.
4. Use joint **Depth** to separate the two sides. Positive values are
   closer to the camera. Set the mesh **Height** to the real height of
   the whole image in metres including the margins. For a 25 cm animal
   spanning 220 pixels vertically in a 512-pixel frame, enter
   `0.25 × 512 / 220 ≈ 0.582`. Adjust **Thickness** while orbiting.
5. In **Motion**, set **From**, **To** and **FPS**. Start with a short
   range. **Track** can work in either direction from a clear pose.
   Step through the result, including where two limbs cross. Amber marks
   indicate a confidence below 50%. Even green points can follow the wrong
   leg or moving background. Correct an estimate by dragging a joint in
   **Pose**. If two marks coincide, choose the one to move in **Joint**
   before dragging. Manual keys survive the next tracking pass. Place a key
   before and after an occlusion. Track again from a reliable frame.
6. **Save project** downloads the mask, skeleton, settings and motion.
   Reopen the JSON and attach the original media to keep tracing. **Export
   GLB** saves a single model with its skin and animation when present.
   A still also works. Step forward, pose the joints and add more keys.

Local files are decoded in the browser. The project JSON includes shapes
and motion, without image pixels, video, audio or media paths. Keep the
original separately. **Project colors** is off for local files by default.
Turning it on copies the masked rest image into the GLB as a PNG. Check
the mask for private details before sharing an export.

## What a single view tells you

- The [Goose mesher](trace-mesh.md) inflates the visible outline with
  symmetric front and back faces. Projected colours appear on both sides.
  Thin features can vanish at low detail. Two overlapping paws can fuse.
  Hidden surfaces, thickness and colour on the far side remain guesses.
- Each joint has an editable depth relative to the image height. The
  tracker solves in the image plane, keeping that depth and each bind
  length fixed. A dragged tip bends the chain up to its nearest branch.
  Motion outside that plane, camera shake, changing scale or a limb moving
  towards the camera can make the projected lengths disagree with the video.
- [Optical tracking](trace-tracking.md) follows visible patches on the
  surface. A shoulder beneath fur may need hand placement. The solver
  preserves lengths but cannot identify bones from a coat, recover an
  occluded joint, enforce species-specific angles or infer muscle forces.
  Use [Footfall](footfall.md) for articulated animal rigs, planted paws
  and controlled impacts.
- The demo uses an original Goose Shot tabby looking up. The motion
  has 23 marked joints and 36 samples at 12 FPS. Five manual anchors
  guide optical tracking. These are estimates for this view. The
  [real running footage measurements](run_measurements.md) are separate.

## Command line

Run `./goose-shot recipes trace-video --json` in the checkout. Node.js
18.3+ runs the bundled Wasm and the same project code as the editor.
FFmpeg and ffprobe are needed for local image and video decoding. No
compiler or media decoder is needed to export the saved sample as clay.

```sh
./goose-shot trace docs/site/trace-cat.json --out build/tabby.glb --json
./goose-shot orbit --input build/tabby.glb --clip 0 --fit --at f12 --draft --still build/tabby.png
./goose-shot trace docs/site/trace-cat.json --media docs/gallery/trace-cat.mp4 \
  --start 0 --end 2.9166666666666665 --fps 12 --project-colors \
  --out build/alert.glb --project-out build/alert.json --json
```

For a new subject, choose an exposed rest frame and check the suggested
rig before tracking the rest of the clip. CLI times are seconds. Editor
frame numbers are zero-based at the selected sample rate. Changing FPS
keeps saved keys at their original times. Use the **← Key** and **Key →**
buttons to reach keys between frames or beyond the last regular sample.

```sh
./goose-shot trace walk.mp4 --rest 1 --rig quadruped --height 0.582 --project-out build/first.json
# Open first.json in Trace, attach walk.mp4, refine the joints and save edited.json.
./goose-shot trace edited.json --media walk.mp4 --end 2.5 --fps 24 \
  --out build/walk.glb --project-out build/walk.json --json
```

The report lists mesh counts, saved keys and `review` entries with times
and zero-based joint indices. Use `--rig none` for a static mesh, `--rig auto`
for general forms, `--mask` with a white foreground on black, or
`--joints` for a JSON array of hand-picked points. See `trace --help`.
Existing output files are preserved unless you pass `--force`.

## Reuse the canvas rasterizer

[The portable rasterizers](site/goose-raster.mjs) take already projected
positions. They run in Node and browsers without a GPU. The caller
chooses the camera and shading. Use `rasterOrtho` for Trace’s
orthographic canvas, and [`projectedRaster`](#projected-triangles)
for a depth buffer in normalized device coordinates. The native
renderer handles camera-space clipping, path tracing and materials.

```js
import {rasterOrtho} from './docs/site/goose-raster.mjs'
const width = 64, height = 48
const depth = new Float32Array(width * height).fill(-Infinity)
const ids = new Uint16Array(depth.length)
const mesh = {positions:[0,0,1, 64,0,2, 0,48,1], indices:[0,1,2]}
rasterOrtho(mesh, {width, height, depth, ids}, {id:7, budget:width*height})
```

- Pixel centres have integer coordinates. The first row is at y = 0.
  Larger z wins. Keep depth across submissions to compose surfaces.
  The default follows the native half-open scanlines, including top
  and left edges and excluding bottom and right edges. Equal depths
  keep the earlier surface at the precision of the destination.
- Trace sets `inclusive:true` for closed triangles. It compares
  unrounded depth against the stored value. Its default barycentric
  tolerance is zero. Set `epsilon` for a tolerance within the triangle’s
  integer bounding box. The two modes can differ on shared edges.
- `cull` defaults to `'none'`. Choose `'back'` to keep positive signed
  areas or `'front'` for negative ones. `minArea` drops triangles whose
  absolute cross product is at most that value. `clip` is a half-open
  rectangle `[left, top, right, bottom]` in the same coordinates.
- Optional mesh `normals`, `uv` and `tangents` are packed xyz, xy and xyz
  per vertex. Request matching `normals`, `coords` and `tangents` in the
  target, using 32 or 64 bit float arrays as for depth. Normals are
  normalized unless they cancel exactly, in which case they remain
  zero. Tangents are interpolated as supplied. Keep handedness and any
  re-orthogonalization in the shader. An unsigned integer `ids` plane
  records a constant `id` or the per-face values in `labels`.
- `accept(x,y,z,pixel,face,a,b,c,cross)` runs before depth testing by
  default, so a section plane can observe hidden crossings. Set
  `earlyDepth:true` to skip this callback on hidden samples. Return
  false to discard a sample without updating any target.
  `write(pixel,face,a,b,c,cross)` runs after an accepted sample passes
  depth testing and updates the targets. Face indices start at zero,
  weights are in submitted vertex order and `cross` is signed. Both
  callbacks can observe several surfaces at the same pixel.
- Use finite screen-space data and disjoint buffers. The optional
  `budget` bounds the sum of clipped triangle bounding-box areas.
  Subtract the returned count when sharing a budget between calls.
  Treat the outputs as scratch if a call throws.

Run `node tests/portable_raster.mjs --native` after building
`scripts/build examples/orbit.goose build/tests/orbit`. The two depth
views use the same unrigged cat, 480 × 320 gate, camera at (0, 0, 2),
512 pixels per metre, single sample and display scale. The canvas
comparison also covers clay and textured wireframes at the same orbit.

| Native depth | Portable depth |
| --- | --- |
| ![Native](gallery/raster-native.png) | ![JS](gallery/raster-portable.png) |

| Original Trace canvas | Shared rasterizer |
| --- | --- |
| ![Before](gallery/raster-trace-reference.png) | ![After](gallery/raster-trace.png) |

### Read-only depth

For translucent guides, hair or foliage, draw the opaque surfaces first.
Reuse their depth plane and set `depthWrite:false` on each overlay. This
keeps testing against the opaque depth without letting one overlay hide
another. IDs and other requested target attributes still receive the last
passing sample. Keep separate buffers if you need the original IDs.
The caller chooses layer order and performs blending in `write`.
Use half-open coverage to blend each shared edge just once.

Run `node tests/portable_layers.mjs` to compare two masked motion guides
against a direct composite. Each image uses the same Trace cat at
0.65 seconds and the same two tinted poses at 0.3 and 1.1 seconds.
With depth writes enabled the blue guide hides part of the amber guide
between the legs and around the tail.

| Direct composite | Read-only depth | Depth-writing control |
| --- | --- | --- |
| ![Reference](gallery/layers-reference.png) | ![Read-only](gallery/layers-readOnly.png) | ![Occlusion](gallery/layers-occluding.png) |

### Depth-only passes

For closed shadow maps, pass just `{width, height, depth}` and
`{inclusive:true}`. Leave out `write` and `accept` to skip attribute
handling. The box budget, clipping, tolerance and tie rule are unchanged.

Run `node bench/ortho_depth.mjs` for 16 orthographic views of the
unrigged cat at 1024 × 1024. Pass the path to another local copy of
`goose-raster.mjs` to compare builds. The benchmark checks the total
budget and a hash of every float in the depth maps, then alternates
the builds for eight measured pairs after two warm-ups. It reports
wall and process CPU times in milliseconds per set of views. Both
include clearing the depth buffer. Projection, hashing and PNG encoding
run outside the measurements.

| Reference depth | Depth-only pass |
| --- | --- |
| ![Reference](gallery/shadow-reference.png) | ![Depth only](gallery/shadow-current.png) |

### Projected triangles

For a pinhole camera, project to screen coordinates and supply the
reciprocal of positive axial depth as the third component. This is
`-1 / view.z` in Three.js, where the camera looks down negative z. As in
the native renderer, the rasterizer interpolates this reciprocal in
screen space. It computes normalized depth as `scale / axialDepth + bias`
and corrects the attribute weights before calling the shader.

```js
import {projectedRaster} from './docs/site/goose-raster.mjs'
const width = 64, height = 48, near = .1, far = 5
const depth = new Float64Array(width * height).fill(Infinity)
const u = new Float32Array(depth.length)
const draw = projectedRaster({width, height, depth}, {
  perspective: {scale: -2*far*near/(far-near), bias: (far+near)/(far-near)},
  budget: width*height,
  write(pixel, face, a, b, c) { u[pixel] = b } // corner values [0,1,0]
})
draw({positions:[0,0,1, 64,0,1/2, 0,48,1/3]})
```

- Omit `perspective` for linear depth. Supply normalized z directly
  for that case. Samples outside [-1, 1] are discarded. For perspective
  a rounding allowance on the two projection terms keeps exact near and
  far endpoints on the clip boundary. It includes reciprocal rounding
  for a Float32Array. Clip triangles
  crossing the eye plane **before** projecting. A pinhole triangle with
  any nonpositive reciprocal distance is skipped.
- Pixel centres start at (0.5, 0.5), increasing down the canvas.
  Edges are inclusive. Smaller depth wins. Unrounded samples are
  compared against stored depth. Use a Float64Array for exact ties
  between repeated submissions. Float32Array rounds on each write.
- Provide optional triangle `indices` and an interleaved `stride` in
  **elements**. Each record starts with the three projected components.
  Without indices, groups of three records form consecutive triangles.
  `write(pixel,face,a,b,c)` sees each winning sample. Face numbering
  restarts at zero on each draw. Weights follow the supplied order.
- `winding` keeps `'cw'`, `'ccw'` or `'both'` (default) as seen on
  the canvas. `minArea` uses the absolute cross product. The function
  returned by `projectedRaster` counts clipped bounding-box pixels
  **across** draws. It returns the running count and throws on budget
  overflow. Discard the frame after an exception.

Run `node tests/portable_projection.mjs --native` with the Orbit build
above. It intersects rays against a tilted surface and compares Trace’s
cat with a native pinhole depth pass. Both views use a 480 × 320 gate,
1,024 pixel focal length, camera at (0, 0, 2), 0.52 radian turn and
the same distance scale.

| Native pinhole | Canvas pinhole |
| --- | --- |
| ![Native](gallery/pinhole-native.png) | ![Canvas](gallery/pinhole-canvas.png) |

## Data and import

A project has `version: 1`. Its binary mask is stored as alternating
background and foreground run lengths in row order, beginning with
background. Use [the shared API](site/trace-core.mjs) to parse, pose,
track and serialize. Unknown fields are discarded. For a separate browser
editor or a Node tool, use the [portable GLB writer](portable-glb.md)
that Trace uses for its geometry, skin and animation.

```json
[
  {"name":"Root","parent":-1,"x":0.35,"y":0.51,"z":0},
  {"name":"Neck","parent":0,"x":0.67,"y":0.49,"z":0},
  {"name":"Head","parent":1,"x":0.78,"y":0.43,"z":0.02}
]
```

Coordinates start at the upper left. Both axes run from 0 to 1. Each
parent is an earlier joint index, or −1 for a root. Depth ranges from
−0.5 to 0.5 image heights. Keys store `time`, normalized `points`, a
`confidence` per landmark and a `manual` flag. The rest key is implicit
unless a pose overrides it. The editor and CLI scale local media to
1152 pixels on the long side at most. Use up to 64 joints, 600 tracking
steps per run, 1200 saved poses and a 48–192 cell mesh. Sample at 1–60 FPS.

The GLB uses metres, Y up, a four-weight skin, inverse bind matrices,
root translations and local rotations. Each named segment pivots at the
parent landmark with its end offset recorded in `extras.tip`. Generated
tip nodes show terminal landmarks. A clip starts at zero seconds, with its
original start recorded in animation extras. Use a Godot animation import
rate that is a multiple of the sample rate, such as 60 Hz for 12 FPS.
Inspect the exported poses and contact frames again in your target engine.

Use [the engine checks](engine_checks.md) and run
`python3 tests/engine/suite.py --only trace` to validate both exports.
The test compares every vertex at 141 times, evaluates Blender’s mesh
and reconstructs Godot skinning from the imported weights, bind poses and
playing skeleton. It also checks the texture, UVs and clay colour.

For a native Goose film use `trace::inflate` with a binary mask.
[Mesh reference and build instructions](trace-mesh.md) cover the standalone
Wasm build and limits. Run the core and CLI checks with
`node tests/trace_core.mjs` and `node tests/trace_cli.mjs`. Serve
`docs/` over HTTP for the editor and run
`python3 tests/trace_browser.py http://127.0.0.1:4587/` against that server.

## Portable skinning

Trace evaluates joint positions with the local [skinning module](site/goose-skin.mjs).
Use it with a mesh in memory in Node or the browser. Joint matrices already
include the inverse bind. Each palette entry holds three affine rows of
four numbers. A planar palette can instead use `[cos, sin, x, y]` for a
rotation about Z followed by a translation in the XY plane.

```js
import {poseRigid} from './site/goose-skin.mjs'
const frame = poseRigid(
  {positions:[1,0,0], normals:[0,0,1], tangents:[1,0,0,-1]},
  [[0,1,2,3]],
  {joints:[0,0,0,0], weights:new Uint16Array([65535,0,0,0])}
)
// Position [2,4,0], normal [0,0,1], tangent [0,1,0,-1].
```

Supply four joint IDs and weights per vertex. Positive influences must
have distinct joint IDs. Floating weights sum to one within 1e-6.
Unsigned 8- and 16-bit streams sum to 255 and 65535 respectively. The
optional fourth argument is the mesh origin, added before posing and
subtracted after. The result has fresh Float32 streams. Tangents are
optional. Inspect `frame.collapsed` for the count of zero-length normals
or tangents, e.g. when opposite rotations cancel. Residuals no larger
than 1e−10 of the input length become zero before normalization.

This preview assumes rotation and translation joints. It blends the rotated
directions, normalizes normals and orthogonalizes tangents while preserving
their signs. For a control point or a scaled affine palette, use
`blendTransform(out, palette, joints, weights, vertex)` to get only the
blended matrix. Supply a separate 12-number scratch array as `out`.
A mesh with scaled joints needs its own normal handling.

For repeated position queries, prepare the binding once. For example, a
contact check can use the second vertex without posing the whole mesh.

```js
import {preparePointSkin} from './site/goose-skin.mjs'
const contact = preparePointSkin({
  joints: [0,0,0,0, 0,1,0,0],
  weights: [1,0,0,0, .25,.75,0,0]
}, [1])
const sample = contact([3,-4,-1], [[1,0,0,0],[0,1,2,3]])
// Float64Array [5.25, 3.5, -1]
```

`preparePointSkin(binding, indices?)` snapshots the selected influences.
Omit the indices to use every vertex. Call the returned function with
`(xyz, palette, out?, origin?)`. Supply packed XYZ triples in selection
order, including repeated indices, with one triple per selection.
The result defaults to a fresh Float64Array. You can pass a Float32Array
or Float64Array of the same length for output, including the input
itself. Keep distinct views disjoint and keep the palette separate.

Each joint transforms the point before its contribution is weighted.
This keeps small per-joint displacements available to a fitting solver.
Blending matrices first can round those displacements away. Both palette
forms work, including affine rows with scale or shear. A planar palette
preserves Z. Use `poseRigid` for Trace's full normal and tangent frame.

### Combine repeated influences

Clamping the last pair of bones in a chain to its endpoint can leave
two positive slots for the same joint. A linear blend still draws the
expected shape, but glTF does not allow the same joint twice on a vertex.
Use [`combineInfluences`](site/goose-skin.mjs) explicitly after a remap
and before posing or writing the accessor pair.

```js
import {combineInfluences} from './site/goose-skin.mjs'
const result = combineInfluences({
  joints: Uint16Array.of(2, 1, 2, 5),
  weights: Uint8Array.of(80, 55, 120, 0)
}, 6)
// joints [2, 1, 0, 0], weights [200, 55, 0, 0]
// merged 1, cleared 1, adjusted 0
```

Pass one four-slot binding and the joint count (1–65,536). Supply
unsigned 8- or 16-bit joint IDs and either unsigned 8- or 16-bit
normalized weights or float32 or float64 weights. Each row must have
the total described above. An out-of-range active joint, negative
weight or invalid total throws. The pose functions still reject
repeated positive slots.

The two returned arrays have the same types as the inputs and their own
storage. The first positive slot for each joint receives the sum in
JavaScript number precision, stored in the input type. A sum just over
one within the float tolerance is capped at one. Other joints stay in
their slots. `merged` counts the
redundant positive slots and `cleared` counts nonzero IDs on already
empty slots. The operation only works on a single four-slot set.

The glTF validator allows 2e−7 per active weight in its float32 sum.
Combining slots reduces that allowance. For float rows that pass the
original 1e−6 total check but exceed the output tolerance, the strongest
weight receives the rounding residual. `adjusted` counts those rows.
Integer rows keep their exact totals. For glTF, convert double weights
to float32 **before** calling this function. A positive double can
round to zero during conversion. It keeps its original ID in a
double-precision result and needs its ID cleared in a float32 result.

`node tests/portable_influences.mjs --trace` splits a live weight across
two slots on 3,338 vertices of the Trace cat, combines the pairs and
checks the original GLB bytes and nine posed meshes. Both images show
the cat at 0.91 seconds with identical texture, light and camera.

| Original binding | After combining |
| --- | --- |
| ![Original](gallery/influences-original.png) | ![Combined](gallery/influences-combined.png) |

### Check the pose

Run `node tests/portable_skin.mjs` to check both palette forms. For the
before/after comparison, build the Orbit example and point the optional
check at a trusted checkout of the original editor. It needs FFmpeg.
The check compares 121 poses, including the prepared point samples,
and renders three snapshots of each path. It checks matching geometry
with the current exporter and renders each editor's own GLBs to catch
changes across different file layouts.

```sh
git worktree add --detach ../trace-reference 7f75bd4996fe797ee841cdec1d871fafedbf037d
scripts/build examples/orbit.goose build/tests/orbit
node tests/portable_skin.mjs --cat ../trace-reference
```
