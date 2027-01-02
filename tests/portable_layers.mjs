// Compare two translucent motion guides over a depth-tested Trace model
// with an independent, pixel-by-pixel composite of the same three poses.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {buildModel, initTrace, parseProject, poseModel} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {paint} from '../docs/site/trace-ui-paint.mjs'
import {rasterOrtho} from '../docs/site/goose-raster.mjs'

const width = 480, height = 320, size = width * height
mkdirSync('build', {recursive:true})
await initTrace(readFileSync('docs/site/trace.wasm'))
const cat = parseProject(readFileSync('docs/site/trace-cat.json', 'utf8'))
const model = buildModel(cat, {width:cat.width, height:cat.height,
  data:execFileSync('ffmpeg', ['-loglevel','error','-i','docs/gallery/trace-cat.png',
    '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'], {maxBuffer:2*1024*1024})})
const camera = {sy:Math.sin(-.44), cy:Math.cos(-.44), sp:Math.sin(.22),
                cp:Math.cos(.22), center:[0,0,0], k:460}
function picture(time) {
  const mesh = poseModel(model,cat,time), n = mesh.positions.length
  const depth = new Float32Array(size), data = new Uint8ClampedArray(4*size)
  paint(mesh, {width,height,data}, depth, new Float32Array(n), new Float32Array(n), camera, false)
  return {data,depth}
}
const current = picture(.65)
const backdrop = new Uint8ClampedArray(3*size)
for (let i=0;i<size;i++) backdrop.set(current.data[4*i+3] ?
  current.data.subarray(4*i,4*i+3) : [21,29,39],3*i)
const cards = [
  {data:picture(.3).data, tint:[35,193,248], dx:-40, z:-1},
  {data:picture(1.1).data, tint:[255,148,48], dx:40, z:-2}
]
function blend(dst,i,{tint,data},j) {
  for (let k=0;k<3;k++) {
    const color = .4*data[4*j+k]+.6*tint[k]
    dst[3*i+k] = .45*dst[3*i+k]+.55*color
  }
}
const reference = backdrop.slice()
for (let i=0;i<size;i++) for (const card of cards) {
  const x = i%width-card.dx, j = i-card.dx
  if (x>=0 && x<width && card.z>current.depth[i] && card.data[4*j+3])
    blend(reference,i,card,j)
}

// A formatted assertion diff of two full images can exhaust Node's heap.
function sameSamples(name, actual, expected) {
  assert.equal(actual.length, expected.length)
  const first = actual.findIndex((value,i) => !Object.is(value,expected[i]))
  if (first >= 0)
    assert.equal(actual[first],expected[first],`${name} differs at sample ${first}`)
}

function layers(depthWrite) {
  const depth = current.depth.slice(), dst = backdrop.slice()
  for (const card of cards) {
    const {dx:x,z,data} = card, r = x+width
    const mesh = {positions:[x,0,z, r,0,z, r,height,z, x,height,z],indices:[0,1,2, 0,2,3]}
    rasterOrtho(mesh,{width,height,depth},{
      depthWrite, earlyDepth:true,
      accept(_x,_y,_z,i) { return data[4*(i-x)+3] },
      write(i) { blend(dst,i,card,i-x) }
    })
  }
  if (!depthWrite) sameSamples('Opaque depth',depth,current.depth)
  return dst
}

const readOnly = layers(false), occluding = layers(true)
sameSamples('Composite RGB',readOnly,reference)
let lost = 0
for (let i=0;i<3*size;i+=3)
  if (occluding[i]!==reference[i] || occluding[i+1]!==reference[i+1] || occluding[i+2]!==reference[i+2]) lost++
assert(lost>500)
for (const [name,data] of Object.entries({reference,readOnly,occluding}))
  writeFileSync('build/layers-'+name+'.png',texturePNG({width,height,data}))
console.log('Matched',size,'pixels and opaque depth. Depth-writing control missed',lost,'pixels.')
