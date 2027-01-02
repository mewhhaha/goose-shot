import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {tangentCharts} from '../docs/site/goose-tangent.mjs'
import {prepareSurface} from '../docs/site/goose-shading.mjs'
import {buildModel, initTrace, parseProject, poseModel} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {paint} from '../docs/site/trace-ui-paint.mjs'
const F=Float32Array
const close = (x,y)=>assert(Math.abs(x-y)<1e-6,`${x} differs from ${y}`)
function vector(a,i,v) {
  for (let k=0;k<v.length;k++) close(a[i+k],v[k])
}

// Two perpendicular triangles, each with its own UV chart. One chart
// is mirrored. The second panel is much longer than the first.
const fold = {
  indices:[0,1,2,3,4,5], weld:[0,1,2,0,3,1],
  uv:new F([0,0,1,0,0,1, 1,0,0,0,1,1])
}
const controls=new Float64Array([0,0,0, 1,0,0, 0,1,0, 0,0,8])
const expanded=F.from({length:18},(_,i)=>controls[3*fold.weld[Math.floor(i/3)]+i%3])
for (const fast of [true,false]) for (const invertV of [false,true]) {
  const update=prepareSurface(fold,{positions:'controls',fast,invertV})
  const n=new F(18), t=new F(24), w=invertV ? -1 : 1, h=Math.SQRT1_2
  update(controls,n,t)
  vector(n,0,[0,h,h])
  vector(n,9,[0,h,h])
  vector(t,0,[1,0,0,w])
  vector(t,12,[0,h,-h,-w])
  const a=Math.atan(8), b=Math.PI/4, len=Math.hypot(a,b)
  vector(n,3,[0,a/len,b/len])
  vector(n,15,[0,a/len,b/len])
  const xyz=new Float64Array(18), normals=new Float64Array(18)
  const run=prepareSurface(fold,{fast})
  run(expanded,normals,xyz)
  const only=prepareSurface({...fold,uv:null},{fast})
  const liner=new F(18)
  only(expanded,liner)
  for (let i=0;i<18;i++) {
    close(xyz[i],t[i+Math.floor(i/3)])
    close(normals[i],n[i])
    assert.equal(liner[i],n[i])
  }
  assert.throws(()=>run(new F(18),n,t),/Collapsed/)
  run(expanded,n,t)
  vector(n,0,[0,h,h])
}

const flat = {indices:new Uint16Array([0,1,2]),weld:Uint32Array.of(0,1,2),uv:new F([0,0,1,0,0,1])}
const skinny=new Float64Array([0,0,0, 0,1,0, 1e17,0,0])
const nr=new F(9), tr=new F(12)
// The angle at vertex 2 rounds to zero if evaluated as pi-A-B.
const update=prepareSurface(flat,{fast:true})
// Even when opposing contributions cancel exactly in geometry, changing
// the face origin or edge length can leave a small floating point sum.
for (const fast of [true,false]) {
  const opposite=prepareSurface({indices:[0,1,2,1,0,2],weld:[0,1,2]},{fast})
  const p=F.of(1,.1,2, 2,2,.1, 1,0,2)
  assert.throws(()=>opposite(p,new F(9)),/normal/)
  const turns=prepareSurface({
    indices:[0,1,2,0,3,4], weld:[0,1,2,3,4],
    uv:F.of(0,0,1,0,0,1,1,0,0,1)
  },{fast})
  const q=F.of(0,0,0, 1,1,0, -1,1,0, -3,-3,0, 3,-3,0)
  assert.throws(()=>turns(q,new F(15),new F(20)),/tangent/)
  const direct=prepareSurface(flat,{fast})
  direct(skinny,nr,tr)
  vector(nr,6,[0,0,-1])
  vector(tr,8,[0,1,0,1])
}
update(skinny,nr,tr)
vector(nr,6,[0,0,-1])
vector(tr,8,[0,1,0,1])
// A distant corner can lose the edge between two almost coincident
// points. Test the UV determinant, normal, angle and tangent separately.
for (const P of [Float32Array,Float64Array]) for (const fast of [true,false]) {
  const d=2**-56, s=4096, h=Math.SQRT1_2
  const wide=P.of(s,s,5*s*d,4*s*d,8*s*d,6*s*d)
  const far=P.of(s,s,0,5*s*d,4*s*d,0,8*s*d,6*s*d,0)
  const rotated=P.of(0,0,0,1,-1,0,1e17,1e17,0)
  const xy=P.of(0,0,0,1,0,0,0,1,0)
  for (const indices of [[0,1,2],[1,2,0],[2,0,1]]) {
    for (const [p,uv,dir] of [[xy,wide,-1],[far,flat.uv,0],[rotated,flat.uv,1]]) {
      const job=prepareSurface({indices,uv,weld:flat.weld},{fast,minDoubleArea:1e-13,minUVDet:1e-10})
      job(p,nr,tr)
      for (let k=0;k<3;k++) {
        vector(nr,k*3,[0,0,1])
        vector(tr,k*4,dir ? [dir*h,-dir*h,0,1] : [-h,-h,0,1])
      }
    }
  }
}

const snapshot=structuredClone(flat)
const frozen=prepareSurface(snapshot)
for (const a of Object.values(snapshot)) a.fill(0)
frozen(skinny,nr,tr)
vector(nr,6,[0,0,-1])

for (const bad of [{indices:[]},{indices:[0,1]},{indices:[1,0,3]},{indices:[0,1,1.5]},
  {weld:[0,-1,2]},{weld:[0,1,3]},{weld:[1,.5,2]},{uv:new F(4)},{uv:new F(6)},{uv:new F(6).fill(NaN)}])
  assert.throws(()=>prepareSurface({...flat,...bad}),/surface|UV/)
for (const bad of [{positions:'cloth'},{fast:1},{minDoubleArea:Infinity},{minUVDet:-1},{invertV:0}])
  assert.throws(()=>prepareSurface(flat,bad),/options/)
assert.throws(()=>prepareSurface(flat,{minUVDet:1}),/Degenerate/)
assert.throws(()=>prepareSurface({...flat,indices:[0,1,2,0,2,1]}),/mirrored/)
assert.throws(()=>prepareSurface({...flat,uv:null,indices:[0,1,2,0,2,1]})(skinny,nr),/normal/)
assert.throws(()=>prepareSurface(flat,{minDoubleArea:1e17})(skinny,nr,tr),/Collapsed/)
assert.throws(()=>update(skinny,nr),/streams/)
assert.throws(()=>update(skinny,nr,new F(11)),/streams/)
assert.throws(()=>update(new F(9).fill(Infinity),nr,tr),/Collapsed/)
assert.throws(()=>update(skinny,skinny,tr),/Overlapping/)
assert.throws(()=>update(skinny,tr.subarray(2,11),tr),/Overlapping/)
assert.throws(()=>update(skinny,nr,new F(skinny.buffer,4,12)),/Overlapping/)
const joined=new F(30)
joined.set(skinny)
update(joined.subarray(0,9),joined.subarray(9,18),joined.subarray(18))
vector(joined,15,[0,0,-1])
// Both the chart and its control can occupy the last 16-bit slot or
// the first slot requiring a wider snapshot.
for (const last of [65535,65536]) {
  const weld=new Uint32Array(last+1), p=new F(weld.length*3)
  weld.set([0,1,2])
  weld[last]=last
  p.set([0,0,0, 1,0,0, 0,1,0])
  p[3*last+2]=1
  const n=new F(p.length), expected=1/Math.sqrt(3)
  prepareSurface({weld,indices:[0,1,2,last,1,2]},{positions:'controls'})(p,n)
  vector(n,0,[0,0,1])
  vector(n,3*last,[expected,expected,expected])
}
console.log('Welded angles, signed seams, normal-only and morph streams, snapshots and invalid surfaces passed')

// A direct geometric reference for an independent posed frame. Derive
// each direction from UV-scaled edges and measure corner angles with acos.
function reference(mesh,positions) {
  const {indices,weld,uv}=mesh
  const p=k=>positions.subarray(3*k,3*k+3)
  const dot=(a,b)=>a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
  const sub=(a,b)=>[a[0]-b[0],a[1]-b[1],a[2]-b[2]]
  const cross=(a,b)=>[a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]
  const unit=a=>a.map(x=>x/Math.hypot(...a))
  const add=(a,i,v,weight)=>{ for (let k=0;k<3;k++) a[3*i+k]+=v[k]*weight }
  const normals=new Float64Array(positions.length), along=normals.slice(), hand=new Int8Array(weld.length)
  for (let f=0;f<indices.length;f+=3) {
    const [a,b,c]=indices.subarray(f,f+3), x=sub(p(b),p(a)), y=sub(p(c),p(a))
    const face=unit(cross(x,y))
    const v=uv[2*b+1]-uv[2*a+1], w=uv[2*c+1]-uv[2*a+1]
    const sign=Math.sign((uv[2*b]-uv[2*a])*w-v*(uv[2*c]-uv[2*a]))
    const u=unit(x.map((s,k)=>sign*(s*w-y[k]*v)))
    for (let d=0;d<3;d++) {
      const i=indices[f+d], j=indices[f+(d+1)%3], k=indices[f+(d+2)%3]
      const cosine=dot(unit(sub(p(j),p(i))),unit(sub(p(k),p(i))))
      const angle=Math.acos(Math.max(-1,Math.min(1,cosine)))
      add(normals,weld[i],face,angle)
      add(along,i,u,angle)
      hand[i]=sign
    }
  }
  const n=new F(positions.length), t=new F(4*weld.length)
  for (let i=0;i<weld.length;i++) {
    const k=3*weld[i]
    const a=unit([...normals.subarray(k,k+3)]), u=[...along.subarray(3*i,3*i+3)]
    const v=unit(cross(cross(a,u),a))
    n.set(a,3*i); t.set([...v,hand[i]],4*i)
  }
  return {n,t}
}

if (process.argv.includes('--trace')) {
  mkdirSync('build',{recursive:true})
  await initTrace(readFileSync('docs/site/trace.wasm'))
  const cat = parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
  const data = execFileSync('ffmpeg',['-loglevel','error','-i','docs/gallery/trace-cat.png',
    '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'],{maxBuffer:2*1024*1024})
  const model = buildModel(cat,{width:cat.width,height:cat.height,data})
  const charts = tangentCharts({...model,uv:model.uvs})
  const ids=Uint32Array.from({length:model.positions.length/3},(_,i)=>i)
  const weld=charts.copy(ids,1), indices=charts.indices, uv=charts.copy(model.uvs,2)
  const base=prepareSurface({indices,uv,weld},{positions:'controls'})
  const moving=prepareSurface({indices,uv,weld},{fast:true})
  const n1=new F(3*weld.length), n2=n1.slice(), t1=new F(4*weld.length), t2=t1.slice()
  assert.equal(cat.joints.length,23)
  assert.equal(weld.length,9504)
  let max=0, rows=0
  for (const time of [0,.16,.41,.725,.91,1.25,1.36,2,2.38,2.75,.41]) {
    const pose=poseModel(model,cat,time), p=charts.copy(pose.positions,3)
    base(pose.positions,n1,t1)
    moving(p,n2,t2)
    for (let i=0;i<n1.length;i++) max=Math.max(max,Math.abs(n1[i]-n2[i]))
    for (let i=0;i<t1.length;i++) {
      max=Math.max(max,Math.abs(t1[i]-t2[i]))
      if (i%4===3) assert.equal(t2[i],charts.tangents[i])
    }
    for (let i=0;i<weld.length;i++) for (let k=0;k<3;k++) assert.equal(n2[3*i+k],n2[3*weld[i]+k])
    rows+=weld.length
    if (time!==.725) continue
    const ref=reference({indices,weld,uv},p)
    for (let i=0;i<n1.length;i++) close(ref.n[i],n2[i])
    for (let i=0;i<t1.length;i++) close(ref.t[i],t2[i])
    const width=480, height=320, pixels=width*height
    const camera = {sy:Math.sin(-.44),cy:Math.cos(-.44),sp:Math.sin(.22),
      cp:Math.cos(.22),center:[0,0,0],k:512}
    function view(n,t,name) {
      // Use the same signed, tilted normal sample on both UV charts.
      const normals = new F(p.length)
      for (let i=0,j=0;i<normals.length;i+=3,j+=4) {
        const s=-.3*t[j+3]
        const x=.4*t[j]  +s*(n[i+1]*t[j+2]-n[i+2]*t[j+1])+n[i]
        const y=.4*t[j+1]+s*(n[i+2]*t[j]-n[i]*t[j+2])+n[i+1]
        const z=.4*t[j+2]+s*(n[i]*t[j+1]-n[i+1]*t[j])+n[i+2]
        const d=Math.hypot(x,y,z)
        normals.set([x/d,y/d,z/d],i)
      }
      const data=new Uint8ClampedArray(4*pixels), rgb=new Uint8Array(3*pixels)
      const posed={...pose,positions:p,indices,normals,uvs:uv,colors:charts.copy(pose.colors,3)}
      paint(posed,{width,height,data},new F(pixels),new F(p.length),new F(p.length),camera,false)
      let hits=0
      for (let i=0;i<pixels;i++) {
        if (data[i*4+3]) hits++
        rgb.set(data[i*4+3] ? data.subarray(i*4,i*4+3) : [19,26,38],3*i)
      }
      assert(hits>26000)
      writeFileSync('build/shading-'+name+'.png',texturePNG({width,height,data:rgb}))
      return rgb
    }
    const expected=view(ref.n,ref.t,'reference')
    const result=view(n2,t2,'moving')
    assert.deepEqual(result,expected)
  }
  assert(max<1e-6)
  console.log('Trace welded frame rows',rows,'max component error',max,'identical lit views')
}
