import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {blendTransform, poseRigid} from '../docs/site/goose-skin.mjs'
import * as trace from '../docs/site/trace-core.mjs'

const triangle = {
  positions: [1,2,3, 0,1,1, 0,0,0], normals: [0,1,0, 0,0,1, 1,0,0],
  tangents: [1,0,0,-1, 0,1,0,1, 0,0,1,-1]
}
const identity = [1,0,0,0, 0,1,0,0, 0,0,1,0]
const yaw = [0,0,1,7, 0,1,0,2, -1,0,0,3]
const roll = [0,-1,0,2, 1,0,0,3, 0,0,1,0]
const palette = [identity,yaw,roll]
const joints = new Uint16Array([0,1,0,0, 2,0,0,0, 0,1,2,0])
const weights = new Uint16Array([0,65535,0,0, 65535,0,0,0, 21845,21845,21845,0])
const origin = [1,2,3]
const expected = structuredClone(triangle)
const posed = poseRigid(triangle,palette,{joints,weights},origin)
assert.deepEqual(triangle, expected)
assert.equal(posed.collapsed,0)
function close(actual, expected) {
  assert.equal(actual.length,expected.length)
  actual.forEach((v,i) => assert(Math.abs(v-expected[i]) < 1e-6, 'value ' + i + ': ' + v + ' vs ' + expected[i]))
}
close(posed.positions,[12,4,-2, -2,2,1, 8/3,4/3,-1/3])
close(posed.normals,[0,1,0, 0,0,1, ...[1,1,-1].map(x => x/Math.sqrt(3))])
close(posed.tangents,[0,0,-1,-1, -1,0,0,1, ...[4,1,5].map(x => x/Math.sqrt(42)), -1])
for (const w of [Uint8Array.from(weights,v=>v/257),Float32Array.from(weights,v=>v/65535)]) {
  const quantized = poseRigid(triangle,palette,{joints,weights:w},origin)
  for (const k of ['positions','normals','tangents']) close(quantized[k],posed[k])
}
const planar = [[1,0,0,0],[0,1,2,3]]
const row = new Float64Array(12).fill(9)
assert.equal(blendTransform(row,planar,[0,1,0,0],[.25,.75,0,0],0),row)
close(row,[.25,-.75,0,1.5, .75,.25,0,2.25, 0,0,1,0])
const point = {positions:[1,2,3],normals:[1,0,0],tangents:[0,1,0,-1]}
const two = {joints:[0,1,0,0], weights:[.25,.75,0,0]}
const flat = poseRigid(point,planar,two,origin)
const full = poseRigid(point,[identity,roll],two,origin)
for (const k of ['positions','normals','tangents']) close(flat[k],full[k])
const fold = poseRigid(point,[[1,0,0,0],[-1,0,0,0]],{...two,weights:[.5,.5,0,0]})
assert.equal(fold.collapsed,2)
close(fold.normals,[0,0,0])
close(fold.tangents,[0,0,0,-1])

// Equal rotations can make originally perpendicular vectors parallel.
// Never normalize the tiny remainder after Gram-Schmidt into a direction.
const swap = [0,1,0,0, 1,0,0,0, 0,0,-1,0]
const half = {...two, weights:[.5,.5,0,0]}
const parallel = poseRigid(point,[identity,swap],half)
assert.equal(parallel.collapsed,1)
close(parallel.normals,[Math.SQRT1_2,Math.SQRT1_2,0])
close(parallel.tangents,[0,0,0,-1])
const turn = a => [Math.cos(a),Math.sin(a),0,0]
const cancelling = poseRigid(point,[turn(0),turn(Math.PI)],half)
assert.equal(cancelling.collapsed,2)
assert.deepEqual([...cancelling.normals],[0,0,0])
assert.deepEqual([...cancelling.tangents],[0,0,0,-1])
const narrow = poseRigid(point,[turn(0),turn(Math.PI-1e-5)],half)
assert.equal(narrow.collapsed,0)
close([Math.hypot(...narrow.normals),Math.hypot(...narrow.tangents.slice(0,3))],[1,1])

for (const [bad,why] of [
  [{weights:[.5,.4,0,0]},/sum/], [{weights:[1,-1,0,1]},/influence/],
  [{weights:[NaN,1,0,0]},/influence/], [{weights:new Int8Array(4)},/normalized/],
  [{joints:[0,0,1,1]},/Repeated/], [{joints:[0,2,0,0]},/influence/],
  [{joints:[0,.5,0,0]},/influence/], [{joints:[0,1]},/streams/]
]) assert.throws(() => poseRigid(point,planar,{...two,...bad}),why)
assert.throws(() => blendTransform(row,planar,two.joints,two.weights,1),/range/)
assert.throws(() => blendTransform(row,[roll,planar[0]],two.joints,two.weights,0),/palette/)
assert.throws(() => blendTransform(row,[planar[0],[1,0,NaN,0]],two.joints,two.weights,0),/transform/)
assert.throws(() => poseRigid(point,[identity,[-1,...identity.slice(1)]],two),/rotation/)
assert.throws(() => poseRigid(point,[identity,[2,...identity.slice(1)]],two),/rotation/)
assert.throws(() => poseRigid({...point,positions:[Infinity,1,2]},planar,two),/Non-finite/)
assert.throws(() => poseRigid({...point,tangents:[0,1,0,0]},planar,two),/sign/)
console.log('Portable skinning poses, pivots, packed weights, tangent frames and rejected inputs passed')

// Optional before/after exercise. Compare the CPU preview on intermediate
// frames as well as native renders of three posed, textured snapshots.
if (process.argv.includes('--cat')) {
  const dir = process.argv[process.argv.indexOf('--cat') + 1]
  assert(dir, 'Supply the baseline checkout after --cat')
  const baseline = await import(pathToFileURL(resolve(dir,'docs/site/trace-core.mjs')))
  assert.notEqual(baseline,trace)
  const sides = [baseline, trace]
  mkdirSync('build',{recursive:true})
  const data = execFileSync('ffmpeg',['-loglevel','error','-i','docs/gallery/trace-cat.png',
    '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'], {maxBuffer:2*1024*1024})
  const source = readFileSync('docs/site/trace-cat.json','utf8')
  const cat = trace.parseProject(source)
  const models = []
  for (const side of sides) {
    await side.initTrace(readFileSync('docs/site/trace.wasm'))
    models.push(side.buildModel(side.parseProject(source),{width:cat.width,height:cat.height,data}))
  }
  writeFileSync('build/skin-fill.ppm',Buffer.concat([Buffer.from('P6\n4 2\n255\n'),Buffer.alloc(24,138)]))
  const digest = createHash('sha256')
  for (let i=0; i<=120; i++) {
    const time = cat.poses.at(-1).time*i/120
    const frames = sides.map((side,j) => side.poseModel(models[j],cat,time))
    for (const k of ['positions','normals']) {
      const [a,b] = frames.map(f => Buffer.from(f[k].buffer,f[k].byteOffset,f[k].byteLength))
      assert(a.equals(b), k + ' mismatch at ' + time)
      digest.update(a)
    }
    if (![0,55,120].includes(i)) continue
    const snapshot = {...cat,joints:[],poses:[]}
    const stills = sides.map((side,j) => Buffer.from(side.exportGLB(frames[j], snapshot)))
    // Compare the two poses with the same writer. Trace's portable GLB
    // writer packs the image first. Render each editor's own file below.
    assert(stills[1].equals(trace.exportGLB(frames[0], snapshot)))
    const images = stills.map((bytes,j) => {
      const path = 'build/skin-' + ['before','after'][j] + '-' + i
      writeFileSync(path+'.glb',bytes)
      execFileSync('build/tests/orbit',['--allow-files','.','--allow-fork','--',
        '--input',path+'.glb','--at','f0','--fit','--size','400x208','--bounces','2',
        '--spp','32','--exposure','2','--transparent','--environment','build/skin-fill.ppm',
        '--atlas',path+'.png','--jobs','2'])
      return readFileSync(path+'.png')
    })
    assert(images[0].equals(images[1]), 'Different render at ' + time)
    console.log('Matched at',time,'s',createHash('sha256').update(images[0]).digest('hex'))
  }
  console.log('Matched 121 CPU poses',digest.digest('hex'))
}
