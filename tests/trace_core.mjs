import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {inflateSync} from 'node:zlib'
import {buildModel, createProject, exportGLB, initTrace, parseProject, poseModel, samplePose,
        segment, serializeProject, setPose, suggestRig, trackClip} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'

const width = 192, height = 112
const close = (x, y, e = 1e-6) => assert(Math.abs(x - y) <= e, x + ' differs from ' + y)
function frame(offset = 0, alpha = false) {
  const data = new Uint8ClampedArray(width * height * 4)
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const u = x - offset
    const inside = u >= 22 && u < 158 && y >= 32 && y < 80
    const intensity = 60 + ((u * 739 + y * 457 + u * y) % 160)
    data.set(inside ? [intensity, 42, intensity, 255] : [0, 245, 0, alpha ? 0 : 255], 4 * (y * width + x))
  }
  return {width, height, data}
}
const joint = (name, parent, x, y, z = 0) => ({name, parent, x: x / width, y: y / height, z})
const pose = (p, t) => samplePose(p, t).points
function checkLengths(p, t) {
  const q = pose(p, t)
  for (const [i, {parent: j, x, y}] of p.joints.entries()) {
    if (j < 0) continue
    const d = Math.hypot((q[i][0] - q[j][0]) * width, (q[i][1] - q[j][1]) * height)
    close(d, Math.hypot((x - p.joints[j].x) * width, (y - p.joints[j].y) * height))
  }
}
function unpack(bytes) {
  const b = Buffer.from(bytes)
  assert.equal(b.toString('ascii', 0, 4), 'glTF')
  assert.equal(b.readUInt32LE(4), 2)
  assert.equal(b.readUInt32LE(8), b.length)
  const size = b.readUInt32LE(12)
  const doc = JSON.parse(b.subarray(20, 20 + size).toString())
  const bin = b.subarray(size + 28)
  assert.equal(doc.buffers[0].byteLength, bin.length)
  for (const v of doc.bufferViews) {
    assert.equal(v.byteOffset % 4, 0)
    assert(v.byteOffset + v.byteLength <= bin.length)
  }
  return {doc, bin}
}

await initTrace(readFileSync('docs/site/trace.wasm'))
const p = createProject(frame())
assert.deepEqual(p.mask, segment(frame(0, true)))
assert.equal(p.mask.reduce((a, b) => a + b), 136 * 48)
assert(suggestRig(p).length >= 3)
assert.throws(() => suggestRig({...p, mask: new Uint8Array(width * height)}))
assert.throws(() => segment(frame(), {threshold: NaN}))
assert.throws(() => createProject({...frame(), width: 10}))
const empty = createProject(frame(), {threshold: 255})
assert.throws(() => buildModel(empty))
assert.deepEqual(parseProject(serializeProject(empty)), empty)
const full = {...p, mask: new Uint8Array(width * height).fill(1)}
assert.deepEqual(parseProject(serializeProject(full)), full)
const rigid = unpack(exportGLB(buildModel(p), p)).doc
assert(!rigid.animations && !rigid.skins)
p.joints = [joint('Hip', -1, 45, 50)]
assert.equal(unpack(exportGLB(buildModel(p), p)).doc.skins[0].joints.length, 1)
p.joints.push(joint('Knee', 0, 85, 55, .01), joint('Toe', 1, 125, 50, .03),
              joint('Tail', 0, 30, 66), joint('Other', -1, 140, 62))
const q = pose(p, 0)
q[2] = [95 / width, 87 / height]
const a = setPose(p, 1, q, {pin: 2})
close(a.points[2][0], q[2][0], 1e-5)
close(a.points[2][1], q[2][1], 1e-5)
for (const i of [0, 3, 4]) {
  close(a.points[i][0], q[i][0]); close(a.points[i][1], q[i][1])
}
const moved = pose(p, 1)
moved[0][0] += .2
const b = setPose(p, 2, moved, {pin: 0})
close(b.points[2][0] - a.points[2][0], .2)
close(b.points[4][0], a.points[4][0])
const far = pose(p, 2)
far[2] = [1, 1]
setPose(p, 3, far, {pin: 2})
for (let i = 0; i <= 90; i++) checkLengths(p, i / 30)
const text = serializeProject({...p, url: 'secret', file: 'private'})
assert(!/secret|private|data:image/.test(text))
assert.deepEqual(parseProject(text), p)
for (const mutate of [
  d => d.runs.push(-1), d => d.runs = [99999999], d => d.poses[0].points[1][0] += .1,
  d => d.poses[0].confidence[0] = 2, d => d.poses.reverse(), d => d.joints[1].parent = 2,
  d => d.joints[2] = {...d.joints[1], parent: 1}, d => d.heightM = 0,
  d => d.width = 20000, d => d.resolution = 49.5, d => d.version = 2
]) {
  const bad = JSON.parse(text)
  mutate(bad)
  assert.throws(() => parseProject(JSON.stringify(bad)))
}

const model = buildModel(p, frame())
assert.equal(model.uvs.length, 2 * model.positions.length / 3)
for (let i = 0; i < model.weights.length; i += 4) {
  const w = model.weights.slice(i, i + 4)
  close(w.reduce((a, b) => a + b), 1)
  assert(w.every((x, j) => x >= 0 && x <= 1 && model.jointIds[i + j] < p.joints.length))
}
const rest = poseModel(model, p, 0), bent = poseModel(model, p, 1)
assert(rest.positions.every((v, i) => Math.abs(v - model.positions[i]) < 1e-6))
assert(bent.positions.some((v, i) => Math.abs(v - rest.positions[i]) > .1))
assert(bent.normals.every(Number.isFinite))
const {doc, bin} = unpack(exportGLB(model, p))
assert.equal(doc.animations[0].channels.length, p.joints.length)
assert.equal(doc.skins[0].joints.length, p.joints.length)
const view = doc.bufferViews[doc.images[0].bufferView]
const png = bin.subarray(view.byteOffset, view.byteOffset + view.byteLength)
assert(png.equals(Buffer.from(texturePNG(model.texture))))
const pixels = inflateSync(png.subarray(41, 41 + png.readUInt32BE(33)))
for (let i = 0; i < height; i++) {
  assert.equal(pixels[i * (width * 3 + 1)], 0)
  for (let j = 0; j < width; j++) assert.equal(pixels[i * (width * 3 + 1) + j * 3 + 2], 42)
}
assert.throws(() => buildModel(p, {...frame(), width: 4}))
assert.throws(() => exportGLB(buildModel({...p, joints: []}), p))

// A straight chain can stay in a false equilibrium when folded back onto
// itself. A reachable drag must hit the cursor as well as preserving lengths.
for (const [links, goal, expected] of [
  [[50, 50], 20, 20], [[50, 50], 99, 99], [[40, 40, 40], 0, 0],
  [[20, 24, 34], 20, 20], [[15, 70, 25], 10, 30]
]) {
  const short = createProject(frame())
  short.joints = [joint('Base', -1, 25, 50)]
  let x = 25
  for (const [i, length] of links.entries()) {
    x += length
    short.joints.push(joint('Bone ' + i, i, x, 50))
  }
  const points = pose(short, 0), pin = links.length
  points[pin] = [(25 + goal) / width, 50 / height]
  const tip = setPose(short, 1, points, {pin}).points[pin]
  close(tip[0] * width, 25 + expected, .001)
  close(tip[1] * height, 50, .001)
  checkLengths(short, 1)
  checkLengths(short, .5)
}

// Detail caps above the source size must preserve the same connected
// weighting field as well as the same mesh.
const icon = createProject({width: 32, height: 32, data: new Uint8Array(32 * 32 * 4)})
for (let y = 4; y < 26; y++) for (let x = 5; x < 26; x++)
  if (y < 10 || x !== 15) icon.mask[y * 32 + x] = 1
icon.joints = [{name: 'Root', parent: -1, x: 15/32, y: 6/32},
               {name: 'Left', parent: 0, x: 12/32, y: 25/32},
               {name: 'Right', parent: 0, x: 19/32, y: 25/32}]
const low = buildModel({...icon, resolution: 48})
const high = buildModel({...icon, resolution: 192})
assert.deepEqual(low.positions, high.positions)
assert.deepEqual(low.jointIds, high.jointIds)
assert.deepEqual(low.weights, high.weights)

const track = createProject(frame())
track.joints = p.joints.slice(0, 3)
const key = pose(track, 0).map(([x, y]) => [x + 5 / width, y])
const manual = setPose(track, .21, key)
const sample = async t => frame(Math.round(t * 24))
const progress = []
await trackClip(track, sample, {end: .5, onProgress: e => progress.push(e)})
assert.deepEqual(progress.map(p => p.index), [1, 2, 3, 4, 5, 6, 7])
assert.equal(track.poses.find(k => k.time === .21), manual)
for (const t of [.21, .5]) checkLengths(track, t)
for (let j = 0; j < track.joints.length; j++)
  close((pose(track, .5)[j][0] - track.joints[j].x) * width, 12, 1)
await trackClip(track, sample, {start: .5, end: 0})
assert.equal(track.poses.find(k => k.time === .21), manual)
assert.equal(track.poses.filter(k => k.time === 0).length, 0)
const before = serializeProject(track)
const controller = new AbortController()
await assert.rejects(trackClip(track, sample, {end: .5, signal: controller.signal,
  onProgress: () => controller.abort()}), {name: 'AbortError'})
await assert.rejects(trackClip(track, async t => t ? null : frame(), {end: .5}))
await assert.rejects(trackClip(track, sample, {end: 61}))
assert.equal(serializeProject(track), before)
const still = createProject(frame())
still.joints = [joint('Root', -1, 65, 50)]
await trackClip(still, () => ({...frame(), data: new Uint8Array(width * height * 4)}), {end: .25})
assert(still.poses.every(k => k.confidence[0] === 0 && k.points[0][0] === still.joints[0].x))
console.log('Trace project, constrained keys, cancelled and reverse tracks, rigid and skinned GLB, masked texture OK')
