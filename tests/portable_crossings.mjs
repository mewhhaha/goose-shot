// Compare a thickness bake to independent orthographic ray intersections.
// The control spans the frontmost and rearmost hits, including empty gaps.
import assert from 'node:assert/strict'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {buildModel, initTrace, parseProject, poseModel} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {rasterCrossings, rasterUV} from '../docs/site/goose-bake.mjs'

// A box exactly on sample boundaries owns only its high X and Y edges.
// Both diagonals, both windings and all cyclic vertex orders agree.
const splits = [[0,1,2, 0,2,3], [0,1,3, 1,2,3]]
const expected = [7,8,9,10, 13,14,15,16, 19,20,21,22, 25,26,27,28]
const quad = (lo,hi,z) => [lo,lo,z, hi,lo,z, hi,hi,z, lo,hi,z]
for (const sampleOffset of [0,.1,.25,.5,1]) for (const split of splits) {
  const positions = new Float64Array(quad(sampleOffset,4+sampleOffset,103.5))
  for (const sense of [1,-1]) for (let turn=0;turn<3;turn++) {
    const indices = Uint16Array.from(split,(_,i) =>
      split[3*Math.floor(i/3) + ((turn+sense*(i%3)+3)%3)])
    const cells = []
    const cost = rasterCrossings({positions,indices},6,6,(x,y,z,sign,face)=>{
      assert.equal(z,103.5)
      assert.equal(sign,sense)
      assert(face===0 || face===1)
      cells.push(x+6*y)
    },{sampleOffset,budget:50})
    assert.equal(cost,50)
    assert.deepEqual(cells.sort((a,b)=>a-b),expected)
  }
}

// UV texels deliberately include shared edges. A winding count needs
// exactly one crossing there. A flat depth tie must also stay in its slice.
const uvHits = new Uint8Array(64)
for (const tri of [[0,0,8,0,8,8],[0,0,8,8,0,8]])
  rasterUV(tri,8,8,(x,y)=>uvHits[x+y*8]++)
assert.equal(uvHits.filter(x=>x===2).length,8)
const count = new Uint8Array(64)
rasterCrossings({positions:quad(0,8,2),indices:splits[0]},8,8,(x,y)=>count[x+y*8]++)
assert(count.every(x=>x===1))
const plate = {positions:[0,0,103.5, 13,0,103.5, 0,13,103.5], indices:[0,1,2]}
let flat=0
rasterCrossings(plate,13,13,(_x,_y,z)=>{
  assert.equal(z,103.5)
  assert.equal(Math.round(z),104)
  flat++
})
assert.equal(flat,91)

// Two opposite copies of Z = X used to land in adjacent slices.
// Cyclic permutations must make the same choice at and near the tie.
const orders = [[0,1,2],[1,2,0],[2,0,1],[2,1,0],[1,0,2],[0,2,1]]
for (const depth of [1.1,1.1-Number.EPSILON,1.1+Number.EPSILON,-1.1]) {
  const positions = [0,0,0, 1.1,0,depth, 0,1.8,0]
  let balance=0, count=0
  rasterCrossings({positions,indices:orders.flat()},1,1,(x,y,z,sign)=>{
    assert.equal(z,depth/2.2)
    balance+=sign*Math.round(z)
    count++
  })
  assert.equal(count,6)
  assert.equal(balance,0)
}

// Rounding the differences from the far corner can erase the area
// entirely. The exact projection covers 144 samples along the diagonal.
const grazing = [208,208,1, 64,64,2, 64,64.00000000000001,3]
for (const indices of orders) {
  let n=0
  const mesh = {positions:grazing,indices}
  const cost = rasterCrossings(mesh,208,208,(x,y,z)=>{
    assert.equal(x,y)
    assert.equal(x,64+n++)
    assert(Math.abs(z-(1+(207.5-x)/144)) < 3e-16)
  },{minArea:1e-12})
  assert.equal(n,144)
  assert.equal(cost,144*144)
  assert.equal(rasterCrossings(mesh,208,208,assert.fail,{minArea:3e-12}),0)
}

// The hypotenuse goes through the sample. Its depth is the average
// of the last two values, even across a subnormal rounding boundary.
const tiny = Number.MIN_VALUE
for (const [b,c,expected] of [[tiny,2*tiny,2*tiny],[tiny,0,0],[1e308,-1e308,0]]) {
  const positions = [0,0,3, 1,0,b, 0,1,c]
  const values = []
  rasterCrossings({positions,indices:orders.flat()},1,1,(x,y,z)=>values.push(z))
  assert.deepEqual(values,Array(6).fill(expected))
}

// A depth product or the projected determinant itself can underflow.
for (const [positions,sampleOffset,expected] of [
  [[0,0,tiny, .75,0,tiny, 0,.75,2*tiny],.25,tiny],
  [[-1e-170,-1e-170,3, 1e-170,-1e-170,3, 0,1e-170,6],0,4.5]
]) {
  const values = []
  rasterCrossings({positions,indices:orders.flat()},1,1,(x,y,z)=>values.push(z),{sampleOffset})
  assert.deepEqual(values,Array(6).fill(expected))
}

// A sloped plane, a coincident reversed surface and a separate second
// layer. The callback preserves input face order even for identical hits.
const vertices = [-4,-4,-1, 4,-4,7, 4,4,23, -4,4,15]
const shell = {
  positions:[...vertices,...quad(-4,4,30)],
  indices:[...splits[1],...splits[1].slice().reverse(),4,5,6, 4,6,7]
}
const shellHits = [[],[],[],[]]
assert.equal(rasterCrossings(shell,2,2,(x,y,z,s,f)=>{
  shellHits[2*y+x].push([z,s,Math.floor(f/2)])
}),24)
for (let i=0;i<4;i++) {
  const z = 11 + i%2 + .5 + 2*(Math.floor(i/2)+.5)
  assert.deepEqual(shellHits[i],[[z,1,0],[z,-1,1],[30,1,2]])
}

const visit = () => {}
const box = {positions:quad(.5,4.5,1.5), indices:splits[0]}
let prior=0
assert.throws(()=>rasterCrossings(box,6,6,(_x,_y,_z,_s,face)=>{
  assert.equal(face,0)
  prior++
},{budget:49}),/budget/)
assert(prior>0)
assert.throws(()=>rasterCrossings(box,6,6,assert.fail,{budget:24}),/budget/)
assert.equal(rasterCrossings(box,6,6,assert.fail,{minArea:16.01}),0)
assert.equal(rasterCrossings(box,6,6,visit,{minArea:16}),50)
assert.equal(rasterCrossings({...box,positions:quad(6,7,1)},6,6,assert.fail,{budget:0}),0)
assert.equal(rasterCrossings({...box,indices:[0,1,0]},6,6,assert.fail),0)
assert.equal(rasterCrossings({positions:[],indices:[]},1,1,assert.fail),0)
for (const size of [-1,0,.5,Infinity,Number.MAX_SAFE_INTEGER])
  assert.throws(()=>rasterCrossings(box,size,1,visit),/Invalid/)
for (const options of [{budget:-1},{budget:1.5},{minArea:-1},{minArea:NaN},
                       {sampleOffset:-.1},{sampleOffset:1.1},{sampleOffset:NaN}])
  assert.throws(()=>rasterCrossings(box,1,1,visit,options),/Invalid/)
for (const indices of [[0,1],[0,1,-1],[0,1,.5],[0,1,4],[0,1,NaN]])
  assert.throws(()=>rasterCrossings({...box,indices},1,1,visit),/Invalid/)
for (const positions of [[0],quad(0,1,NaN),quad(0,Infinity,2),quad(0,1e200,1)])
  assert.throws(()=>rasterCrossings({...box,positions},1,1,visit),/Invalid/)
assert.throws(()=>rasterCrossings(box,1,1,0),/Invalid/)

const width = 448, height = 288, size = width * height
mkdirSync('build', {recursive:true})
await initTrace(readFileSync('docs/site/trace.wasm'))
const cat = parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
const {positions,indices} = poseModel(buildModel(cat),cat,.65)
const p = new Float64Array(positions.length)
const ca = Math.cos(.9), sa = Math.sin(.9), cb = Math.cos(.45), sb = Math.sin(.45)
let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity
for (let i=0; i<p.length; i+=3) {
  const x = positions[i], y = positions[i+1], z = positions[i+2]
  const t = z*ca - x*sa
  p[i] = x*ca + z*sa
  p[i+1] = -y*cb + t*sb
  p[i+2] = y*sb + t*cb
  x0 = Math.min(x0,p[i]); x1 = Math.max(x1,p[i])
  y0 = Math.min(y0,p[i+1]); y1 = Math.max(y1,p[i+1])
}
const scale = Math.min((width-36)/(x1-x0),(height-36)/(y1-y0))
for (let i=0; i<p.length; i+=3) {
  p[i] = width/2 + scale*(p[i] - (x0+x1)/2)
  p[i+1] = height/2 + scale*(p[i+1] - (y0+y1)/2)
}

// Direct barycentric tests on this off-axis view. None of its samples lie
// exactly on an edge. Sorting these hits gives a geometric length in metres.
const rays = Array.from({length:size},()=>[])
for (let k=0; k<indices.length; k+=3) {
  const a=3*indices[k], b=3*indices[k+1], c=3*indices[k+2]
  const ux=p[b]-p[a], uy=p[b+1]-p[a+1], vx=p[c]-p[a], vy=p[c+1]-p[a+1]
  const det=ux*vy-uy*vx
  if (!det) continue
  const bottom=Math.max(p[a+1],p[b+1],p[c+1])
  const right=Math.max(p[a],p[b],p[c])
  for (let j=Math.floor(Math.min(p[a+1],p[b+1],p[c+1])); j<=bottom; j++) {
    for (let i=Math.floor(Math.min(p[a],p[b],p[c])); i<=right; i++) {
      const x=i+.5-p[a], y=j+.5-p[a+1]
      const u=(x*vy-y*vx)/det, v=(y*ux-x*uy)/det
      if (u<0 || v<0 || u+v>1) continue
      assert(u>0 && v>0 && u+v<1)
      rays[j*width+i].push({z:p[a+2]+u*(p[b+2]-p[a+2])+v*(p[c+2]-p[a+2]),sign:Math.sign(det)})
    }
  }
}

const signed = new Float64Array(size), winding = new Int32Array(size), hits = new Int32Array(size)
rasterCrossings({positions:p,indices},width,height,(x,y,z,sign)=>{
  const at=y*width+x
  signed[at] -= z*sign
  winding[at] += sign
  hits[at]++
})
let covered=0, maximum=0, multi=0, errors=0
const reference = new Float64Array(size), envelope = new Float64Array(size)
for (let i=0; i<size; i++) {
  const ray = rays[i].sort((a,b)=>a.z-b.z)
  assert.equal(winding[i],0)
  assert.equal(hits[i],ray.length)
  if (!ray.length) continue
  covered++
  if(ray.length>2) multi++
  envelope[i] = ray.at(-1).z - ray[0].z
  let inside=0, last=ray[0].z
  for(const {z,sign} of ray) {
    reference[i] += (z-last)*inside
    inside += sign
    last=z
  }
  maximum=Math.max(maximum, Math.abs(reference[i]-signed[i]))
  if (Math.abs(reference[i]-envelope[i])>1e-8) errors++
}
assert(covered>20000 && multi>400)
assert.equal(errors,multi)
assert(maximum < 1e-10)
assert(signed.every(value=>value>=0))
console.log('Thickness matched on',covered,'rays. Max error',maximum,'m. The outer span missed',errors,'gaps.')
function color(depth) {
  const data = new Uint8Array(3*size)
  const stops=[[13,23,37],[17,85,110],[16,162,165],[142,217,180],[251,218,122],[254,250,227]]
  for (let i=0; i<size; i++) {
    const h = Math.min(5,Math.max(0,depth[i]*23))
    const n = Math.min(Math.floor(h),4)
    for (let j=0; j<3; j++) data[i*3+j]=Math.round(stops[n][j]+(stops[n+1][j]-stops[n][j])*(h-n))
  }
  return data
}
const images = {reference:color(reference), signed:color(signed), envelope:color(envelope)}
assert(Buffer.from(images.reference).equals(images.signed))
assert(!Buffer.from(images.reference).equals(images.envelope))
for (const [name,data] of Object.entries(images))
  writeFileSync('build/crossings-'+name+'.png',texturePNG({width,height,data}))
