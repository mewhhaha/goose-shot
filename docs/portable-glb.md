# Build an offline GLB in JavaScript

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

## Trace comparison

![Three sampled poses from the existing Trace cat project](gallery/trace-writer.png)

The three-frame atlas matches the earlier Trace writer byte for byte.
Run the same commands in both checkouts with fresh output paths.

```sh
./goose-shot trace docs/site/trace-cat.json --out build/tabby.glb --json
./goose-shot orbit --size 300x200 --spp 8 --input build/tabby.glb --clip 0 --fit \
  --at f0,f12,f24 --columns 3 --atlas build/tabby.png --jobs 2
```
