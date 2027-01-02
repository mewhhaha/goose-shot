// Exercise the dependency-free writer with a rig, sparse morphs and two takes.
// --native also asks the same importer used by films to sample the result.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {createGLB, openGLB} from '../docs/site/goose-glb.mjs'

const f32 = (...v) => Float32Array.of(...v)
const graph = () => ({asset: {version: '2.0'}, scene: 0, scenes: [{nodes: []}], nodes: [], meshes: []})
const doc = graph()
const writer = createGLB(doc)
const mesh = writer.node(null, {name: 'Sail λ', mesh: 0})
const joint = writer.node(null, {name: 'Mast'})
const tip = writer.node(joint, {name: 'Tip', translation: [0, 1, 0]})
assert.deepEqual(doc.nodes[joint].children, [tip])
const indices = Uint16Array.of(42, 0, 1, 2, 0, 2, 3, 42).subarray(1, 7)
const streams = {
  POSITION: f32(-1,-1,0, 1,-1,0, 1,1,0, -1,1,0),
  NORMAL: f32(0,0,1, 0,0,1, 0,0,1, 0,0,1),
  TANGENT: f32(1,0,0,1, 1,0,0,1, 1,0,0,1, 1,0,0,1),
  TEXCOORD_0: f32(0,0, 1,0, 1,1, 0,1),
  COLOR_0: Uint8Array.of(255,0,0,255, 0,255,0,255, 0,0,255,255, 255,255,255,255),
  JOINTS_0: new Uint8Array(16),
  WEIGHTS_0: Uint16Array.of(65535,0,0,0, 65535,0,0,0, 65535,0,0,0, 65535,0,0,0)
}
const face = writer.primitive(streams, indices)
const delta = new Float32Array(12)
delta[8] = .5
writer.morph(face, {POSITION: delta, NORMAL: new Float32Array(12), TANGENT: new Float32Array(12)}, true)
doc.meshes.push({primitives: [face], weights: [0]})
doc.nodes[mesh].skin = writer.skin(Uint16Array.of(joint), f32(1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1), {skeleton: joint})
assert.deepEqual(doc.skins[0].joints, [joint])
for (const name of ['TEXCOORD_1', 'TEXCOORD_2'])
  face.attributes[name] = writer.accessor(streams.TEXCOORD_0, 'VEC2', {target: 34962, key: 'uv'})
assert.notEqual(doc.accessors[face.attributes.TEXCOORD_1].bufferView,
                doc.accessors[face.attributes.TEXCOORD_2].bufferView)
const prefix = writer.binary()
const take = createGLB(doc, prefix)
doc.animations = []
for (const name of ['Swell', 'Calm']) {
  const clip = {name, samplers: [], channels: []}
  const input = take.times(f32(0, .5, 1), 'clock')
  const weight = take.accessor(f32(0, name === 'Swell' ? 1 : .25, 0), 'SCALAR', {key: 'weight'})
  const translation = take.accessor(f32(0,0,0, .125,0,0, 0,0,0), 'VEC3', {key: 'root'})
  take.channel(clip, mesh, 'weights', input, weight)
  take.channel(clip, joint, 'translation', input, translation, 'STEP')
  doc.animations.push(clip)
}

const output = take.finish()
const reader = openGLB(output)
for (const [name,data] of Object.entries(streams))
  assert.deepEqual(reader.accessor(face.attributes[name]), data)
assert.deepEqual(reader.accessor(face.indices), indices)
assert.deepEqual(reader.accessor(face.targets[0].POSITION), delta)
for (const name of ['NORMAL','TANGENT'])
  assert.deepEqual(reader.accessor(face.targets[0][name]), new Float32Array(12))
for (const [i,clip] of reader.json.animations.entries()) {
  const {input,output} = clip.samplers[0]
  assert.deepEqual(reader.accessor(input), f32(0,.5,1))
  assert.deepEqual(reader.accessor(output), f32(0,i ? .25 : 1,0))
}
const bytes = Buffer.from(output)
assert.equal(bytes.readUInt32LE(0), 0x46546c67)
assert.equal(bytes.readUInt32LE(4), 2)
assert.equal(bytes.readUInt32LE(8), bytes.length)
const end = 20 + bytes.readUInt32LE(12)
assert.equal(bytes.readUInt32LE(16), 0x4e4f534a)
assert.equal(bytes.readUInt32LE(end), take.size)
assert.equal(bytes.readUInt32LE(end + 4), 0x004e4942)
const saved = JSON.parse(bytes.subarray(20, end))
assert.equal(saved.nodes[mesh].name, 'Sail λ')
assert.equal(saved.buffers[0].byteLength, bytes.length - end - 8)
const bin = bytes.subarray(end + 8)
assert.deepEqual(bin.subarray(0, prefix.length), Buffer.from(prefix))
for (const v of saved.bufferViews) {
  assert.equal(v.byteOffset % 4, 0)
  assert(v.byteOffset + v.byteLength <= bin.length)
}
const start = i => saved.bufferViews[i].byteOffset
const at = i => start(saved.accessors[i].bufferView)
assert.equal(bin.readUInt16LE(at(face.indices)), 0)
assert.equal(bin.readUInt16LE(at(face.indices) + 10), 3)
assert.equal(saved.accessors[face.attributes.WEIGHTS_0].normalized, true)
assert.equal(saved.accessors[face.attributes.JOINTS_0].normalized, undefined)
assert.equal(saved.accessors[face.attributes.COLOR_0].normalized, true)
const target = face.targets[0]
const position = saved.accessors[target.POSITION]
assert.deepEqual(position.max, [0, 0, .5])
assert.deepEqual(position.min, [0, 0, 0])
assert.equal(position.sparse.indices.componentType, 5121)
assert.equal(position.sparse.count, 1)
assert.deepEqual([...bin.subarray(start(position.sparse.indices.bufferView),
                                  start(position.sparse.indices.bufferView) + 4)], [2,0,0,0])
assert.equal(bin.readFloatLE(start(position.sparse.values.bufferView) + 8), .5)
for (const id of [target.NORMAL, target.TANGENT]) {
  const a = saved.accessors[id]
  assert.equal(a.type, 'VEC3')
  assert(!('sparse' in a || 'bufferView' in a))
}
const [a, b] = saved.animations.map(x => x.samplers)
assert.equal(at(a[0].input), at(b[0].input))
assert.equal(at(a[1].output), at(b[1].output))
assert.notEqual(at(a[0].output), at(b[0].output))
assert.equal(bin.readFloatLE(at(b[0].output) + 4), .25)
assert.deepEqual(take.finish(), output)

const bad = createGLB(graph())
const partial = {...streams}
delete partial.JOINTS_0
assert.throws(() => bad.primitive(partial, indices), /JOINTS_0/)
assert.throws(() => bad.accessor(indices, 'SCALAR', {target: 34963, normalized: true}), /index/)
const unbounded = take.accessor(f32(0, .5, 1), 'SCALAR')
assert.throws(() => take.channel({channels: []}, mesh, 'weights', unbounded, a[0].output), /sampler/)
assert.throws(() => bad.times(f32(-1, 1)), /nonnegative/)
assert.throws(() => bad.times(f32(1, 1 + 1e-10)), /increase/)
assert.throws(() => bad.accessor(f32(NaN), 'SCALAR'), /nonfinite/)
assert.throws(() => bad.accessor(f32(Infinity), 'SCALAR', {bounds: true}), /nonfinite/)
assert.throws(() => bad.accessor(f32(0,1), 'VEC3'), /size/)
assert.throws(() => bad.accessor(new Float64Array(2), 'VEC2'), /typed array/)
assert.throws(() => bad.accessor(f32(2), 'SCALAR', {normalized: true}), /normalize/)
assert.throws(() => bad.primitive(streams, Uint32Array.of(1,2,4)), /index/)
assert.throws(() => bad.primitive({...streams, NORMAL: f32(1,2,3)}, indices), /NORMAL/)
assert.throws(() => bad.skin([1], new Float32Array(16)), /joint/)
assert.throws(() => createGLB(saved, bin.subarray(0, bin.length - 1)), /embedded buffer/)
assert.throws(() => createGLB({...saved, buffers: [{uri: 'external.bin', byteLength: bin.length}]}, bin), /embedded/)
assert.throws(() => take.channel(doc.animations[0], mesh, 'weights', a[0].input, a[0].output), /channel/)
assert.throws(() => take.channel({channels: []}, mesh, 'weights', a[0].input, a[0].output, 'CUBICSPLINE'), /length/)
assert.throws(() => take.morph(face, {TANGENT: new Float32Array(16)}), /match/)
for (const [n, expected] of [[256,5121], [257,5123], [65536,5123], [65537,5125]]) {
  const values = new Float32Array(n)
  values[n-1] = -3
  const g = graph(), w = createGLB(g)
  const id = w.accessor(values, 'SCALAR', {sparse: true})
  assert.equal(g.accessors[id].sparse.indices.componentType, expected)
  if (n > 256)
    assert.throws(() => w.accessor(values, 'SCALAR', {sparse: {indices: Uint8Array}}), /overflows/)
  const dense = w.accessor(values.fill(-3), 'SCALAR', {sparse: true})
  assert.equal(g.accessors[dense].sparse, undefined)
}

mkdirSync('build/portable', {recursive: true})
const file = 'build/portable/sail.glb'
writeFileSync(file, output)
if (process.argv.includes('--native')) {
  for (const [i, name] of ['Swell', 'Calm'].entries()) {
    const path = 'build/portable/' + name + '.glb'
    execFileSync('build/tests/orbit', ['--allow-files', '.', '--allow-fork', '--',
      '--input', file, '--clip', String(i), '--at', 'f12', '--export', path])
    const pose = readFileSync(path)
    const off = 20 + pose.readUInt32LE(12)
    const d = JSON.parse(pose.subarray(20, off))
    const p = d.accessors[d.meshes[0].primitives[0].attributes.POSITION]
    assert.equal(p.max[2], i === 0 ? .5 : .125)
    assert.equal(p.min[0], -.875)
  }
}
console.log('Portable GLB alignment, shared streams, sparse targets, skins and keyed takes passed')
