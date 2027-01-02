import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {buildModel, exportGLB, initTrace, parseProject} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {projectedRaster} from '../docs/site/goose-raster.mjs'

const clip = (near,far) => ({scale:-2*far*near/(far-near), bias:(far+near)/(far-near)})
function plane(pinhole, reverse) {
  // Intersect a ray directly with z = 2 + .75x. Both the near and far
  // plane cut through this tilted quad. Extra lanes carry the original XY.
  // Place analytic borders away from pixel centres. Exact edge ownership
  // is tested separately using exactly representable screen coordinates.
  const width=93, height=67, n=width*height, f=50.23, near=1.401, far=2.594
  const perspective = pinhole ? clip(near,far) : undefined
  const project = (x,y) => {
    const z=2+.75*x, d=pinhole ? z : 1
    return [width/2+f*x/d, height/2-f*y/d, pinhole ? 1/z : 2*(z-near)/(far-near)-1, x, y]
  }
  const p = [...project(-1,.8), ...project(1,.8), ...project(1,-.8), ...project(-1,-.8)]
  const indices = reverse ? [2,1,0,3,2,0] : [0,1,2,0,2,3]
  const depth = new Float64Array(n).fill(Infinity)
  const xy = new Float64Array(n*2).fill(NaN)
  const draw = projectedRaster({width,height,depth}, {
    perspective, winding:reverse ? 'ccw' : 'cw',
    write(at,face,a,b,c) {
      assert(Math.abs(a+b+c-1)<1e-12 && Math.min(a,b,c)>=0)
      const i=5*indices[3*face], j=5*indices[3*face+1], k=5*indices[3*face+2]
      for (let l=3;l<5;l++) xy[2*at+l-3] = p[i+l]*a+p[j+l]*b+p[k+l]*c
    }
  })
  draw({positions:new Float64Array(p), indices:new Uint16Array(indices), stride:5})
  let hits = 0
  for (let y=0;y<height;y++) for (let x=0;x<width;x++) {
    const i=x+y*width, dx=(x+.5-width/2)/f, dy=(height/2-y-.5)/f
    const z=pinhole ? 2/(1-.75*dx) : 2+.75*dx, d=pinhole ? z : 1
    const visible = z>=near && z<=far && Math.abs(dx*d)<=1 && Math.abs(dy*d)<=.8
    assert.equal(Number.isFinite(depth[i]),visible)
    if (!visible) continue
    hits++
    assert(Math.abs(xy[2*i]-dx*d)<1e-12 && Math.abs(xy[2*i+1]-dy*d)<1e-12)
    const expected = pinhole ? (far+near-2*far*near/z)/(far-near) : 2*(z-near)/(far-near)-1
    assert(Math.abs(depth[i]-expected)<1e-12)
  }
  assert(hits>1000)
}
for (const pinhole of [true,false]) for (const reverse of [true,false]) plane(pinhole,reverse)

// Exact diagonal, screen-space boundaries and constant clip-plane depths.
for (const z of [-1,1]) for (const indices of [[0,1,2,0,2,3], [3,2,0,2,1,0]]) {
  const width=63, depth=new Float64Array(width*width).fill(Infinity)
  let visits=0
  const draw=projectedRaster({width,height:width,depth},{write(){ visits++ }})
  const corners=[.5,.5,z, width-.5,.5,z, width-.5,width-.5,z, .5,width-.5,z]
  draw({positions:corners,indices})
  assert(depth.every(value=>value===z))
  assert.equal(visits,depth.length)
}

// Evaluate the actual perspective coefficients at both clip endpoints.
// For example, .1 through 10 gives -1.0000000000000002 on the near plane.
for (const near of [.001,.005,.01,.025,.1,.3,.45,1,2,2.5]) for (const far of [3,5,10,20,40,100,800,1024]) {
  const depth = new Float64Array(1)
  const draw = projectedRaster({width:1,height:1,depth},{perspective:clip(near,far)})
  for (const Type of [Float32Array,Float64Array]) {
    for (const [d,z] of [[near,-1],[far,1],[near*.9999,Infinity],[far*1.0001,Infinity]]) {
      const q=1/d
      depth.fill(Infinity)
      draw({positions:new Type([0,0,q, 2,0,q, 0,2,q])})
      if (z === Infinity) assert.equal(depth[0],z)
      else {
        const tolerance=Type===Float32Array ? 1e-6 : 1e-14
        assert(depth[0] >= -1 && depth[0] <= 1 && Math.abs(depth[0]-z)<tolerance)
      }
    }
  }
}

const depth = new Float32Array(16).fill(Infinity), target = {width:4,height:4,depth}
const triangle = {positions:[0,0,0, 4,0,0, 0,4,0]}
const draw = projectedRaster(target,{budget:48})
assert.equal(draw(triangle),16)
assert.equal(depth.filter(z=>z===0).length,10)
assert.equal(draw({positions:[0,0,-1, 4,0,-1, 0,4,-1]}),32)
assert.equal(draw(triangle),48)
assert.equal(depth.filter(z=>z===-1).length,10)
assert.throws(()=>draw(triangle),/budget/)
depth.fill(Infinity)
for (const option of [{winding:'ccw'}, {minArea:16}, {perspective:clip(.1,10)}])
  projectedRaster(target,{...option,write:assert.fail})(triangle)
assert(depth.every(z=>z===Infinity))
for (const option of [{winding:'side'}, {perspective:{}}, {perspective:{scale:0,bias:1}},
                      {minArea:-1}, {budget:.5}, {write:true}])
  assert.throws(()=>projectedRaster(target,option), /options/)
assert.throws(()=>projectedRaster({...target,width:5}), /target/)
const validate = projectedRaster(target)
for (const mesh of [{stride:2},{indices:[1,2,3]},{indices:[NaN,1,2]},{indices:[0,1]},
                    {positions:[0,0,Infinity, 4,0,1, 0,4,1]}])
  assert.throws(()=>validate({...triangle,...mesh}), /projected/)
console.log('Tilted plane intersections, interpolation, depth, clipping, winding and budgets passed')

if (process.argv.includes('--native')) {
  // Rotate Trace's authored cat before exporting. Use the same rounded
  // vertex positions for the native camera and the canvas pinhole.
  mkdirSync('build',{recursive:true})
  await initTrace(readFileSync('docs/site/trace.wasm'))
  const cat = parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
  cat.joints = []; cat.poses = []
  const model = buildModel(cat)
  const width=480, height=320, n=width*height, f=1024, near=.1, far=5
  const co=Math.cos(.52), si=Math.sin(.52)
  for (const p of [model.positions,model.normals]) for (let i=0;i<p.length;i+=3) {
    const x=p[i], z=p[i+2]
    p[i]=x*co+z*si
    p[i+2]=z*co-x*si
  }
  const glb=Buffer.from(exportGLB(model,cat)), length=glb.readUInt32LE(12)
  const doc = JSON.parse(glb.toString('utf8',20,20+length))
  doc.buffers[0].uri='pinhole.bin'
  doc.cameras=[{type:'perspective',perspective:{
    aspectRatio:width/height,yfov:2*Math.atan(height/(2*f)),znear:near,zfar:far}}]
  doc.scenes[0].nodes.push(doc.nodes.push({camera:0,translation:[0,0,2]})-1)
  writeFileSync('build/pinhole.gltf',JSON.stringify(doc))
  writeFileSync('build/pinhole.bin',glb.subarray(28+length))
  execFileSync('build/tests/orbit',['--allow-files','.','--allow-fork','--',
    '--input','build/pinhole.gltf','--input-camera','0','--at','f0','--size',width+'x'+height,
    '--spp','1','--pass','depth','--still','build/pinhole.pfm','--jobs','2'])
  const pfm=readFileSync('build/pinhole.pfm'), header='PF\n'+width+' '+height+'\n-1.0\n'
  assert.equal(pfm.subarray(0,header.length).toString(),header)
  assert.equal(pfm.length,header.length+12*n)
  const p = model.positions, positions = new Float64Array(p.length), perspective = clip(near,far)
  for (let i=0;i<p.length;i+=3) {
    const q=1/(2-p[i+2])
    positions[i]=width/2+f*p[i]*q
    positions[i+1]=height/2-f*p[i+1]*q
    positions[i+2]=q
  }
  const depth = new Float64Array(n).fill(Infinity)
  projectedRaster({width,height,depth},{perspective})({positions,indices:model.indices})
  const native = new Uint8Array(3*n), portable = new Uint8Array(3*n)
  function color(rgb,i,z) {
    if (!z) rgb.set([14,24,44],i*3)
    else {
      const t=Math.max(0,Math.min(1,(2.21-z)*2.1))
      rgb.set([39+212*t,95+105*t,180-90*t].map(Math.round),i*3)
    }
  }
  let max=0, hits=0, missing=0
  for (let y=0;y<height;y++) for (let x=0;x<width;x++) {
    const i=y*width+x, z=pfm.readFloatLE(header.length+12*((height-1-y)*width+x))
    const sample=Number.isFinite(depth[i]) ? perspective.scale/(depth[i]-perspective.bias) : 0
    if (!!z !== !!sample) missing++
    if (z && sample) { hits++; max=Math.max(max,Math.abs(z-sample)) }
    color(native,i,z)
    color(portable,i,sample)
  }
  console.log('Native and canvas perspective',hits,'coverage mismatches',missing,'max depth error',max)
  for (const [name,data] of [['native',native], ['canvas',portable]])
    writeFileSync('build/pinhole-'+name+'.png',texturePNG({width,height,data}))
  assert.equal(missing,0)
  assert(hits>20000 && max<.00001)
}
