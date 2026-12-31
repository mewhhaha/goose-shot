// Run with Node alone, or add --rebuild to check the pinned compiler output.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { buildMesh, initMesh } from "../docs/site/trace-mesh.mjs";

const root = fileURLToPath(new URL("../", import.meta.url));
const bytes = readFileSync(root + "docs/site/trace.wasm");
if (process.argv.includes("--rebuild")) {
  mkdirSync(root + "build/mesh", { recursive: true });
  const dir = mkdtempSync(root + "build/mesh/test-");
  try {
    const out = dir + "/trace.wasm";
    const compiler = process.env.GOOSEW || root + ".tools/goose-to-wasm-v2026.6-35/bin/goosew";
    execFileSync(compiler, ["bench/trace_web.goose", "--target", "wasm-direct",
      "--wasm-max-pages", "1024", "--wasm-fixed-regions", "-O2", "-o", out],
      { cwd: root, env: { ...process.env, GOOSEW_DAEMON: "0" } });
    assert(readFileSync(out).equals(bytes), "Rebuild docs/site/trace.wasm");
  } finally {
    rmSync(dir, { recursive: true });
  }
}

// For each vertex, the oriented link must form a single cycle. This also
// detects a pinched vertex that an edge-count check alone would miss.
function closed({ positions: p, normals: n, indices: f }, euler) {
  assert(p instanceof Float32Array && n instanceof Float32Array && f instanceof Uint32Array);
  assert(p.length && n.length === p.length && p.length % 3 === 0 && f.length % 3 === 0);
  const links = Array.from({ length: p.length / 3 }, () => new Map());
  assert.equal(links.length - f.length / 6, euler);
  const max = [-Infinity, -Infinity, -Infinity], min = [Infinity, Infinity, Infinity];
  for (let i = 0; i < p.length; i++) {
    assert(Number.isFinite(p[i]));
    min[i % 3] = Math.min(min[i % 3], p[i]);
    max[i % 3] = Math.max(max[i % 3], p[i]);
    if (i % 3 === 0) assert(Math.abs(Math.hypot(n[i], n[i+1], n[i+2]) - 1) < 1e-5);
  }
  for (let i = 0; i < f.length; i += 3) {
    const a = 3*f[i], b = 3*f[i+1], c = 3*f[i+2];
    const x = p[b]-p[a], y = p[b+1]-p[a+1], z = p[b+2]-p[a+2];
    const u = p[c]-p[a], v = p[c+1]-p[a+1], w = p[c+2]-p[a+2];
    const nx = y*w-z*v, ny = z*u-x*w, nz = x*v-y*u;
    assert(nz*(p[a+2]+p[b+2]+p[c+2]) > 0, "zero area or inward winding");
    for (let k = 0; k < 3; k++) {
      const j = 3*f[i+k], next = f[i+(k+1)%3];
      assert(nx*n[j] + ny*n[j+1] + nz*n[j+2] > 0, "reversed normal");
      const link = links[f[i+k]];
      assert(!link.has(next), "repeated directed edge");
      link.set(next, f[i+(k+2)%3]);
    }
  }
  for (const link of links) {
    const first = link.keys().next().value;
    let j = first;
    do {
      assert(link.has(j), "open edge");
      const next = link.get(j);
      link.delete(j);
      j = next;
    } while (j !== first);
    assert(!link.size, "pinched vertex");
  }
  assert.equal(max[2], -min[2], "off-centre depth");
  return { min, max };
}

assert.throws(() => buildMesh(), /initMesh/);
await initMesh(bytes);
const single = Uint8Array.of(1);
for (const request of [
  [[], 1, 1, 1], [single, 2, 1, 1], [single, 1.5, 1, 1],
  [single, 1, 1, NaN], [single, 1, 1, 0], [single, 1, 1, 1, 0],
  [single, 1, 1, 1, 2.1], [single, 1, 1, 1, 1, 193], [single, 1, 1, 1, 1, 47],
  [Uint8Array.of(255), 1, 1, 1], [Uint8Array.of(0), 1, 1, 1],
]) assert.throws(() => buildMesh(...request), /mask|height|depth|resolution|silhouette/i);

// Cropped masks, isolated pixels, touching diagonals and holes.
closed(buildMesh(single, 1, 1, 1), 2);
for (let bits = 1; bits < 16; bits++) {
  const block = Uint8Array.from([0, 1, 2, 3], i => (bits >> i) & 1);
  closed(buildMesh(block, 2, 2, 1), 2);
}
closed(buildMesh(Uint8Array.of(1,0,1), 3, 1, 1), 4);
closed(buildMesh(Uint8Array.of(1,1,1,1,0,1,1,1,1), 3, 3, 1), 0);

// Removing this weak centre cell would punch a hole. All four of its
// side neighbours are occupied, with only a diagonal exit.
const notch = new Uint8Array(96*96);
for (let y = 0; y < 6; y++) for (let x = 0; x < 6; x++) {
  if (x < 2 && y < 2) continue;
  if (x >= 2 && x < 4 && y >= 2 && y < 4 && (x !== 2 || y !== 2)) continue;
  notch[y*96+x] = 1;
}
closed(buildMesh(notch, 96, 96, 1, 1, 48), 2);

// Off-centre ellipse. At height 2 m, image width is 3 m and the major
// diameter is 2.16 m. A flat slab would fail the quadratic depth check.
const w = 720, h = 480;
const oval = Uint8Array.from({ length: w*h }, (_, i) =>
  +((((i%w+.5)/w-.42)/.36)**2 + (((Math.floor(i/w)+.5)/h-.55)/.4)**2 <= 1));
const regular = buildMesh(oval, w, h, 2);
const { min, max } = closed(regular, 2);
assert(Math.abs(max[0]-.84) < .02 && Math.abs(min[0]+1.32) < .02);
assert(Math.abs(max[1]-.7) < .02 && Math.abs(min[1]+.9) < .02);
const p = regular.positions;
const depth2 = 1.5/(1/1.08**2 + 1/.8**2);
for (let i = 0; i < p.length; i += 3) {
  const value = ((p[i]+.24)/1.08)**2 + ((p[i+1]+.1)/.8)**2 + p[i+2]**2/depth2;
  assert(Math.abs(value-1) < .055);
}
const deep = buildMesh(oval, w, h, 2, 2);
assert.deepEqual(deep.indices, regular.indices);
p.forEach((v, i) => assert.equal(deep.positions[i], i%3 === 2 ? 2*v : v));
assert.deepEqual(buildMesh(oval, w, h, 2), regular);

// A cat profile with an ear, four paws and a narrow raised tail.
// Do not fill the space between the legs or detach the tip.
function cat() {
  const width = 1200, height = 600;
  const mask = new Uint8Array(width*height);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const body = ((x-590)/341)**2 + ((y-279)/124)**2 < 1;
    const head = ((x-932)/110)**2 + ((y-204)/91)**2 < 1;
    const ear = y > 45 && y < 160 && Math.abs(x-908) < .43*(y-45);
    const leg = y > 303 && y < 565 &&
      [328, 471, 734, 862].some(cx => Math.abs(x-cx) < 52-.12*(y-303));
    const tail = x > 49 && x < 272 && y === Math.floor(71+.76*x);
    mask[y*width+x] = +(body || head || ear || leg || tail);
  }
  let previous = 0;
  for (const detail of [48, 128, 192]) {
    const m = buildMesh(mask, width, height, 1, .9, detail);
    const { min, max } = closed(m, 2);
    assert(m.indices.length > previous);
    previous = m.indices.length;
    assert(min[0] < -.87 && max[2] > .16);
    let tailDepth = 0;
    for (let i = 0; i < m.positions.length; i += 3) {
      const x = m.positions[i], y = m.positions[i+1];
      assert(!(Math.abs(x) < .09 && y < -.25), "filled the belly gap");
      if (x < -.75) tailDepth = Math.max(tailDepth, m.positions[i+2]);
    }
    assert(tailDepth > 0 && tailDepth < .06, "lost the taper");
  }
}
cat();

// Exercise the upper input limit with a high-output checkerboard.
const stress = new Uint8Array(2048*2048);
const band = x => Math.floor((x+.5)*192/2048);
for (let i = 0; i < stress.length; i++) stress[i] = (band(i%2048) + band(i >> 11)) & 1;
const full = buildMesh(stress, 2048, 2048, 1, .25, 192);
assert.equal(full.positions.length / 3, 110592);
assert.equal(full.indices.length / 3, 293380);
await initMesh(Uint8Array.from(bytes).buffer);
assert.deepEqual(buildMesh(oval, w, h, 2), regular);
console.log("Trace mesh passed for an oval, a cat, thin strokes, holes, disconnected masks and bounded stress input");
