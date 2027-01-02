import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {blendTransform, combineInfluences, preparePointSkin} from '../docs/site/goose-skin.mjs'
import {buildModel, initTrace, parseProject, poseModel} from '../docs/site/trace-core.mjs'
import {exportGLB} from '../docs/site/trace-export.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {paint} from '../docs/site/trace-ui-paint.mjs'

const F=Float32Array, D=Float64Array, U=Uint16Array, B=Uint8Array
const palette=[[1,0,1,0],[1,0,0,2],[1,0,-1,0]]
for (const Id of [B,U]) for (const Weight of [B,U,F,D]) {
  const scale=Weight===B ? 255 : Weight===U ? 65535 : 1
  const q=scale===1 ? .25 : Math.floor(scale/4)
  const joints=Id.of(9,2,1,2,0, 0,0,0,0, 1,0,1,0, 2,1,0,1,9).subarray(1,17)
  const weights=Weight.of(7,q,q,scale-2*q,0, q,q,q,scale-3*q,
    0,q,q,scale-2*q, 0,scale,0,0,7).subarray(1,17)
  const original=[joints.slice(),weights.slice()]
  const source={joints,weights}
  assert.throws(()=>preparePointSkin(source),/Repeated/)
  const clean=combineInfluences(source,palette.length)
  assert.deepEqual(clean.joints,Id.of(2,1,0,0, 0,0,0,0, 0,0,1,0, 0,1,0,0))
  assert.deepEqual(clean.weights,Weight.of(scale-q,q,0,0, scale,0,0,0,
    0,scale-q,q,0, 0,scale,0,0))
  assert.equal(clean.merged,5)
  assert.equal(clean.cleared,3)
  assert.equal(clean.adjusted,0)
  assert.deepEqual([joints,weights],original)
  const again=combineInfluences(clean,palette.length)
  assert.deepEqual(again,{...clean,merged:0,cleared:0})
  assert.notEqual(again.joints.buffer,clean.joints.buffer)
  assert.notEqual(again.weights.buffer,clean.weights.buffer)
  for (let row=0;row<4;row++) {
    // All four original lanes, including duplicates, contribute here.
    const expected=[0,0], out=new D(12)
    for (let k=4*row;k<4*row+4;k++)
      for (let i=0;i<2;i++) expected[i]+=palette[joints[k]][i+2]*weights[k]/scale
    blendTransform(out,palette,clean.joints,clean.weights,row)
    assert(Math.abs(out[3]-expected[0])<1e-12 && Math.abs(out[7]-expected[1])<1e-12)
  }
}
const valid={joints:B.of(1,1,255,1),weights:F.of(1/3,2/3,0,0)}
const clean=combineInfluences(valid,2)
assert.deepEqual(clean,{joints:B.of(1,0,0,0),weights:F.of(1,0,0,0),merged:1,cleared:2,adjusted:0})
assert.doesNotThrow(()=>preparePointSkin(clean))
// This total passes a two-slot float32 check, then fails after combining.
const near=F.of(.5,.4999997615814209,0,0)
const single=combineInfluences({joints:B.of(1,1,0,0),weights:near},2)
assert.equal(single.adjusted,1)
assert.deepEqual(single.weights,F.of(1,0,0,0))
const pair=combineInfluences({joints:B.of(1,0,0,0),weights:near},2)
assert.equal(pair.adjusted,0)
assert.deepEqual(pair.weights,near)
// A double can stay positive in memory and disappear when packed.
const ids=B.of(1,2,0,0), tiny=D.of(1-2**-22,2**-150,0,0)
const high=combineInfluences({joints:ids,weights:tiny},3)
assert.equal(high.adjusted,1)
assert.equal(high.weights[1],tiny[1])
const gltf=combineInfluences({joints:ids,weights:F.from(tiny)},3)
assert.deepEqual(gltf.weights,F.of(1,0,0,0))
assert.deepEqual(gltf.joints,B.of(1,0,0,0))
assert.equal(gltf.cleared,1)
for (const sign of [-1,1]) {
  const weights=F.of(.25,.5+sign*2**-20,.25,0)
  const result=combineInfluences({joints:B.of(0,1,2,0),weights},3)
  assert.deepEqual(result.weights,F.of(.25,.5,.25,0))
  assert.equal(result.adjusted,1)
  assert.equal(combineInfluences(result,3).adjusted,0)
}
for (const count of [0,-1,1.5,65537,Infinity,undefined]) assert.throws(()=>combineInfluences(valid,count))
for (const bad of [{joints:[1,2,0,0]},{weights:[1,0,0,0]},{joints:new U(3)},{weights:new B(8)},
  {joints:new U(0),weights:new B(0)},{joints:F.of(0,0,0,0)},{joints:B.of(1,2,0,0)},
  {weights:F.of(.7,.5,0,0)},{weights:F.of(1.1,-.1,0,0)},{weights:F.of(NaN,1,0,0)},
  {weights:B.of(0,0,0,0)},{weights:B.of(128,128,0,0)},{weights:U.of(32767,32767,0,0)}])
  assert.throws(()=>combineInfluences({...valid,...bad},2))
console.log('Repeated influences, unused joints, integer totals and rejected bindings passed')

if (process.argv.includes('--trace')) {
  mkdirSync('build',{recursive:true})
  await initTrace(readFileSync('docs/site/trace.wasm'))
  const cat=parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
  const data=execFileSync('ffmpeg',['-loglevel','error','-i','docs/gallery/trace-cat.png',
    '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'],{maxBuffer:2*1024*1024})
  const model=buildModel(cat,{width:cat.width,height:cat.height,data})
  const joints=model.jointIds.slice(), weights=model.weights.slice()
  // Split a live weight across two slots wherever the binding has space.
  let split=0
  for (let i=0;i<weights.length;i+=4) if (!weights[i+3]) {
    joints[i+3]=joints[i]
    weights[i]*=.5
    weights[i+3]=weights[i]
    split++
  }
  assert(split>0)
  const fixed=combineInfluences({joints,weights},cat.joints.length)
  assert.equal(fixed.merged,split)
  const recovered={...model,jointIds:fixed.joints,weights:fixed.weights}
  const before=exportGLB(model,cat), after=exportGLB(recovered,cat)
  assert.deepEqual(after,before)
  writeFileSync('build/influences.glb',after)
  const width=400, height=280, size=width*height
  const camera={sy:Math.sin(-.38),cy:Math.cos(-.38),sp:Math.sin(.21),cp:Math.cos(.21),center:[0,0,0],k:420}
  function view(pose,name) {
    const data=new Uint8ClampedArray(4*size), rgb=new B(3*size)
    paint(pose,{width,height,data},new F(size),new F(pose.positions.length),new F(pose.positions.length),camera,false)
    let hits=0
    for (let i=0;i<size;i++) {
      if (data[i*4+3]) hits++
      rgb.set(data[i*4+3] ? data.subarray(i*4,i*4+3) : [19,26,38],3*i)
    }
    assert(hits>12000)
    writeFileSync('build/influences-'+name+'.png',texturePNG({width,height,data:rgb}))
    return rgb
  }
  for (const time of [0,.16,.41,.725,.91,1.25,1.36,2,2.38]) {
    const a=poseModel(model,cat,time), b=poseModel(recovered,cat,time)
    assert.deepEqual(b.positions,a.positions)
    assert.deepEqual(b.normals,a.normals)
    if (time===.91) assert.deepEqual(view(b,'combined'),view(a,'original'))
  }
  console.log('Recombined',split,'rows and matched nine Trace poses and',after.byteLength,'GLB bytes')
}
