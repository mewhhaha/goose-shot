// Exercise the actual browser loader and writer against independently
// collected WebAssembly callbacks, including the densely sampled keys.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {pathToFileURL} = require("node:url");
const {sample} = require("./footfall_web.cjs");
const {checkStrides} = require("./footfall_strides.cjs");

const folder = process.argv[2];
const file = name => path.join(folder, name);
const read = name => fs.readFileSync(file(name));
const binary = fs.readFileSync("docs/site/footfall.wasm");

function check(data, model, params, step, frames) {
  const size = data.readUInt32LE(12);
  const doc = JSON.parse(data.subarray(20, 20+size));
  const [clip] = doc.animations;
  const count = 240*step+1;
  assert.equal(clip.name, "Footfall");
  assert.equal(data.readUInt32LE(8), data.length);
  assert.equal(data.readUInt32LE(20+size), data.length-28-size);
  assert.deepEqual(clip.extras.gooseShot, {film:"rig/footfall", ...params,
    ...step > 1 ? {animation_substeps:step} : {}});
  const base = doc.bufferViews[doc.accessors[clip.samplers[0].input].bufferView].byteOffset;
  assert(data.subarray(28+size,28+size+base).equals(Buffer.from(model.bytes.subarray(0,base))));
  assert.deepEqual(doc.nodes.map(n => n.name), model.doc.nodes.map(n => n.name));
  assert.deepEqual(doc.skins, model.doc.skins);
  // Dense sampling moves the embedded image past a longer animation.
  assert.deepEqual(doc.images, model.doc.images);
  const surface = doc.meshes[doc.nodes.find(n => n.name === "Coat").mesh].primitives[0];
  assert(Number.isInteger(surface.attributes.TEXCOORD_0));
  const paint = doc.materials[surface.material].pbrMetallicRoughness.baseColorTexture;
  const image = doc.images[doc.textures[paint.index].source];
  assert.equal(image.mimeType, "image/png");
  const before = model.doc.bufferViews[image.bufferView], after = doc.bufferViews[image.bufferView];
  const start = 28+size+after.byteOffset;
  assert(data.subarray(start, start+after.byteLength).equals(
    Buffer.from(model.bytes.subarray(before.byteOffset, before.byteOffset+before.byteLength))));
  for (const part of ["Ear", "Orbit"]) {
    assert(doc.nodes.find(n => n.name === part+"L").translation[0] > 0);
    assert(doc.nodes.find(n => n.name === part+"R").translation[0] < 0);
  }
  function track(id) {
    const a = doc.accessors[id], view = doc.bufferViews[a.bufferView];
    assert.equal(a.count, count);
    assert.equal(a.componentType, 5126);
    return new Float32Array(data.buffer, data.byteOffset+28+size+view.byteOffset, view.byteLength/4);
  }
  const channels = new Map();
  for (const {sampler, target} of clip.channels) {
    const {input, output, interpolation} = clip.samplers[sampler];
    assert.equal(interpolation, "LINEAR");
    const times = track(input);
    for (let k=0; k<count; k++) assert(Math.abs(times[k]-k/(60*step)) < 2e-7);
    const values = track(output);
    const first = doc.nodes[target.node][target.path];
    assert(first.every((v, j) => v === values[j]));
    channels.set(target.node + "/" + target.path, values);
  }
  function verify(id, key, k, row) {
    const values = channels.get(id + "/" + key);
    const n = row.length;
    const a = values ? values.subarray(k*n, k*n+n) : doc.nodes[id][key];
    const sign = n === 4 && row.reduce((sum,v,j) => sum + v*a[j],0) < 0 ? -1 : 1;
    if (!row.every((v,j) => Math.abs(v-sign*a[j]) < 2e-6))
      assert.fail(doc.nodes[id].name + " " + key + " at sample " + k);
  }
  const mirrors = doc.skins[0].joints;
  const socketIds = model.sockets.map(node => model.nodes.indexOf(node));
  for (let k=0; k<count; k++) {
    const raw = sample([k/(60*step), ...Object.values(params)]);
    raw.bones.forEach((v,i) => {
      for (const id of [i, mirrors[i]]) {
        verify(id, "translation", k, v.slice(0,3));
        verify(id, "rotation", k, v.slice(3));
      }
    });
    raw.sockets.forEach((q,i) => verify(socketIds[i], "rotation", k, q));
    // Check blinking against playback, including times between normal keys.
    model.update(k/(60*step));
    for (const {target:{node, path}} of clip.channels)
      if (node >= 25 && !mirrors.includes(node) && !socketIds.includes(node))
        verify(node, path, k, model.nodes[node][path]);
    if (k % step === 0) {
      const row = frames[k/step];
      const expected = [k/step, k/(60*step), ...raw.effort, raw.activation, ...raw.contacts.flat()];
      assert.equal(row.length, expected.length);
      assert(row.every((v, j) => v === expected[j]));
    }
  }
}

function checkToeContacts(rig, params, frames) {
  // Relate the CSV's world-space targets to the toe at the front of
  // each sole. Check both leads and the response to a timed impact.
  const raised = new Set();
  for (const [k, row] of frames.entries()) {
    const {model} = rig.seek(k/60, params);
    for (let leg = 0; leg < 4; leg++) {
      const field = 11 + leg*6;
      if (!row[field]) continue;
      const m = model.bones[12 + leg*4].world;
      const sole = 1.4*.085, toe = 1.4*(leg < 2 ? .05730 : .05168);
      for (let axis = 0; axis < 3; axis++) {
        const point = m[12+axis] - sole*m[4+axis] + toe*m[8+axis];
        assert(Math.abs(point-row[field+2+axis]) < .00002, "toe " + leg + " at " + k);
      }
      if (m[13]-sole*m[5] > .002) raised.add(leg);
    }
  }
  assert.equal(raised.size, 4);
}

async function main() {
  const api = await import(pathToFileURL(file("footfall-model.js")).href);
  const {animals, defaults, samples, csv, bindRig, command, clipName} = api;
  const originals = animals.map(name => read(name+".glb"));
  const files = originals.map(d => Uint8Array.from(d).buffer);
  const rig = await bindRig(files, binary);
  // The shadow uses each model's sole offset, in metres below the foot joint.
  for (const [i, model] of rig.models.entries()) {
    const [front, back] = [[.0198, .0198], [.015, .020], [.119, .119]][i];
    for (const [leg, y] of [front, front, back, back].entries())
      assert(Math.abs(model.soles[leg] + y) < 1e-6);
  }
  // Match the endpoints used to draw each dimension on the actual skin.
  const {measure} = await import(pathToFileURL(file("footfall-marks.js")).href);
  const reports = JSON.parse(fs.readFileSync("docs/site/footfall-reference.json"));
  checkStrides(reports);
  // A GLB can start or end inside a larger packet. The live overlay
  // must use the accessor's own extent and the file's alignment.
  const packets = originals.map((glb, i) => Buffer.concat([
    Buffer.alloc(i, 73), glb, Buffer.alloc(i === 1 ? 0 : 1, 41)
  ]));
  const before = packets.map(p => Buffer.from(p));
  const wrapped = await bindRig(packets.map((p,i) => p.subarray(i, i+originals[i].length)), binary);
  // Follow the skinned toe, including the mirrored reach.
  const h = reports[0].withers_m;
  for (const lead_left of [0, 1]) {
    const settings = {...defaults, animal:0, gait:3, lead_left};
    function drop(key) {
      const {model} = rig.seek(key/60, settings);
      return measure(model, "paw_drop", lead_left).value/h;
    }
    assert(drop(5) > .26 && drop(8) < .14, "second forepaw must hang then extend");
  }
  for (const [animal, report] of reports.entries()) {
    const settings = {...defaults, animal, lead_left: +report.lead_left};
    for (const row of report.comparison) {
      const {model} = rig.seek(row.key/60, settings);
      const actual = measure(model, row.field, report.lead_left);
      const other = wrapped.seek(row.key/60, settings).model;
      assert.deepEqual(measure(other, row.field, report.lead_left), actual);
      const {base, tip, horizontal, value} = actual;
      const span = horizontal ? tip[0]-base[0] : Math.hypot(tip[0]-base[0], tip[1]-base[1]);
      assert(Math.abs(span - Math.abs(value)) < 1e-6);
      assert(Math.abs(value/report.withers_m - row.skin_h) < .00015,
             report.animal + " " + row.field + " at " + row.key);
    }
  }
  const cases = [
    ...animals.map((name, animal) => ({animal, lead_left: +(animal===1)})),
    {gait:0, animal:1}, {gait:1, impact:.8, strength:.5, brace:.15},
    {gait:2, animal:1, impact:-1, strength:.7, hit_time:.7},
    {animal:2, lead_left:1, strength:1.55, impact:.8, hit_time:.61},
  ];
  for (const [i, take] of cases.entries()) {
    const params = Object.freeze({...defaults, ...take});
    const rows = csv(samples(rig, params)).trim().split("\r\n");
    assert.equal(rows.shift().split(",").length,35);
    const frames = rows.map(row => row.split(",").map(Number));
    assert.equal(frames.length,241);
    if (params.animal === 2 && params.gait === 3) checkToeContacts(rig, params, frames);
    const model = rig.models[params.animal];
    for (const key of [240, 191.5, 98, 53, 0]) {
      const live = rig.seek(key/60, params);
      assert.equal(live.model, model);
      assert(model.palette.every(Number.isFinite));
      const raw = sample([key/60, ...Object.values(params)]);
      assert.equal(live.activation,raw.activation);
      assert.deepEqual(model.bones.map(b => [...b.translation,...b.rotation]),raw.bones);
      assert.deepEqual(model.sockets.map(n => n.rotation),raw.sockets);
    }
    for (const step of i < 3 || i === cases.length-1 ? [1,8] : [1]) {
      const args = command(params,step).split(" ");
      assert.deepEqual(args.slice(0,2), ["./goose-shot","rig/footfall"]);
      for (const [key,value] of Object.entries(params)) assert(args.includes(key+"="+value));
      assert(args.includes("stage=0"));
      assert.equal(args.includes("--animation-substeps"), step === 8);
      assert.equal(args[args.length-1],"build/"+clipName(params)+".glb");
      // A seek or a model switch during a long bake must not change its keys.
      const bytes = await rig.download(params,step,progress => {
        assert(progress>0 && progress<1);
        rig.seek(4-progress, {...defaults, animal:(params.animal+1)%3});
      });
      const data = Buffer.from(bytes);
      check(data, model, params, step, frames);
      if (i<3) assert(data.equals(Buffer.from(wrapped.bake(params,step))));
      if (i===0) assert(data.equals(Buffer.from(rig.bake(params,step))));
      if (i<3 && step===1) fs.writeFileSync(file(animals[i]+"-run.glb"),data);
    }
  }
  files.forEach((buffer,i) => assert(Buffer.from(buffer).equals(originals[i])));
  packets.forEach((packet,i) => assert(packet.equals(before[i])));
  console.log("Footfall downloads passed for all three animals at 60 and 480 Hz, four gaits and both leads");
}
main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
