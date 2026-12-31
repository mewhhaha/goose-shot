import assert from 'node:assert/strict'
import {trackPoints} from '../docs/site/trace-track.mjs'

const w = 240, h = 160
const normalized = points => points.map(([x, y]) => [x/w, y/h])

function image(pixel, width = w, height = h) {
  const data = new Uint8ClampedArray(width * height * 4)
  for (let i = 0; i < width * height; i++) {
    const value = pixel(i % width + .5, Math.floor(i / width) + .5)
    data[i*4] = data[i*4+1] = data[i*4+2] = value
    data[i*4+3] = 255
  }
  return {width, height, data}
}

function texture(x, y) {
  return 125 + 31*Math.sin(.28*x+.09*y) + 25*Math.sin(.081*x-.33*y) +
    20*Math.sin(.53*x+.42*y) + 19*Math.sin(.006*x*y) + 24*Math.cos(.17*x+.15*y)
}

function accepted(result, i, [x, y]) {
  const [u, v] = result.points[i], score = result.confidence[i]
  const error = Math.hypot(u*w - x, v*h - y)
  assert.ok(score >= .4 && score <= 1, 'Match confidence ' + score)
  assert.ok(error < .15, 'Position error in pixels ' + error)
}

function held(a, b, points, options) {
  const out = trackPoints(a, b, points, options)
  assert.deepEqual(out, {points, confidence: points.map(() => 0)})
  assert.notEqual(out.points, points)
}

// Inverse-map continuous texture into the destination, then check the
// analytic forward positions, including fractions of a pixel.
const pixels = [[88.5, 68.5], [141.25, 44.75], [186.8, 105.6]]
const points = normalized(pixels)
for (const [dx, dy, angle, contrast] of [
  [9.6, -4.7, 0, 1], [.2, .3, .2, 1], [24, -21, 0, 1], [2, 4, 0, .1], [64, 17, 0, 1]
]) {
  const c = Math.cos(angle), s = Math.sin(angle)
  const a = image((x, y) => contrast * texture(x, y) + 20)
  const b = image((x, y) => {
    const u = x - dx - w/2, v = y - dy - h/2
    return contrast * texture(c*u + s*v + w/2, -s*u + c*v + h/2) + 22
  })
  const expected = pixels.map(([x, y]) => [
    c*(x-w/2) - s*(y-h/2) + w/2 + dx, s*(x-w/2) + c*(y-h/2) + h/2 + dy
  ]).filter(([x]) => x < w)
  const predicted = dx > 32 ? normalized(expected.map(([x, y]) => [x-4, y+3])) : undefined
  const out = trackPoints(a, b, points.slice(0, expected.length), {predicted})
  expected.forEach((p, i) => accepted(out, i, p))
}

// Distinct patches cross. One disappears. Repeated patches cannot be
// distinguished even with a prediction, so neither should jump to its twin.
const start = [[86.5, 66.5, 0], [109.5, 72.5, 1]]
const end = [[112.5, 66.5, 0], [89.5, 72.5, 1]]
function dots(markers, identical = false) {
  return image((x, y) => {
    for (const [a, b, id] of markers) {
      const u = x-a, v = y-b
      if (u*u + v*v < 81) return identical || id === 0 ?
        texture(u+28, v+31) : 200 - texture(u+21, v+44)*.8
    }
    return 18
  })
}
const prev = dots(start), next = dots(end)
const cross = trackPoints(prev, next, normalized(start))
end.forEach((p, i) => accepted(cross, i, p))
const hint = {predicted: normalized(end)}
const cover = trackPoints(prev, dots([end[1]]), normalized(start), hint)
assert.equal(cover.confidence[0], 0)
assert.deepEqual(cover.points[0], normalized(start)[0])
accepted(cover, 1, end[1])
held(dots(start, true), dots(end, true), normalized(start), hint)
held(dots(start, true), dots([end[1]], true), normalized(start), hint)
held(dots([[16.5, 50.5, 0]]), dots([[-7.5, 50.5, 0]]), normalized([[16.5, 50.5]]))

// The object moves right while the background slides left.
const mask = new Uint8Array(w*h)
function foreground(dx) {
  return image((x, y) => {
    const r = Math.hypot(x-65.5-dx, y-80.5)
    if (r <= 7 && !dx) mask[Math.floor(y)*w + Math.floor(x)] = 1
    return r <= 7 ? 180 + 12*Math.cos((x-65-dx)*.6) - 22*Math.sin(y*.6) : texture(x+dx*.5, y)
  })
}
const landmarks = normalized([[65.5, 80.5], [130.5, 80.5]])
const object = trackPoints(foreground(0), foreground(13), landmarks, {mask})
accepted(object, 0, [78.5, 80.5])
assert.equal(object.confidence[1], 0)
assert.deepEqual(object.points[1], landmarks[1])

// Only the alpha silhouette is visible. A small mark vanishes on the
// coarsest grid, but still carries enough shape at the original scale.
function ink(dx, dy, mask) {
  const frame = image(() => 0)
  for (let i = 0; i < w*h; i++) {
    const on = (i%w - 36 - dx)**2 + (Math.floor(i/w) - 34 - dy)**2 <= 9
    frame.data[4*i+3] = on ? 255 : 0
    if (mask) mask[i] = on ? 255 : 0
  }
  return frame
}
const alpha = new Uint8Array(w*h)
const mark = trackPoints(ink(0, 0, alpha), ink(19, 5), normalized([[36.5, 34.5]]), {mask: alpha})
accepted(mark, 0, [55.5, 39.5])

const a = image(texture), blank = image(() => 127)
const snapshot = a.data.slice()
const stationary = trackPoints(a, {...a, data: new Uint8Array(snapshot)}, points)
assert.deepEqual(a.data, snapshot)
assert.deepEqual(points, normalized(pixels))
assert.deepEqual(stationary.points, points)
pixels.forEach((p, i) => accepted(stationary, i, p))
// A half-pixel reference on a detailed texture can fall between competing
// integer peaks. Re-reading the same frame should never accumulate a bias.
let seed = 380
const noise = image(() => (seed = Math.imul(1664525, seed) + 1013904223 >>> 0) >>> 24)
const centres = normalized([[92, 48], [100, 54], [178, 80], [133, 91]])
const still = trackPoints(noise, noise, centres)
assert.deepEqual(still.points, centres)
assert.ok(still.confidence.every(x => x > .5))
held(a, a, [])
held(a, blank, points, {predicted: points})
held(blank, a, points)
held(a, a, points, {mask: new Uint8Array(w*h)})
const edge = image(x => x)
held(edge, edge, points)
held(a, a, [[0, 0], [1, 0], [0, 1], [1, 1]])
const odd = image(texture, 197, 149)
const borders = [[.5, 140.5/149], [188.5/197, .5], [8.5/197, .5], [.5, 8.5/149]]
const boundary = trackPoints(odd, odd, borders)
assert.deepEqual(boundary.points, borders)
assert.ok(boundary.confidence.every(x => x >= 0 && x <= 1))

for (const frame of [null, odd, {...a, height: 0}, {...a, width: 1.5},
  {...a, data: a.data.slice(4)}, {...a, data: new Float32Array(w*h*4)}])
  assert.throws(() => trackPoints(a, frame, points))
for (const bad of [null, [[1]], [[0, NaN]], [[-1, 0]], [[0, 1.1]], [[0, ,]], [null], ['x']])
  assert.throws(() => trackPoints(a, a, bad))
for (const options of [null, {predicted: []}, {predicted: [[0, Infinity], ...points.slice(1)]},
  {mask: new Uint8Array(w)}, {mask: new Int32Array(w*h)}, {radius: 3}, {searchRadius: 2.5}])
  assert.throws(() => trackPoints(a, a, points, options))

console.log('trace tracking passed')
