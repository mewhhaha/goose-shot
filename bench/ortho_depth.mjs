// Compare local rasterizer builds on repeated orthographic shadow maps.
// Both see exactly the same preprojected Trace mesh and reuse one buffer.
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {buildModel, initTrace, parseProject} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {rasterOrtho} from '../docs/site/goose-raster.mjs'

await initTrace(readFileSync('docs/site/trace.wasm'))
const cat = parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
cat.joints = []; cat.poses = []
const model = buildModel(cat)
const width = 1024, height = width, depth = new Float32Array(width*height)
const target = {width,height,depth}
const options = {inclusive:true, epsilon:1e-7, cull:'back', minArea:1e-10}
const views = Array.from({length:16}, (_,i) => {
  const az = -.44+i*Math.PI/8, el = .22+.18*Math.sin(i)
  const sy = Math.sin(az), cy = Math.cos(az), sp = Math.sin(el), cp = Math.cos(el)
  const positions = new Float32Array(model.positions.length)
  for (let j=0;j<positions.length;j+=3) {
    const x = model.positions[j], y = model.positions[j+1], z = model.positions[j+2]
    const d = cy*z-sy*x
    positions[j] = width/2+1420*(cy*x+sy*z)
    positions[j+1] = height/2+1420*(cp*y-sp*d)
    positions[j+2] = sp*y+cp*d
  }
  return {positions,indices:model.indices}
})

const builds = [{name:'current', draw:rasterOrtho, wall:[], cpu:[]}]
if (process.argv[2]) {
  const reference = await import(pathToFileURL(resolve(process.argv[2])))
  builds.unshift({name:'reference', draw:reference.rasterOrtho, wall:[], cpu:[]})
}
mkdirSync('build',{recursive:true})
let expected
for (const build of builds) {
  const hash = createHash('sha256')
  let cost = 0
  for (const mesh of views) {
    depth.fill(-Infinity)
    cost += build.draw(mesh,target,options)
    hash.update(depth)
    if (mesh !== views[0]) continue
    const rgb = new Uint8Array(3*depth.length)
    for (let i=0;i<depth.length;i++) {
      const z = depth[i]
      const j = (height-1-Math.floor(i/width))*width+i%width
      const u = Math.max(0,Math.min(1,.52+2.6*z))
      rgb[3*j] = 15+220*u
      rgb[3*j+1] = 24+196*u
      rgb[3*j+2] = 41+135*u
    }
    writeFileSync('build/depth-'+build.name+'.png',texturePNG({width,height,data:rgb}))
  }
  const receipt = {cost,hash:hash.digest('hex')}
  expected ??= receipt
  assert.deepEqual(receipt,expected)
}

// Keep image conversion and hashing out of measurements. Warm up both
// implementations, then alternate their order in each measured pair.
for (let round=-2;round<8;round++) {
  for (const build of round%2 ? [...builds].reverse() : builds) {
    const cpu = process.cpuUsage(), start = performance.now()
    let cost = 0
    for (const mesh of views) {
      depth.fill(-Infinity)
      cost += build.draw(mesh,target,options)
    }
    const elapsed = performance.now()-start, usage = process.cpuUsage(cpu)
    assert.equal(cost,expected.cost)
    if (round < 0) continue
    build.wall.push(+elapsed.toFixed(2))
    build.cpu.push((usage.user+usage.system)/1000)
  }
}
console.log(JSON.stringify({node:process.version,width,height,views:views.length,
  triangles:model.indices.length/3, ...expected, milliseconds:builds}))
