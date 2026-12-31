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
