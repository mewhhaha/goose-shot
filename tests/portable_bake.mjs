import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {padTexels, rasterUV} from '../docs/site/goose-bake.mjs'
import {projectColors, texturePNG} from '../docs/site/trace-colors.mjs'

const tri = [0, 0, 3, 0, 0, 3]
const reversed = [0, 0, 0, 3, 3, 0]
for (const xy of [tri, reversed]) {
  const pixels = []
  const cost = rasterUV(xy, 4, 3, (x, y, a, b, c) => {
    pixels.push(x + 4 * y)
    assert(Math.abs(a + b + c - 1) < 1e-14)
    assert(Math.abs(x + .5 - (xy[0]*a + xy[2]*b + xy[4]*c)) < 1e-14)
    assert(Math.abs(y + .5 - (xy[1]*a + xy[3]*b + xy[5]*c)) < 1e-14)
  }, {budget: 9})
  assert.equal(cost, 9)
  assert.deepEqual(pixels, [0, 1, 2, 4, 5, 8])
}
assert.equal(rasterUV([-3, -1, 2, 0, 1, 5], 2, 2,
  (x, y) => assert(x >= 0 && y >= 0 && x < 2 && y < 2)), 4)
assert.equal(rasterUV([1,1,1,1,1,1], 3, 3, assert.fail), 0)
assert.equal(rasterUV([.1,.1,.2,.1,.1,.2], 3, 3, assert.fail), 0)
assert.throws(() => rasterUV(tri, 3, 3, assert.fail, {budget: 8}), /budget/)
assert.throws(() => rasterUV([NaN, ...tri.slice(1)], 3, 3, assert.fail), /Invalid/)
for (const sampleOffset of [0,.25,.5,1]) {
  const samples = []
  rasterUV(tri.map(x=>x+sampleOffset-.5),4,3,(x,y,a,b,c)=>{
    samples.push(y*4+x)
    assert.equal(b,(x+.5)/3)
    assert.equal(c,(y+.5)/3)
  }, {sampleOffset})
  assert.deepEqual(samples,[0,1,2,4,5,8])
}
for (const sampleOffset of [-1,1.1,null,NaN])
  assert.throws(()=>rasterUV(tri,3,3,assert.fail,{sampleOffset}),/Invalid/)
const edge = []
for (const x of [2.1,5.1]) {
  const cost = rasterUV([4.1,1.1,x,1.1,4.1,3.1],6,6,(i,j)=>{
    if (i===4) edge.push(j)
  },{sampleOffset:.1})
  assert.equal(cost,x===2.1 ? 9 : 6)
}
assert.deepEqual(edge,[1,2,3,1,2,3])

// Limit the breadth-first front even when it has to detour around a hole.
for (const distance of [0,1,2,3,4,Infinity]) {
  const queue = new Uint32Array(20), mask = new Uint8Array(20)
  queue[0] = 0
  mask[0] = 7
  const setup = {width:5,height:4,queue,count:1,mask,distance,allow:i=>i!==1}
  let copies = 0
  const reached = padTexels({...setup,copy:()=>copies++})
  const costs = [0,Infinity,4,5,6, 1,2,3,4,5, 2,3,4,5,6, 3,4,5,6,7]
  assert.deepEqual([...mask],costs.map(d=>isFinite(d) && d<=distance ? 7 : 0))
  assert.equal(reached,copies+1)
  assert.equal(reached,mask.filter(Boolean).length)
  for (const bad of [-1,.5,NaN,null]) assert.throws(()=>padTexels({...setup,distance:bad}),/Invalid/)
}

// Two independent channels travel together. The seeds own ties in queue order.
// A hole across the short axis disconnects an island even inside its rectangle.
for (const reverse of [false, true]) {
  const width = 9, height = 5, mask = new Uint32Array(45)
  const map = new Uint8Array(45), queue = new Int32Array(45)
  const a = 19, b = 23
  mask[a] = 0xff00ff00; mask[b] = 0xffaabbcc
  map[a] = 49; map[b] = 121
  queue.set(reverse ? [b, a] : [a, b])
  const setup = {width, height, queue, count: 2, mask, x: 1, y: 1, w: 7, h: 3,
    allow: i => i % width !== 6, copy: (to, from) => { map[to] = map[from] }}
  assert.equal(padTexels(setup), 15)
  for (let i = 0; i < mask.length; i++) {
    const x = i % width
    const inside = x >= 1 && x <= 5 && i >= width && i < 4 * width
    const source = x < 3 || (!reverse && x === 3) ? a : b
    assert.equal(mask[i], inside ? mask[source] : 0)
    assert.equal(map[i], inside ? map[source] : 0)
  }
  assert.throws(() => padTexels({...setup, w: 10}), /Invalid/)
  assert.throws(() => padTexels({...setup, count: -1}), /Invalid/)
  assert.throws(() => padTexels({...setup, queue: new Int32Array(20)}), /Invalid/)
  queue[0] = 18
  assert.throws(() => padTexels(setup), /seed/)
}

// Trace's real projection with a one-pixel silhouette (no interior seeds).
const width = 15, height = 9, size = width * height
const mask = new Uint8Array(size), data = new Uint8Array(4 * size)
for (const x of [3, 11]) {
  const i = 4 * width + x
  mask[i] = 1
  data.set([x, 0, 255 - x, 255], i * 4)
}
const projected = projectColors({width, height, heightM: 1, mask}, {width, height, data}, [])
for (let i = 0; i < size; i++) assert.equal(projected.texture.data[i * 3], i % width <= 7 ? 3 : 11)

// Reproducible inspection strip. Display the UV footprint, bounded padding,
// and an additional packed channel with the same seam ownership.
const w = 192, h = 128, colors = new Uint32Array(w*h), channel = new Uint8Array(w*h)
const queue = new Uint32Array(w*h), interior = new Uint8Array(w*h)
for (let chart = 0; chart < 2; chart++) {
  let count = 0
  const xy = chart ? [164,105, 155,21, 64,108] : [28,23, 36,107, 128,20]
  const allow = i => (i % w + (i / w | 0) * 1.1 < 166) !== !!chart
  rasterUV(xy, w, h, (x, y, a, b, c) => {
    const i = x + w * y
    if (!allow(i)) return
    interior[i] = 1
    queue[count++] = i
    colors[i] = (chart ? 0xf67442 : 0x24bba2) + (Math.round(30 * c) << 8)
    channel[i] = Math.round(30 + a * 210)
  })
  padTexels({width: w, height: h, queue, count, mask: colors, allow, x: chart ? 49 : 12, y: 9,
             w: 131, h: 110, copy(to, from) { channel[to] = channel[from] }})
}
const rgb = new Uint8Array(9*w*h)
for (let i = 0; i < w*h; i++) {
  const off = (Math.floor(i / w) * w * 3 + i % w) * 3
  const c = colors[i] ? [colors[i] >> 16, (colors[i] >> 8) & 255, colors[i] & 255] : [20, 28, 41]
  rgb.set(interior[i] ? c : [20, 28, 41], off)
  rgb.set(c, off + w * 3)
  rgb.set(colors[i] ? Array(3).fill(channel[i]) : c, off + w * 6)
}
const png = texturePNG({width: w*3, height: h, data: rgb})
mkdirSync('build', {recursive:true})
writeFileSync('build/portable-bake.png', png)
assert.deepEqual(png, new Uint8Array(readFileSync('docs/gallery/portable-bake.png')))
console.log('UV coverage, masked gutters, channel parity and projection passed',
            createHash('sha256').update(png).digest('hex'))
