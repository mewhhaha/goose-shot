# Build a rounded mesh from a silhouette

Use [Trace](trace.html) to paint the outline, inspect its depth and add a skeleton. The same Goose mesher accepts a binary mask from a program. It builds a closed surface in metres with shared vertices along the outline. The two sides are symmetric. A silhouette alone cannot tell which paw is nearer the camera, recover an occluded leg or separate two shapes that overlap.

Start with a clean outline and a visible gap between limbs. Set **Detail** to 128 and **Thickness** to 1. Inspect the profile from the front and from the side. Increase detail if an opening closes or a tip looks angular. Paint out small holes caused by shadows or reflections. Keep openings that should pass through the model.

## Inputs and coordinates

Read the mask in row order from the top left. Use one byte per pixel, with 1 for foreground and 0 for background. Give the height of the **entire image** in metres, including its margins. An object covering half a one-metre frame will be about 0.5 m tall.

For a pixel at column `x` and row `y`, let `u = (x + 0.5) / width` and `v = (y + 0.5) / height`. The image centre is the origin. A point on the visible surface has coordinates

```text
X = (u - 0.5) * heightM * width / height
Y = (0.5 - v) * heightM
Z = depth * local half-thickness
```

The back has the opposite Z. Triangles wind counterclockwise from outside. Both sides use the same image-space UVs in the Goose mesh.

| Input | Mesher limits |
| --- | --- |
| Mask | At least one foreground pixel, up to 4096 pixels per side and 4,194,304 pixels total |
| `heightM` | 0.0001–10,000 metres |
| `depth` | 0.25–2, default 1. Only Z and the normals change. |
| `resolution` | Integer 48–192, default 128. Caps the grid size along the longer side. |

The editor and CLI apply their own project limits. Source images smaller than the selected grid keep their original resolution.

## Use the Goose library

This example takes a mask from the caller. The function appends to a valid `Mesh`, returning an empty string on success. A rejected request leaves the mesh alone.

```goose
import trace from "../src";

fn build(m: Mesh&, mask: const u8[:], w: i64, h: i64) -> const u8[:] {
    trace::inflate(m,mask,w,h,0.8,1.0,128)
}
```

## Use the browser module or Node

Supply the bundled WebAssembly bytes once. The JavaScript module works without the DOM and does no fetching. This Node example runs from the project root.

```js
import { readFileSync } from "node:fs";
import { initMesh, buildMesh } from "./docs/site/trace-mesh.mjs";

await initMesh(readFileSync("docs/site/trace.wasm"));
const mask = new Uint8Array(256 * 192);
for (let y = 0; y < 192; y++) for (let x = 0; x < 256; x++) {
  if (((x - 128)/95)**2 + ((y - 96)/73)**2 < 1) mask[y*256+x] = 1;
}
const { positions, normals, indices } = buildMesh(mask, 256, 192, 0.8);
console.log(positions.length / 3, "vertices,", indices.length / 3, "triangles");
```

`initMesh` accepts a `Uint8Array` or `ArrayBuffer`. Each synchronous `buildMesh(mask,width,height,heightM,depth,resolution)` returns fresh interleaved XYZ triples in two separate `Float32Array` values, plus triangles in a zero-based `Uint32Array`. Invalid inputs throw an error. Reuse the same module across edits.

## Build tangent frames

A side projection puts the front and back of the mesh on the same
image. On the outline, two triangles sharing a vertex can need opposite
bitangent signs. Use [the tangent module](site/goose-tangent.mjs) to split
those vertices before exporting a normal map.

```js
import {tangentCharts, updateTangents} from './docs/site/goose-tangent.mjs'

// Project the example above onto the original 256 × 192 image.
const uv = new Float32Array(2 * positions.length / 3)
for (let i=0, j=0; i<positions.length; i+=3, j+=2) {
  uv[j] = .5 + positions[i] * 192 / 256 / .8
  uv[j+1] = .5 - positions[i+1] / .8
}
const frame = tangentCharts({positions, normals, uv, indices})
const split = {
  positions: frame.copy(positions, 3),
  normals: frame.copy(normals, 3),
  uv: frame.copy(uv, 2),
  indices: frame.indices
}
const tangents = frame.tangents
const scratch = new Float64Array(2 * split.positions.length)
updateTangents(split, tangents, {scratch})
```

Supply packed float32 XYZ positions, unit normals and UV pairs. Use a
triangle list of unsigned indices or a number array. Match the winding
to the normals. The exported VEC4 is a unit tangent and a sign. Compute
the bitangent as `w * cross(normal, tangent)`. Pass `{invertV:true}` to
both functions for a normal map whose V direction is reversed. This
changes the sign, leaving the UVs and tangent direction intact.

- `tangentCharts` weights projected directions by corner angle and
  appends duplicates in corner order. Each original vertex keeps its
  index. `splits` counts added vertices. Use `copy(data, components)` for
  all other typed vertex attributes, including joints, weights and
  morph deltas. The result uses 32-bit indices.
- `updateTangents` writes into an existing float32 VEC4 stream on an
  already split mesh. It uses unit UV derivatives weighted by triangle
  area, as in the Goose writer. Where incident UVs agree, their
  orientation sets the sign even on highly skewed charts. The averaged
  U and V directions alone can give the wrong sign on these surfaces.
  Choose `{weight:'derivative'}` to
  accumulate the original derivative magnitudes instead. The optional
  double precision scratch needs six numbers per vertex. Keep the
  output, scratch and input regions disjoint.
- Both report `skipped` for unusable UV triangles and `fallback` for
  vertices that needed a perpendicular axis. On an isolated collapsed
  chart, `tangentCharts` assumes V down on an upright XY panel.
  Supply authored frames when the normal map depends on a particular
  tool's tangent convention.
- `signedArea2(ax,ay,bx,by,cx,cy)` returns twice the signed area of a
  2D triangle. When the two products nearly cancel, the module computes
  the determinant on an exact binary integer grid before converting
  back to a JavaScript number. This protects the chart sign when a UV
  edge is very short compared with the distance to the third vertex.

Run `scripts/build examples/orbit.goose build/tests/orbit` and
`node tests/portable_tangents.mjs --native` from the repository root.
The test splits the cat's 698 shared outline vertices and compares all
9,504 signs and directions against the native GLB. The same Trace
camera and lighting show a single tilted normal sample in both frames.

| Native GLB tangents | Portable area weighting |
| --- | --- |
| ![Native](gallery/tangents-native.png) | ![Portable](gallery/tangents-portable.png) |

## What gives the shape its depth

The mesher bins the pixels into a grid and trims weakly covered cells only when their removal keeps local connections intact. Diagonally touching foreground samples are connected. An empty margin closes the surface at the frame edges. Separate components and interior openings can survive, though features that fall into the same coarse cell can merge. Changing the grid can change the topology. Bind a skeleton to the finished mesh once and animate the joints to keep vertex indices stable across frames.

Inside the outline, Goose solves the Poisson equation `−∇²p = 3` with `p = 0` on the boundary. Local half-thickness is the square root of `p`. This yields an ellipsoidal surface over an ellipse and a rounded cross section along a narrow strip. The front and back triangles share one ring of zero-depth vertices at each boundary. Normals follow the field gradient, with a final check against the faces around each vertex. The WebAssembly build uses a fixed 64 MiB linear memory budget. JavaScript input and output arrays use additional memory.

## Reproduce the checks

After `./goose-shot setup`, run the native and WebAssembly checks from the repository root.

```sh
scripts/build tests/trace.goose build/mesh/trace
build/mesh/trace --allow-files . --allow-fork --
node tests/trace_mesh.mjs --rebuild
```

The Node check verifies vertex links, winding, normals, oval depth, the gap between four paws, a one-pixel tail, holes, disconnected masks and a four-megapixel stress case. Omit `--rebuild` to test the bundled module with Node alone. To regenerate the module after changing the solver, use the pinned compiler.

```sh
GOOSEW_DAEMON=0 .tools/goose-to-wasm-v2026.6-35/bin/goosew bench/trace_web.goose \
  --target wasm-direct --wasm-max-pages 1024 --wasm-fixed-regions -O2 -o docs/site/trace.wasm
```
