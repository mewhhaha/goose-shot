// Pass the bundled trace.wasm bytes. No network access or DOM is required.
let inflate;

export async function initMesh(bytes) {
  const wasm = await WebAssembly.compile(bytes);
  const goose = {};
  for (const { module, name } of WebAssembly.Module.imports(wasm)) {
    if (module === "goose") goose[name] = () => { throw new Error("Trace failed in " + name); };
  }
  let source, result;
  const { exports } = new WebAssembly.Instance(wasm, {
    goose,
    env: {
      pixel(i) { return source[i]; },
      allocate(vertices, faces) {
        result = {
          positions: new Float32Array(3 * vertices),
          normals: new Float32Array(3 * vertices),
          indices: new Uint32Array(3 * faces),
        };
      },
      vertex(i, x, y, z, nx, ny, nz) {
        const { positions, normals } = result;
        const j = 3 * i;
        positions[j] = x; positions[j + 1] = y; positions[j + 2] = z;
        normals[j] = nx; normals[j + 1] = ny; normals[j + 2] = nz;
      },
      triangle(i, a, b, c) {
        const j = 3 * i;
        result.indices[j] = a; result.indices[j + 1] = b; result.indices[j + 2] = c;
      },
    },
  });
  exports._start();
  inflate = (mask, width, height, heightM, depth, resolution) => {
    source = mask;
    try {
      const code = exports.inflate(width, height, heightM, depth, resolution);
      if (code === -2) throw new RangeError("Mask values must be 0 or 1");
      if (code === -3) throw new RangeError("The silhouette is empty");
      if (code || !result) throw new RangeError("Invalid silhouette parameters");
      return result;
    } finally {
      source = result = undefined;
    }
  };
}

// A source pixel at centre (u, v) maps to ((u-.5)*width/height, .5-v)*heightM.
// Results are independent of Wasm memory and remain valid on the next call.
export function buildMesh(mask, width, height, heightM, depth = 1, resolution = 128) {
  if (!inflate) throw new Error("Call await initMesh(bytes) before buildMesh");
  if (!(mask instanceof Uint8Array)) throw new TypeError("Expected a binary Uint8Array mask");
  if (![width, height].every(n => Number.isInteger(n) && n > 0 && n <= 4096) ||
      width * height > 4194304 || mask.length !== width * height)
    throw new RangeError("Invalid mask dimensions or length");
  if (!Number.isFinite(heightM) || heightM < 0.0001 || heightM > 10000)
    throw new RangeError("Image height in metres must be between 0.0001 and 10000");
  if (!Number.isFinite(depth) || depth < 0.25 || depth > 2)
    throw new RangeError("Depth must be between 0.25 and 2");
  if (!Number.isInteger(resolution) || resolution < 48 || resolution > 192)
    throw new RangeError("Resolution must be an integer between 48 and 192");
  return inflate(mask, width, height, heightM, depth, resolution);
}
