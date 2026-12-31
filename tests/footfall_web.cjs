// Exercise a single instance across animals, gaits, leads and random seeks.
// sample([time, animal, gait, lead_left, strength, brace, impact, hit_time])
// returns one array per callback, indexed by joint, socket or leg.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const wasm = new WebAssembly.Module(fs.readFileSync(path.join(__dirname, "../docs/site/footfall.wasm")));
const goose = {};
for (const { module, name } of WebAssembly.Module.imports(wasm)) {
  if (module === "goose") goose[name] = () => assert.fail("unexpected goose." + name);
}

let bones, sockets, contacts, effort;
function write(rows, id, row, count, width) {
  assert(Number.isInteger(id) && id >= 0 && id < count && !rows[id]);
  assert(row.length === width && row.every(Number.isFinite));
  rows[id] = row;
}
const { memory, pose, _start } = new WebAssembly.Instance(wasm, {
  goose,
  env: {
    bone(id, ...row) { write(bones, id, row, 25, 7); },
    socket(id, ...row) { write(sockets, id, row, 3, 4); },
    contact(id, ...row) { write(contacts, id, row, 4, 6); },
    effort(...row) {
      assert(!effort && row.length === 8 && row.every(Number.isFinite));
      effort = row;
    },
  },
}).exports;
_start();

function sample(args) {
  bones = [];
  sockets = [];
  contacts = [];
  effort = null;
  const activation = pose(...args);
  assert(activation >= 0 && activation <= 1 && effort, "failed to pose " + args);
  assert.equal(Object.keys(bones).length, 25);
  assert.equal(Object.keys(sockets).length, args[1] === 2 ? 3 : 2);
  assert(sockets[0] && sockets[1]);
  assert.equal(Object.keys(contacts).length, 4);
  return { bones, sockets, contacts, effort, activation };
}
module.exports = { sample };

if (require.main === module) {
  const defaults = [1, 0, 0, 0, 1, 0.4, 0, 1.5];
  const invalid = [[-0.1, 4.1], [-1, 0.5, 3], [-1, 2.5, 4], [-1, 0.5, 2],
                   [0.19, 2.01], [-0.1, 1.1], [-1.1, 1.1], [-0.1, 4.1]];
  bones = [];
  sockets = [];
  contacts = [];
  invalid.forEach((bad, i) => {
    for (const value of [...bad, NaN, -Infinity, Infinity]) {
      const args = defaults.slice();
      args[i] = value;
      assert.equal(pose(...args), -1);
    }
  });
  assert(!bones.length && !sockets.length && !contacts.length && !effort, "bad controls emitted pose data");

  // Reversing the leading foreleg mirrors the foot schedule about X.
  for (let animal = 0; animal < 3; animal++) {
    for (let f = 0; f <= 240; f++) {
      const right = sample([f / 60, animal, 3, 0, 1, 0.4, 0, 1.5]);
      const left = sample([f / 60, animal, 3, 1, 1, 0.4, 0, 1.5]);
      assert.deepEqual(right.effort, left.effort);
      right.contacts.forEach(([planted, load, x, y, z], i) => {
        assert.deepEqual(left.contacts[i ^ 1].slice(0, 5), [planted, load, -x, y, z]);
      });
    }
  }
  // With a weak motor the upward impulse would pull a paw off the floor.
  const limit = sample([1.55, 0, 1, 0, 0.2, 0, -1, 1.5]);
  assert.equal(limit.effort[7], 1);
  assert.equal(limit.activation, 1);
  assert(limit.effort[3] < 0 && limit.contacts.every(c => c[5] < 1e-5));

  const requests = JSON.parse(fs.readFileSync(0, "utf8"));
  const samples = requests.map(sample);
  for (let i = requests.length - 1; i >= 0; i -= 11) {
    assert.deepEqual(sample(requests[i]), samples[i]);
  }
  const pages = memory.buffer.byteLength / 65536;
  assert(pages <= 128);
  assert.throws(() => memory.grow(129 - pages), RangeError);
  process.stdout.write(JSON.stringify(samples));
}
