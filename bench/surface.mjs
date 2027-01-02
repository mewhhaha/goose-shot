// Alternate implementations on one precomputed set of Trace poses.
// Geometry, UV splits, input copies and receipt hashes are outside the timer.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {tangentCharts} from '../docs/site/goose-tangent.mjs'
import {prepareSurface} from '../docs/site/goose-shading.mjs'
import {buildModel, initTrace, parseProject, poseModel} from '../docs/site/trace-core.mjs'

await initTrace(readFileSync('docs/site/trace.wasm'))
const cat=parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
const data=execFileSync('ffmpeg',['-loglevel','error','-i','docs/gallery/trace-cat.png',
  '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'],{maxBuffer:2*1024*1024})
const model=buildModel(cat,{width:cat.width,height:cat.height,data})
const charts=tangentCharts({...model,uv:model.uvs})
const ids=Uint32Array.from({length:model.positions.length/3},(_,i)=>i)
const topology={indices:charts.indices,weld:charts.copy(ids,1),uv:charts.copy(model.uvs,2)}
const times=[0,.16,.41,.725,.91,1.25,1.36,2,2.38]
const poses=times.map(s=>charts.copy(poseModel(model,cat,s).positions,3))
const normals=new Float32Array(3*topology.weld.length)
const tangents=new Float32Array(4*topology.weld.length)

let expected
function setup(name,prepare) {
  const update=prepare(topology,{fast:true})
  const hash=createHash('sha256')
  for (const pose of poses) {
    normals.fill(NaN)
    tangents.fill(NaN)
    update(pose,normals,tangents)
    assert(normals.every(Number.isFinite) && tangents.every(Number.isFinite))
    hash.update(normals).update(tangents)
  }
  const receipt=hash.digest('hex')
  expected ??= receipt
  assert.equal(receipt,expected)
  return {name,update,cpu:[],wall:[]}
}
const builds=[setup('current',prepareSurface)]
if (process.argv[2]) {
  const ref=await import(pathToFileURL(resolve(process.argv[2])))
  builds.unshift(setup('reference',ref.prepareSurface))
}

const repeats=3, frames=repeats*poses.length
for (let round=-6;round<24;round++) {
  for (const build of round%2 ? [...builds].reverse() : builds) {
    const start=performance.now(), cpu=process.threadCpuUsage()
    for (let i=0;i<repeats;i++)
      for (const pose of poses) build.update(pose,normals,tangents)
    const cost=process.threadCpuUsage(cpu), elapsed=performance.now()-start
    if (round<0) continue
    build.cpu.push((cost.user+cost.system)/(1000*frames))
    build.wall.push(elapsed/frames)
  }
}
function median(values) {
  const sorted=values.toSorted((a,b)=>a-b), mid=sorted.length/2
  return (sorted[mid-1]+sorted[mid])/2
}
const timings=builds.map(({name,cpu,wall})=>({name,medianCPU:median(cpu),medianWall:median(wall),cpu,wall}))
console.log(JSON.stringify({node:process.version,poses:poses.length,frames,vertices:topology.weld.length,
  triangles:topology.indices.length/3,sha256:expected,millisecondsPerPose:timings}))
