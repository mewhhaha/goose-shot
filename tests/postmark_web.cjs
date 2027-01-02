// Exercise the site's ABI in one instance, including seeks between builds.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { pathToFileURL } = require("node:url");
const binary = fs.readFileSync("docs/site/postmark.wasm");
const wasm = new WebAssembly.Module(binary);
const goose = {};
for (const { module, name } of WebAssembly.Module.imports(wasm)) {
  if (module === "goose") goose[name] = () => assert.fail("unexpected goose." + name);
}
let bones, effort;
const { memory, pose, _start } = new WebAssembly.Instance(wasm, {
  goose,
  env: {
    bone(id, ...local) {
      assert(Number.isInteger(id) && id >= 0 && !bones[id]);
      assert(local.length === 7 && local.every(Number.isFinite));
      bones[id] = local;
    },
    effort(...trace) {
      assert(!effort && trace.length === 4 && trace.every(Number.isFinite));
      effort = trace;
    },
  },
}).exports;
_start();

// Reject bad input before either callback, including fractional body selectors.
const defaults = [1, 0, 1, 0.4, 0, 0, 1.28];
const invalid = [[-0.1, 3.1], [-1, 0.5, 2], [0.19, 2.01], [-0.1, 1.1],
                 [-0.1, 0.51], [-1.1, 1.1], [-0.1, 3.1]];
bones = [];
invalid.forEach((bad, i) => {
  for (const value of [...bad, NaN, -Infinity, Infinity]) {
    const args = defaults.slice();
    args[i] = value;
    assert.equal(pose(...args), -1);
  }
});
assert(!bones.length && !effort, "invalid controls emitted pose data");

function sample(args) {
  bones = [];
  effort = null;
  const sleeve = pose(...args);
  assert(effort && sleeve >= 0 && sleeve <= 1);
  return { bones, effort, sleeve };
}

// Exact frame seeks must retain the GLB's jaw, blinking and dialogue
// alongside the live body. Read the original keys without interpolation.
function checkFace(model, frame) {
  const clip = model.doc.animations[0];
  const mirrors = model.doc.skins[0].joints;
  for (const { target, sampler } of clip.channels) {
    const { node, path } = target;
    if (mirrors.includes(node) || (node < model.bones.length && node !== 3)) continue;
    const { width, offset } = model.attribute(clip.samplers[sampler].output);
    const start = model.bytes.byteOffset + offset + frame * width * 4;
    const key = new Float32Array(model.bytes.buffer, start, width);
    const live = model.nodes[node][path];
    const flip = width === 4 && key.reduce((dot, v, j) => dot + v * live[j], 0) < 0;
    assert(key.every((v, j) => Math.abs(live[j] - (flip ? -v : v)) < 1e-5),
           model.nodes[node].name + " " + path + " f" + frame);
  }
}

async function downloads(tmp, bakes) {
  // Treat the exact browser source as ESM even on Node versions which
  // otherwise classify a .js file in this checkout as CommonJS.
  const source = path.join(tmp, "postmark-model.mjs");
  fs.copyFileSync("docs/site/postmark-model.js", source);
  fs.copyFileSync("docs/site/goose-glb.mjs", path.join(tmp, "goose-glb.mjs"));
  const { bindRig } = await import(pathToFileURL(source).href);
  const originals = ["compact.glb", "tall.glb"].map(name => fs.readFileSync(path.join(tmp, name)));
  const files = originals.map(bytes => Uint8Array.from(bytes).buffer);
  const rig = await bindRig(files, binary);
  for (const [name, params] of Object.entries(bakes)) {
    Object.freeze(params);
    // Seek backwards before baking forwards. The download must start at
    // frame zero independently of the selected still and previous build.
    for (let frame = 180; frame >= 0; --frame) {
      const t = frame / 60;
      const expected = sample([t, ...Object.values(params)]);
      const p = rig.seek(t, params);
      assert(p.model === rig.models[params.tall]);
      assert.equal(p.tone, expected.sleeve);
      assert.deepEqual([p.shoulder, p.elbow, p.activation, p.clearance], expected.effort);
      expected.bones.forEach((v, i) => {
        const node = p.model.bones[i];
        assert.deepEqual([...node.translation, ...node.rotation], v, name + " f" + frame + " " + node.name);
      });
      checkFace(p.model, frame);
      assert(p.model.palette.every(Number.isFinite));
      if (frame === 86 && name === "yield") assert.equal(Math.round(p.height * 100), 21);
      if (frame === 86 && name === "resist") assert.equal(Math.round(p.height * 100), 39);
      if (frame === 77 && name === "upward") assert(p.clearance > 0.35);
    }
    rig.seek(77 / 60, params);
    const baked = rig.bake(params);
    fs.writeFileSync(path.join(tmp, name + ".glb"), baked);
    assert(Buffer.from(baked).equals(Buffer.from(rig.bake(params))), name + " repeated download");
  }
  files.forEach((file, i) => assert(Buffer.from(file).equals(originals[i]), "modified source GLB"));
}

const { requests, bakes } = JSON.parse(fs.readFileSync(0, "utf8"));
const samples = requests.map(sample);
const pages = memory.buffer.byteLength / 65536;
assert(pages <= 128);
assert.throws(() => memory.grow(129 - pages), RangeError);
downloads(process.argv[2], bakes).then(() => process.stdout.write(JSON.stringify(samples))).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
