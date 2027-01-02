# Read and build an offline GLB in JavaScript

[Trace](trace.md) uses [one ES module](site/goose-glb.mjs) in its browser
editor and Node CLI. The writer needs typed arrays and a `TextEncoder`.
It reads no files, fetches no resources and does not need Wasm or a native
compiler. Import the file locally and keep the [license](../LICENSE) with
redistributed copies.

The application owns the glTF document. Use glTF coordinates, units and
linear material factors. Give the writer a tightly packed typed array for
each stream, including any typed subarray. Keep its contents stable until
`finish()` returns a new `Uint8Array`. Distinct meshes can share materials.

```js
import {createGLB} from './docs/site/goose-glb.mjs'

const graph = {asset: {version: '2.0'}, scene: 0, scenes: [{nodes: []}]}
const glb = createGLB(graph)
const node = glb.node(null, {name: 'Sail', mesh: 0})
const part = glb.primitive({
  POSITION: Float32Array.of(-1,-1,0, 1,-1,0, 0,1,0)
}, Uint16Array.of(0, 1, 2))
glb.morph(part, {POSITION: Float32Array.of(0,0,0, 0,0,0, 0,0,.4)}, true)
graph.meshes = [{primitives: [part], weights: [0]}]
const clip = {name: 'Swell', channels: [], samplers: []}
graph.animations = [clip]
const t = glb.times(Float32Array.of(0, .5, 1))
const w = glb.accessor(Float32Array.of(0, 1, 0), 'SCALAR')
glb.channel(clip, node, 'weights', t, w)
const bytes = glb.finish()
```

- `node(parent, object)` returns a node index. Use `null` for the default
  scene. `skin(joints, matrices, {name, skeleton})` returns the skin index
  for a list of joint node indices and one column-major float32 inverse
  bind matrix per joint.
- `primitive(streams, triangles, material)` creates an indexed triangle
  primitive with position bounds. Pass float32 positions, normals and
  tangents. Use unsigned 8- or 16-bit integers for joint indices. UVs
  accept float32 or normalized unsigned 16-bit values. Colors and weights
  accept float32 or normalized unsigned 8- or 16-bit values. Use four
  components for integer colors to keep each vertex element aligned to
  four bytes. Give a material index if needed.
- `image(bytes, {name, mimeType, extras})` embeds an already encoded PNG
  or JPEG and returns its image index. The default is PNG. Set texture
  indices, samplers, material roles and extensions on the graph. The
  writer does no implicit color conversion or image flipping.
- `morph(primitive, deltas, sparse)` appends float32 `POSITION`, `NORMAL`
  or `TANGENT` changes. All three are VEC3. Tangent handedness stays in
  the rest attribute. Pass `true` for sparse storage when smaller, or
  `{indices: Uint16Array, minSaving: 64, maxDensity: 0.7}` to choose
  an index type and thresholds in payload bytes and changed fraction.
  Zero-only sparse streams need no buffer view.
- `times(seconds, key)` checks increasing float32 times.
  `channel(clip, nodes, path, input, output, interpolation)` uses accessor
  indices for inputs and outputs. A node index or list of node indices
  can share the sampler. Use LINEAR (default), STEP or CUBICSPLINE.
  For weights, arrange all target lanes for a key together. Cubic keys
  store incoming tangent, value and outgoing tangent in that order.
- `accessor(data, type, {bounds, normalized, target, sparse, key})`
  supports SCALAR, VEC2 through VEC4 and MAT4. Keys allow identical dense
  arrays without a target to share a view after a byte comparison.
  Vertex streams and indices keep separate, tightly packed views.
  `view(data, target, metadata)` appends raw bytes. Targets are 34962 for
  vertex attributes and 34963 for indices. Omit the target for other data.
- `binary()` snapshots the aligned BIN payload. Start each take with
  `createGLB(structuredClone(graph), payload)` to append independent
  channels to the same geometry. For a graph-only edit retaining identical
  binary references, pass that graph to `finish(graph)`.

Use trusted graph data. This writer checks typed streams and channel
shapes, and relies on the application for scene semantics, winding, joint
weights, image encoding and extension validity. Discard a failed build.
Run a glTF validator and import the result in its intended consumer.
The [executable fixture](../tests/portable_glb.mjs) exercises two takes
and checks both poses in the [native importer](interchange.md).

## Read an embedded GLB

[Postmark](postmark.html) and [Footfall](footfall.html) use the same
module to inspect their illustrated rigs and save new animation takes.
For the sail example above, try this in the same JavaScript module.

```js
import {openGLB} from './docs/site/goose-glb.mjs'

const source = openGLB(bytes)
const {json, bin, view, accessor} = source
const face = json.meshes[0].primitives[0]
const rest = accessor(face.attributes.POSITION)
const displacements = accessor(face.targets[0].POSITION)
const clock = accessor(json.animations[0].samplers[0].input)
const firstView = view(0)
const copy = createGLB(structuredClone(json), bin)
const secondFile = copy.finish()
```

- Supply an `ArrayBuffer` or `Uint8Array`, including a slice of a larger
  packet or Node buffer. This profile expects one JSON chunk followed
  by one embedded BIN in a [glTF 2.0 container](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html).
  There is no network or filesystem access. External buffers, image URIs
  and required Draco or meshopt compression are unsupported.
- `json` is the parsed graph. `bin` is the logical buffer, excluding up to
  three bytes of container padding. `view(id)` returns a byte window, for
  instance `view(json.images[i].bufferView)` for a compressed image.
- For a dense stream, `layout(id)` checks the span without decoding it.
  Use the returned `byteOffset` relative to `bin`, effective `byteStride`,
  `columnStride` (in bytes), component `width`, `count`, `componentType`
  and `normalized` to address the original data. Sparse or implicit
  streams need `accessor` instead.
- `accessor(id)` returns a cached, tightly packed typed array. It reads
  SCALAR, VEC2 through VEC4 and column-major MAT2 through MAT4. It
  accounts for strides, matrix padding, implicit zeros and sparse changes.
  The components keep their storage type. Read the accessor's `normalized`
  flag when turning integer channels into floating-point values.
- Treat the input, graph and returned arrays as read-only. Aligned dense
  arrays can share storage with the original file. Make a separate copy
  with `.slice()` before editing a stream.
- `openGLB(bytes, {maxBytes, maxJSONBytes, maxDecodedBytes})` accepts
  nonnegative integer limits. Defaults are 512 MiB for the file, 16 MiB
  for the JSON chunk and 512 MiB total for requested accessor components.
  Each accessor counts once, including borrowed arrays and implicit
  zeros. Views and accessors are checked on demand. These limits do not
  measure total process memory or check application semantics.

Run `node tests/portable_reader.mjs` for the layout tests and
`node tests/portable_glb.mjs` for the two-take fixture. Use a glTF
validator for the full scene and test extensions in their consumer.

### Studio replay

The same local pages were captured in Chromium with WebGL software
rendering at 1280 × 920 and unit device scale. The originals use
`21cb9c9`. Click **Yield** for the compact courier at frame 86. For
Footfall, pick **Cat**, set **Gallop** and keep the opening camera and
left lead at frame 9. Select **480 Hz for slow motion** on Footfall.
Save each GLB with the studio's own button.
Both rows have identical canvas pixels and download bytes.

| Pose | Original studio | Shared reader and writer |
| --- | --- | --- |
| Postmark | ![Original courier](gallery/glb-reader-main-compact-yield.png) | ![Replayed courier](gallery/glb-reader-new-compact-yield.png) |
| Footfall | ![Original cat](gallery/glb-reader-main-cat.png) | ![Replayed cat](gallery/glb-reader-new-cat.png) |

## Edit packed streams

For a fixed-layout edit, work on your own copies of the graph and BIN.
The editor hands out **writable storage**, including shared clocks.
Here is the animation from the sail example at half speed.

```js
import {editGLB} from './docs/site/goose-glb.mjs'

const graphCopy = structuredClone(source.json)
const working = source.bin.slice()
const edits = editGLB(graphCopy, working)
const id = graphCopy.animations[0].samplers[0].input
const seconds = edits.packed(id)
for (let i = 0; i < seconds.length; ++i) seconds[i] *= 2
graphCopy.accessors[id].max = [seconds.at(-1)]
const slower = edits.finish()
```

- `editGLB(json, bin)` borrows a glTF 2.0 graph and an owned
  `Uint8Array` of the exact logical buffer length. Both remain live.
  If a view is shared, a write changes **all** its uses. Update each
  shared clock once and maintain the bounds on every affected accessor.
- `packed(id)` returns a dense typed array over the supplied BIN.
  It requires native alignment and little-endian storage. It rejects
  sparse accessors, implicit zeros, strides with gaps and padded matrices.
  No copies are made to satisfy a write. Use the reader to inspect more
  general layouts, or the writer to build a new layout.
- `overrides(id)` returns the packed `indices` and `values` of a sparse
  accessor. It leaves the base untouched. This lets a caller remap a
  handful of changed vertices without expanding every zero. Keep the
  indices strictly increasing and in range. Maintain the sparse count,
  view lengths and bounds when shortening the table.
- `finish()` takes an independent snapshot. It checks view extents and
  revisits the edited streams for invalid spans, sparse indices or
  nonfinite values. Keep other graph data consistent. Validate the
  saved GLB and play it in the intended consumer.

[The executable fixture](../tests/portable_edit.mjs) edits a shared
clock, drops one triangle and compacts just the surviving sparse deltas.
The [two studios](site/postmark-model.js) use the same path for animation
keys, including the 480 Hz clock after expanding the key block.

| Download | Before editing API | Packed writes |
| --- | --- | --- |
| Tall courier, upward hit at frame 77 | ![Original courier](gallery/glb-edit-main-tall-lift.png) | ![Edited courier](gallery/glb-edit-new-tall-lift.png) |
| Horse, gallop frame 11 at 480 Hz | ![Original horse](gallery/glb-edit-main-horse.png) | ![Edited horse](gallery/glb-edit-new-horse.png) |

These captures used a 1120 × 840 Chromium viewport with software
WebGL and the opening camera in both cases. Both canvas captures and
both downloaded GLBs match the original implementation at `f7b43d1`.

## Trace comparison

![Three sampled poses from the existing Trace cat project](gallery/trace-writer.png)

The three-frame atlas matches the earlier Trace writer byte for byte.
Run the same commands in both checkouts with fresh output paths.

```sh
./goose-shot trace docs/site/trace-cat.json --out build/tabby.glb --json
./goose-shot orbit --size 300x200 --spp 8 --input build/tabby.glb --clip 0 --fit \
  --at f0,f12,f24 --columns 3 --atlas build/tabby.png --jobs 2
```
