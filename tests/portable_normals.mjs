import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {prepareSurface, updateNormals} from '../docs/site/goose-shading.mjs'
import {buildModel, initTrace, parseProject, poseModel} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {paint} from '../docs/site/trace-ui-paint.mjs'

const F=Float32Array, D=Float64Array
const close=(x,y)=>assert(Math.abs(x-y)<1e-6,`${x} differs from ${y}`)
const xyz=(a,i,x,y,z)=>[x,y,z].forEach((value,k)=>close(a[i*3+k],value))
const modes=[{weight:'area'},{weight:'uniform'},{weight:'angle'},{weight:'angle',fast:true}]
// Two chart copies of each corner along a right-angle fold. One
// triangle has eight times the area. The other ends at a sharper tip.
for (const P of [F,D]) for (const N of [F,D]) for (const {weight,fast} of modes) {
  const positions=P.of(0,0,0,1,0,0,0,1,0, 0,0,0,0,0,8,1,0,0)
  const weld=Int32Array.of(3,0,4,3,2,0), indices=Uint8Array.of(0,1,2,3,4,5)
  const out=new N(18).fill(99), faces=new D(7).fill(77), scratch=new D(7).fill(78)
  const result=updateNormals({positions,weld,indices},out,{weight,fast,faces,scratch})
  assert.deepEqual(result,{skipped:0,zero:0})
  assert.equal(faces[6],77)
  assert.equal(scratch[6],78)
  xyz(faces,0,0,0,1)
  xyz(faces,1,0,1,0)
  const y=weight==='area' ? 8 : 1, d=Math.hypot(y,1)
  for (const i of [0,3]) xyz(out,i,0,y/d,1/d)
  const a=weight==='angle' ? Math.atan(8) : y
  const b=weight==='angle' ? Math.PI/4 : 1
  for (const i of [1,5]) xyz(out,i,0,a/Math.hypot(a,b),b/Math.hypot(a,b))
  xyz(out,2,0,0,1)
  xyz(out,4,0,1,0)
  updateNormals({positions},out,{weight,fast})
  for (const i of [0,1,2]) xyz(out,i,0,0,1)
  for (const i of [3,4,5]) xyz(out,i,0,1,0)
  updateNormals({positions,weld},out,{weight,fast})
  for (const i of [0,3]) xyz(out,i,0,y/d,1/d)
}

const p=F.of(0,0,0, 1,0,0, 0,1,0, 0,0,9), n=new F(p.length)
for (const {weight,fast} of modes) {
  const faces=new D(9).fill(1)
  const run=indices=>updateNormals({positions:p,indices},n,{weight,fast,faces})
  assert.deepEqual(run([0,1,2,0,0,3]),{skipped:1,zero:1})
  xyz(n,0,0,0,1)
  xyz(n,3,0,0,0)
  xyz(faces,1,0,0,0)
  assert.deepEqual(run([0,1,2,0,2,1]),{skipped:0,zero:4})
  assert(n.every(x=>x===0))
  assert.deepEqual(run([]),{skipped:0,zero:4})
  // Losing the near edge in a subtraction must not erase the triangle.
  const tiny=2**-56, large=D.of(5*tiny,4*tiny,0, 4096,4096,0, 8*tiny,6*tiny,0)
  const q=new D(9)
  assert.deepEqual(updateNormals({positions:large},q,{weight,fast}),{skipped:0,zero:0})
  for (const i of [0,1,2]) xyz(q,i,0,0,-1)
}
// Cosine evaluation can overflow or underflow while the two edge
// products for the sine and dot are still representable.
for (const fast of [true,false]) for (const scale of [1e-90,1e90]) {
  const positions=D.of(0,0,0, 1,0,0, 1,1,0, 0,0,1).map(x=>scale*x)
  const out=new D(12)
  updateNormals({positions,indices:[0,1,2,0,3,1]},out,{weight:'angle',fast})
  xyz(out,0,0,2/Math.sqrt(5),1/Math.sqrt(5))
}
// Both faces meet the origin at the same small angle. Their areas
// fit in a double, but one dot product goes beyond the largest double.
// Check every placement of the overflowing corner in a triangle.
for (const fast of [true,false]) for (const scale of [1,1e155]) {
  const positions=D.of(0,0,0, 1,0,0, 1,.001,0, .001,0,1e-6).map(x=>scale*x)
  for (const indices of [[0,1,2,0,3,1],[2,0,1,1,0,3],[1,2,0,3,1,0]]) {
    const out=new D(12), scratch=new D(4)
    const stats=updateNormals({positions,indices},out,{weight:'angle',fast,scratch})
    assert.deepEqual(stats,{skipped:0,zero:0})
    xyz(out,0,0,Math.SQRT1_2,Math.SQRT1_2)
    close(scratch[0],2*Math.atan(.001))
    prepareSurface({indices,weld:[0,1,2,3]},{fast})(positions,out)
    xyz(out,0,0,Math.SQRT1_2,Math.SQRT1_2)
  }
}
// A representable angle of 1e-23 divided by 1e303 rounds to zero.
// Normal and tangent sums both need that corner's contribution.
for (const fast of [true,false]) {
  const positions=D.of(0,0,0, 1e163,0,0, 1e163,1e140,0, 1e150,0,1e127)
  for (const indices of [[0,1,2,0,3,1],[2,0,1,1,0,3],[1,2,0,3,1,0]]) {
    const out=new D(12)
    prepareSurface({indices,weld:[0,1,2,3]},{fast})(positions,out)
    xyz(out,0,0,Math.SQRT1_2,Math.SQRT1_2)
    updateNormals({positions,indices},out,{weight:'angle',fast})
    xyz(out,0,0,Math.SQRT1_2,Math.SQRT1_2)
  }
  const uv=D.of(0,0,1e-140,0,1e-140,1), out=new D(9), tangents=new D(9)
  prepareSurface({indices:[0,1,2],weld:[0,1,2],uv},{fast})(positions.slice(0,9),out,tangents)
  for (const row of [0,1,2]) {
    xyz(out,row,0,0,1)
    xyz(tangents,row,1,0,0)
  }
}
// The cross product fits in a double but its reciprocal does not.
// At 1e-161 dividing by the rounded length alone gives a 1.01-long
// face direction. Exercise the same case on a short U derivative.
for (const options of modes) for (const s of [1e-155,1e-161]) {
  const positions=D.of(0,0,0, s,0,0, 0,s,s)
  const out=new D(9), faces=new D(3), tangents=new D(9)
  const stats=updateNormals({positions},out,{...options,faces})
  assert.deepEqual(stats,{skipped:0,zero:0})
  xyz(faces,0,0,-Math.SQRT1_2,Math.SQRT1_2)
  for (const i of [0,1,2]) xyz(out,i,0,-Math.SQRT1_2,Math.SQRT1_2)
  const uv=D.of(0,0,1e155,0,0,1)
  prepareSurface({indices:[0,1,2],weld:[0,1,2],uv},{fast:options.fast})(positions,out,tangents)
  for (const i of [0,1,2]) {
    xyz(out,i,0,-Math.SQRT1_2,Math.SQRT1_2)
    xyz(tangents,i,1,0,0)
  }
}
// The exact components are [1,-1,1] times the smallest double.
// Rounding both partial products first makes the winding order matter.
const cyclic=[[0,1,2],[1,2,0],[2,0,1]]
for (const options of modes) for (const indices of cyclic) {
  const positions=D.of(0,0,0, 2,2,0, 1,3,2).map(x=>x*2**-538)
  const out=new D(9), faces=new D(3), u=1/Math.sqrt(3)
  const stats=updateNormals({positions,indices},out,{...options,faces})
  assert.deepEqual(stats,{skipped:0,zero:0})
  xyz(faces,0,u,-u,u)
  for (const i of indices) xyz(out,i,u,-u,u)
  prepareSurface({indices,weld:[0,1,2]},{fast:options.fast})(positions,out)
  for (const i of indices) xyz(out,i,u,-u,u)
}
for (const fast of [true,false]) {
  // Both dot and cross can round before measuring the incident angle.
  const p=D.of(0,0,0, 1,0,0, 1,1,1, 0,0,1).map(x=>x*2**-537)
  const indices=[0,1,2,0,3,1], out=new D(12), scratch=new D(4)
  const a=Math.atan(Math.SQRT2), y=Math.PI/2-a*Math.SQRT1_2, z=a*Math.SQRT1_2
  const d=Math.hypot(y,z)
  updateNormals({positions:p,indices},out,{weight:'angle',fast,scratch})
  close(scratch[0],Math.PI/2+a)
  xyz(out,0,0,y/d,z/d)
  prepareSurface({indices,weld:[0,1,2,3]},{fast})(p,out)
  xyz(out,0,0,y/d,z/d)

  // A tiny UV derivative with components in a 1:2 ratio.
  const vertices=D.of(0,0,0, 4,4,0, 4,-4,0).map(x=>x*2**-478)
  const uv=D.of(0,0, 2**598,.5, 2**598,1.5)
  for (const f of cyclic) {
    const tangent=new D(9)
    prepareSurface({indices:f,weld:[0,1,2],uv},{fast})(vertices,out.subarray(0,9),tangent)
    for (const i of f) xyz(tangent,i,1/Math.sqrt(5),2/Math.sqrt(5),0)
  }
  // The U derivative fits, but its product with the UV
  // determinant does not. Retain the direction in the divided form.
  const narrow=D.of(0,0,0, 2**-1023,0,0, 0,1,0), tangent=new D(9)
  const tinyUV=D.of(0,0, 1,0, 0,2**-200)
  const tall=D.of(0,0,0, 1,0,0, 0,2**900,0)
  const wideUV=D.of(0,0, 2**1023,0, 0,1)
  for (const [points,uv] of [[narrow,tinyUV],[tall,wideUV]]) {
    prepareSurface({indices:[0,1,2],weld:[0,1,2],uv},{fast})(points,out.subarray(0,9),tangent)
    for (const i of [0,1,2]) {
      xyz(out,i,0,0,1)
      xyz(tangent,i,1,0,0)
    }
  }
}
// A constant component may be too large to lift. A subnormal angle
// is irrelevant when the caller asks only for a unit face or an area.
{
  const s=2**-535, z=2**980, out=new D(9), faces=new D(3)
  const positions=D.of(0,0,z, 2*s,2*s,z, s,3*s,z)
  const uv=D.of(0,0,2**540,0,0,1), tangent=new D(9)
  prepareSurface({indices:[0,1,2],weld:[0,1,2],uv})(positions,out,tangent)
  xyz(out,0,0,0,1)
  xyz(tangent,0,Math.SQRT1_2,Math.SQRT1_2,0)
  assert.deepEqual(updateNormals({positions},out,{faces}),{skipped:0,zero:0})
  xyz(faces,0,0,0,1)
  const collapsed=D.of(0,0,z, 0,0,z, 0,0,z)
  assert.deepEqual(updateNormals({positions:collapsed},out),{skipped:1,zero:3})
  const repeated=D.of(0,0,0, 2**960,0,0, 2**960,0,0)
  for (const indices of [undefined,[0,1,1],[0,2,1],[2,2,2]]) {
    faces.fill(1)
    const stats=updateNormals({positions:repeated,indices},out,{faces})
    assert.deepEqual(stats,{skipped:1,zero:3})
    xyz(faces,0,0,0,0)
  }
  const thin=D.of(0,0,0, 2**45,0,0, 0,Number.MIN_VALUE,0)
  for (const weight of ['area','uniform']) {
    updateNormals({positions:thin},out,{weight,faces})
    xyz(faces,0,0,0,1)
    xyz(out,0,0,0,1)
  }
}
// A real-time path stores each intermediate result in the target
// precision. This asymmetric fan distinguishes it from a double sum.
const fan=F.of(0,0,0, 1,0,0, 0,.3,0, 0,.7,1, 0,-1.1,.05)
const ids=Uint16Array.of(0,1,2,0,1,3,0,1,4)
const low=new F(15), high=new D(15)
updateNormals({positions:fan,indices:ids},low)
updateNormals({positions:fan,indices:ids},high)
assert.equal(low[2],-.09480912238359451)
assert.equal(Math.fround(high[2]),-.09480911493301392)
for (let i=0;i<low.length;i++) close(low[i],high[i])
const check=(mesh,out=n,options={})=>updateNormals({positions:p,indices:[0,1,2],...mesh},out,options)
for (const indices of [[0,1],[0,1,-1],[0,1,4],[0,.1,2],new F(3)])
  assert.throws(()=>check({indices}),/Invalid/)
for (const weld of [[0],[1,1,1,-1],[4,2,3,1],new F(4)]) assert.throws(()=>check({weld}),/Invalid/)
for (const options of [{weight:'flat'},{fast:true},{weight:'angle',fast:0},{faces:new F(2)},{scratch:new D(3)},{scratch:new F(4)}])
  assert.throws(()=>check({},n,options),/Invalid/)
assert.throws(()=>check({positions:p.map((x,i)=>i===11 ? NaN : x)}),/position/)
assert.throws(()=>check({},p),/Overlapping/)
assert.throws(()=>check({indices:new Uint32Array(n.buffer,0,3)}),/Overlapping/)
assert.throws(()=>check({weld:new Uint16Array(n.buffer,0,4)}),/Overlapping/)
const shared=new D(15)
assert.throws(()=>check({},n,{faces:shared,scratch:shared}),/Overlapping/)
assert.throws(()=>check({},shared.subarray(0,12),{faces:shared}),/Overlapping/)
assert.throws(()=>check({positions:p.map(x=>x*1e30)}),/numeric range/)
check({},shared.subarray(0,12),{faces:shared.subarray(12)})
xyz(shared,4,0,0,1)

// Independent corner loop. Sum with a prescribed precision and obtain
// angles from the geometric sine and dot product.
function reference({positions:p,indices},weight) {
  const points=Array.from({length:p.length/3},(_,i)=>Array.from(p.subarray(3*i,3*i+3)))
  const total=points.map(()=>[0,0,0])
  const sub=(a,b)=>a.map((x,j)=>x-b[j])
  const dot=(a,b)=>a.reduce((s,x,j)=>s+x*b[j],0)
  const cross=([x,y,z],[a,b,c])=>[y*c-z*b,z*a-x*c,x*b-y*a]
  for (let h=0;h<indices.length;h+=3) {
    for (let k=0;k<3;k++) {
      const i=indices[h+k], a=points[i]
      const u=sub(points[indices[h+(k+1)%3]],a)
      const v=sub(points[indices[h+(k+2)%3]],a)
      const face=cross(u,v), area=Math.hypot(...face)
      const angle=Math.atan2(area,dot(u,v))
      const scale=weight==='area' ? 1 : (weight==='angle' ? angle : 1)/area
      face.forEach((value,j)=>total[i][j]+=value*scale)
    }
  }
  return F.from(total.flatMap(row=>row.map(x=>x/Math.hypot(...row))))
}
if (process.argv.includes('--trace')) {
  mkdirSync('build',{recursive:true})
  await initTrace(readFileSync('docs/site/trace.wasm'))
  const cat=parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
  const data=execFileSync('ffmpeg',['-loglevel','error','-i','docs/gallery/trace-cat.png',
    '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'],{maxBuffer:2*1024*1024})
  const model=buildModel(cat,{width:cat.width,height:cat.height,data})
  const width=480, height=320, pixels=width*height
  const camera={sy:Math.sin(-.54),cy:Math.cos(-.54),sp:Math.sin(.19),cp:Math.cos(.19),center:[0,0,0],k:510}
  const out=new D(model.positions.length)
  function view(pose,normals,name) {
    const data=new Uint8ClampedArray(4*pixels), rgb=new Uint8Array(3*pixels)
    paint({...pose,normals},{width,height,data},new F(pixels),new F(out.length),new F(out.length),camera,false)
    let hits=0
    for (let i=0;i<pixels;i++) {
      if (data[i*4+3]) hits++
      rgb.set(data[i*4+3] ? data.subarray(i*4,i*4+3) : [19,26,38],3*i)
    }
    assert(hits>22000)
    writeFileSync('build/normals-'+name+'.png',texturePNG({width,height,data:rgb}))
    return rgb
  }
  let rows=0, area
  for (const time of [0,.16,.41,.725,.91,1.25,1.36,2,2.38]) {
    const pose=poseModel(model,cat,time)
    for (const {weight,fast} of modes) {
      const expected=reference(pose,weight)
      const result=updateNormals(pose,out,{weight,fast})
      assert.deepEqual(result,{skipped:0,zero:0})
      const got=F.from(out)
      for (let i=0;i<got.length;i++) close(got[i],expected[i])
      rows+=out.length/3
      if (time!==.41 || weight==='angle') continue
      const original=view(pose,expected,weight+'-reference')
      const rendered=view(pose,got,weight)
      assert.deepEqual(rendered,original)
      if (weight==='area') area=rendered
      else assert(rendered.reduce((n,x,i)=>n+(x!==area[i]),0)>500)
    }
  }
  console.log('Checked',rows,'Trace normals across nine poses and both angle paths')
}
console.log('Portable normal weighting, welds, isolated vertices, thin faces and precision passed')
