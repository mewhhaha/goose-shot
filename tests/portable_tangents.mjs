import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {signedArea2, tangentCharts, updateTangents} from '../docs/site/goose-tangent.mjs'
import {buildModel, exportGLB, initTrace, parseProject} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {paint} from '../docs/site/trace-ui-paint.mjs'

const F = Float32Array
function check(t,n) {
  assert.equal(3*t.length,4*n.length)
  for (let i=0,j=0; i<t.length; i+=4,j+=3) {
    assert(Math.abs(Math.hypot(t[i],t[i+1],t[i+2])-1)<1e-6)
    assert(Math.abs(t[i]*n[j]+t[i+1]*n[j+1]+t[i+2]*n[j+2])<1.1e-5)
    assert.equal(Math.abs(t[i+3]),1)
  }
}
function normalStream(count) {
  const values = new F(3*count)
  for (let i=2; i<values.length; i+=3) values[i]=1
  return values
}

// Near a chart corner, subtracting the far UV first can erase or
// reverse the determinant. All three cyclic orders must agree.
for (const s of [1,4096]) for (const indices of [[0,1,2],[1,2,0],[2,0,1]]) {
  const d=2**-56, normals=normalStream(3), out=new F(12)
  const uv=F.of(s,s,5*s*d,4*s*d,8*s*d,6*s*d)
  const positions=F.of(0,0,0, 1,0,0, 0,1,0)
  const far=F.of(0,0,0, 1,-1,0, 1e17,1e17,0)
  for (const [mesh,direction] of [
    [{positions,uv,normals,indices},-1],
    [{positions:far,uv:F.of(0,0,1,0,0,1),normals,indices},1]
  ]) {
    const frame=tangentCharts(mesh)
    assert.equal(frame.skipped+frame.fallback,0)
    for (const weight of ['area','derivative']) {
      assert.deepEqual(updateTangents(mesh,out,{weight}),{skipped:0,fallback:0})
      for (const t of [frame.tangents,out]) for (let k=0;k<t.length;k+=4) {
        assert(Math.abs(t[k]-direction*Math.SQRT1_2)<1e-6)
        assert(Math.abs(t[k+1]+direction*Math.SQRT1_2)<1e-6)
        assert.equal(t[k+3],1)
      }
    }
  }
}
const small=1.25*2**-538
for (const s of [2**-141,2**-142,2**-149]) {
  const h=2**127
  const positions=F.of(h,h,0,s,0,0,2*s,s,0)
  const uv=F.of(0,0,1,0,0,1)
  const frame=tangentCharts({positions,normals:normalStream(3),uv,indices:[0,1,2]})
  assert.equal(frame.fallback,0)
  check(frame.tangents,normalStream(3))
  assert(Math.abs(frame.tangents[0]+Math.SQRT1_2)<1e-6)
  assert(Math.abs(frame.tangents[1]+Math.SQRT1_2)<1e-6)
}
assert.equal(signedArea2(0,0,small,small,-small,small),Number.MIN_VALUE)
// At half a subnormal step, a low bit in a second product breaks the tie.
for (const sign of [-1,1]) {
  const x=sign*2**-536, y=2**-539, tiny=2**-600
  assert(signedArea2(0,0,x,0,0,y)===0)
  assert.equal(signedArea2(0,0,x,tiny,-sign*tiny,y),sign*Number.MIN_VALUE)
  assert.equal(signedArea2(x,tiny,-sign*tiny,y,0,0),sign*Number.MIN_VALUE)
  assert.equal(signedArea2(-sign*tiny,y,0,0,x,tiny),sign*Number.MIN_VALUE)
  assert.equal(signedArea2(0,0,3*x,0,0,y),sign*2*Number.MIN_VALUE)
}
assert.equal(signedArea2(1e300,1e300,1,1,1,2),-1e300)
assert.equal(signedArea2(1e300,1e300,1,1,2,2),0)

// Two mirrored triangles meet along the diagonal. Their common
// vertices need opposite bitangents, including after a pose change.
const fold = {
  positions:F.of(0,0,0, 1,0,0, 0,1,0, 1,1,0), normals:normalStream(4),
  uv:F.of(0,0, 1,0, 0,1, 0,0), indices:Uint16Array.of(0,1,2, 1,3,2),
}
const before = structuredClone(fold)
for (const invertV of [false,true]) {
  const chart = tangentCharts(fold,{invertV})
  assert.equal(chart.splits,2)
  assert.deepEqual([...chart.indices],[0,1,2,4,3,5])
  for (let i=0;i<6;i++) {
    const id = chart.indices[i], t = chart.tangents.subarray(4*id,4*id+4)
    assert.equal(t[3],(i<3?1:-1)*(invertV?-1:1))
    assert.equal(i<3?t[0]:t[1],i<3?1:-1)
  }
  for (const [Type,size] of [[Uint8Array,4],[Uint16Array,4],[Float32Array,3]]) {
    const src = Type.from({length:4*size},(_,i)=>i)
    const expanded = chart.copy(src,size)
    assert(expanded instanceof Type)
    for (let i=0;i<6;i++) {
      const a = fold.indices[i]*size, b = chart.indices[i]*size
      assert.deepEqual(expanded.subarray(b,b+size),src.subarray(a,a+size))
    }
  }
  assert.throws(()=>chart.copy(new F(6),3),/attribute/)
  check(chart.tangents,chart.copy(fold.normals,3))
  const split = {positions:chart.copy(fold.positions,3),normals:chart.copy(fold.normals,3),
    uv:chart.copy(fold.uv,2),indices:chart.indices}
  const posed = new F(chart.tangents.length)
  for (const weight of ['area','derivative']) {
    updateTangents(split,posed,{weight,invertV})
    for (let i=0; i<posed.length; i++) assert(posed[i]===chart.tangents[i])
  }
}
assert.deepEqual(fold,before)

// Two collapsed faces leading to an oriented chart, plus an unused
// vertex. A sign convention must never change the attribute remap.
const run = {positions:new F(21),normals:normalStream(7),
  uv:F.of(0,0, 0,0, 0,0, 0,0, 1,0, 0,1, 0,0),indices:[0,1,2, 2,1,3, 3,4,5]}
const up = tangentCharts(run), down = tangentCharts(run,{invertV:true})
assert.deepEqual(up.indices,down.indices)
for (let i=0;i<up.tangents.length;i++)
  assert.equal(up.tangents[i],i%4===3 ? -down.tangents[i] : down.tangents[i])

// Equal corner angles, unequal areas and different chart scales.
const fan = {
  positions:F.of(0,0,0, 1,0,0, 0,2,0, 0,3,0, -.5,0,0), normals:normalStream(5),
  uv:F.of(0,0, 1,0, 0,1, 6,0, 0,1), indices:[0,1,2, 0,3,4],
}
const out = new F(20), scratch = new Float64Array(31).fill(17)
for (const weight of ['area','derivative','angle']) {
  const t = weight==='angle' ? tangentCharts(fan).tangents : out
  if (t===out) assert.deepEqual(updateTangents(fan,out,{weight,scratch}),{fallback:0,skipped:0})
  const slope = weight==='area' ? .75 : weight==='derivative' ? .5 : 1
  assert(Math.abs(t[1]/t[0]-slope) < 1e-6)
  assert.equal(t[3],1)
  assert.equal(scratch[30],17)
  check(t,fan.normals)
}
// All four triangles have consistent winding and UV orientation, yet
// the averaged U and V directions alone invert the centre bitangent.
const skew = {
  positions:F.of(0,0,0, -1,3,0, -1,1,0, -3,-1,0, 1,0,0), normals:normalStream(5),
  uv:F.of(0,0, 3,2, -3,3, -2,1, -2,-2), indices:[0,1,2, 0,2,3, 0,3,4, 0,4,1],
}
for (const sign of [-1,1]) {
  const mesh = {...skew,uv:skew.uv.map((v,i)=>i%2 ? v*sign : v)}
  const chart = tangentCharts(mesh)
  assert.equal(chart.splits,0)
  for (const weight of ['area','derivative']) for (const invertV of [false,true]) {
    assert.deepEqual(updateTangents(mesh,out,{weight,invertV}),{fallback:0,skipped:0})
    for (let i=3;i<out.length;i+=4) {
      assert.equal(chart.tangents[i],sign)
      assert.equal(out[i],invertV ? -sign : sign)
    }
    check(out,skew.normals)
    const reversed = {...mesh,positions:mesh.positions.map((v,i)=>i%3===0 ? -v : v)}
    updateTangents(reversed,out,{weight,invertV})
    for (let i=3;i<out.length;i+=4) assert.equal(out[i],invertV ? sign : -sign)
  }
}
const flat = {...fan,uv:new F(10)}
assert.deepEqual(updateTangents(flat,out),{fallback:5,skipped:2})
const isolated = tangentCharts({...flat,indices:[0,1,2]})
assert.equal(isolated.fallback,5)
assert.equal(isolated.skipped,1)
check(out,flat.normals)
check(isolated.tangents,flat.normals)
const huge = {...fold, positions:F.of(0,0,0, 2**127,0,0, 0,2**127,0, 1,1,1),
  uv:F.of(0,0, 0,2**-149, 2**-149,2**127, 0,0), indices:[0,1,2]}
updateTangents(huge,out.subarray(0,16),{weight:'derivative'})
assert.equal(out[0],-1)
check(out.subarray(0,16),huge.normals)

const many = 65535
const wide = {positions:new F(3*many), normals:normalStream(many), uv:new F(2*many), indices:fold.indices}
wide.positions.set(fold.positions)
wide.uv.set(fold.uv)
assert.deepEqual([...tangentCharts(wide).indices],[0,1,2,65535,3,65536])
for (const bad of [{positions:new F(5)}, {uv:new F(10).fill(Infinity)}, {normals:new F(15)},
                   {indices:[0,1,5]}, {indices:[1,0,1.5]}, {indices:[0,1]}]) {
  assert.throws(()=>tangentCharts({...fan,...bad}),/tangent/)
  assert.throws(()=>updateTangents({...fan,...bad},out),/tangent/)
}
assert.throws(()=>updateTangents(fan,out,{weight:'bad'}),/weighting/)
assert.throws(()=>updateTangents(fan,out,{scratch:new Float64Array(29)}),/target/)
assert.throws(()=>updateTangents(fan,new F(scratch.buffer,0,20),{scratch}),/Overlapping/)
assert.throws(()=>tangentCharts(fan,{invertV:1}),/convention/)
assert.throws(()=>updateTangents(fan,out,{invertV:1}),/convention/)
console.log('Mirrored seams, weighting, tangent signs, singular charts and stream checks passed')

if (process.argv.includes('--native')) {
  mkdirSync('build',{recursive:true})
  await initTrace(readFileSync('docs/site/trace.wasm'))
  const cat = parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
  cat.joints=[]; cat.poses=[]
  const data = execFileSync('ffmpeg',['-loglevel','error','-i','docs/gallery/trace-cat.png',
    '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'],{maxBuffer:2*1024*1024})
  const model = buildModel(cat,{width:cat.width,height:cat.height,data})
  const frame = tangentCharts({...model,uv:model.uvs})
  assert.equal(frame.splits,698)
  const split = {positions:frame.copy(model.positions,3),normals:frame.copy(model.normals,3),
    colors:frame.copy(model.colors,3),uvs:frame.copy(model.uvs,2),indices:frame.indices,texture:model.texture}
  check(frame.tangents,split.normals)
  const portable = new F(frame.tangents.length)
  assert.deepEqual(updateTangents({...split,uv:split.uvs},portable),{skipped:0,fallback:0})
  check(portable,split.normals)

  // A non-flat normal sample exercises all axes of the signed frames.
  const texel = Uint8Array.of(173,67,230)
  writeFileSync('build/tilt.png',texturePNG({width:1,height:1,data:texel}))
  const bytes = Buffer.from(exportGLB(split,cat)), length = bytes.readUInt32LE(12)
  const doc = JSON.parse(bytes.toString('utf8',20,20+length))
  const source = doc.images.push({uri:'tilt.png'})-1
  doc.materials[0].normalTexture = {index:doc.textures.push({source})-1}
  doc.buffers[0].uri = 'tangent-cat.bin'
  writeFileSync('build/tangent-cat.bin',bytes.subarray(28+length))
  writeFileSync('build/tangent-cat.gltf',JSON.stringify(doc))
  execFileSync('build/tests/orbit',['--allow-files','.','--allow-fork','--',
    '--at','f0','--input','build/tangent-cat.gltf','--export','build/tangent-cat.glb'])
  const file=readFileSync('build/tangent-cat.glb'), head=file.readUInt32LE(12)
  const graph=JSON.parse(file.toString('utf8',20,20+head))
  const attr=graph.meshes[0].primitives[0].attributes
  const a=graph.accessors[attr.TANGENT], view=graph.bufferViews[a.bufferView]
  assert.equal(a.type,'VEC4')
  assert.equal(a.componentType,5126)
  assert.equal(a.count,9504)
  assert.equal(view.byteStride??16,16)
  const native = new F(file.buffer,file.byteOffset+28+head+(view.byteOffset??0)+(a.byteOffset??0),a.count*4)
  let max = 0
  for (let i=0;i<portable.length;i++) {
    if (i%4===3) {
      assert.equal(portable[i],native[i])
      assert.equal(frame.tangents[i],native[i])
    }
    max = Math.max(max,Math.abs(portable[i]-native[i]))
  }
  assert(max<1e-6)
  const width=480, height=320, pixels=width*height
  const camera = {sy:Math.sin(-.44),cy:Math.cos(-.44),sp:Math.sin(.22),
    cp:Math.cos(.22),center:[0,0,0],k:512}
  function preview(t,name) {
    const normals = new F(split.normals.length)
    const [u,v,w] = Array.from(texel,x=>2*x-255)
    for (let i=0,j=0;i<normals.length;i+=3,j+=4) {
      const n=split.normals, s=v*t[j+3]
      const x=u*t[j]  +s*(n[i+1]*t[j+2]-n[i+2]*t[j+1])+w*n[i]
      const y=u*t[j+1]+s*(n[i+2]*t[j]-n[i]*t[j+2])+w*n[i+1]
      const z=u*t[j+2]+s*(n[i]*t[j+1]-n[i+1]*t[j])+w*n[i+2]
      const d = Math.hypot(x,y,z)
      normals.set([x/d,y/d,z/d],i)
    }
    const data = new Uint8ClampedArray(4*pixels)
    paint({...split,normals},{width,height,data},new F(pixels),new F(normals.length),new F(normals.length),camera,false)
    const rgb = new Uint8Array(3*pixels)
    let hits = 0
    for (let i=0;i<pixels;i++) {
      if (data[i*4+3]) hits++
      rgb.set(data[i*4+3] ? data.subarray(i*4,i*4+3) : [19,26,38],3*i)
    }
    assert(hits>29000)
    writeFileSync('build/tangents-'+name+'.png',texturePNG({width,height,data:rgb}))
    return rgb
  }
  const ref = preview(native,'native')
  const result = preview(portable,'portable')
  assert.deepEqual(result,ref)
  console.log('Trace signed frames',a.count,'max component error',max,'identical lit views')
}
