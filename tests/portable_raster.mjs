import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {buildModel, exportGLB, initTrace, parseProject} from '../docs/site/trace-core.mjs'
import {texturePNG} from '../docs/site/trace-colors.mjs'
import {paint} from '../docs/site/trace-ui-paint.mjs'
import {rasterOrtho} from '../docs/site/goose-raster.mjs'

// The diagonal belongs to exactly one face, regardless of winding. In
// inclusive mode both faces must be observable to a section-plane test.
const rect = {positions:[0,0,1, 4,0,1, 4,4,1, 0,4,1], indices:[0,1,2, 0,2,3],
              normals:[0,3,0, 0,0,4, 0,3,0, 0,0,4], tangents:[1,0,0, 0,2,0, 1,0,0, 0,2,0],
              uv:[0,0, 1,0, 1,1, 0,1]}
const buffers = {width:5,height:5,depth:new Float32Array(25), ids:new Uint16Array(25),
                 coords:new Float64Array(50), normals:new Float64Array(75), tangents:new Float64Array(75)}
for (const indices of [rect.indices, [2,1,0,3,2,0]]) {
  for (const inclusive of [false,true]) {
    const seen = new Uint8Array(25)
    buffers.depth.fill(-Infinity)
    const calls = []
    const cost = rasterOrtho({...rect,indices},buffers,{labels:[31,32],inclusive,
      accept(x,y,z,at,face,a,b,c) {
        seen[at]++
        assert.equal(at,y*5+x)
        assert.equal(z,1)
        assert.equal(a+b+c,1)
        return true
      }, write(at,face) { calls.push(at); assert.equal(buffers.ids[at],31+face) }})
    assert.equal(cost,inclusive ? 50 : 32)
    assert.equal(calls.length,inclusive ? 25 : 16)
    for (let i=0;i<25;i++) {
      const x=i%5, y=Math.floor(i/5)
      const hits = inclusive ? 1 + Number(x===y) : Number(x<4 && y<4)
      assert.equal(seen[i],hits)
      assert.equal(buffers.depth[i],hits ? 1 : -Infinity)
      if (!hits) continue
      assert.equal(buffers.coords[i*2],x/4)
      assert.equal(buffers.coords[i*2+1],y/4)
      assert.equal(buffers.tangents[i*3],1-Math.abs(x-y)/4)
      assert.equal(buffers.tangents[i*3+1],Math.abs(x-y)/2)
      assert(Math.abs(Math.hypot(...buffers.normals.subarray(i*3,i*3+3))-1) < 1e-14)
    }
  }
}
buffers.ids.fill(0)
buffers.depth.fill(-Infinity)
rasterOrtho(rect, buffers, {clip:[1,2,3,4],cull:'back',id:7,accept:x=>x>1})
assert.deepEqual([...buffers.ids.keys()].filter(i=>buffers.ids[i]===7),[12,17])
rasterOrtho(rect, buffers, {cull:'front',write:assert.fail})
rasterOrtho(rect, buffers, {accept:()=>false,write:assert.fail})
rasterOrtho({...rect,indices:[0,0,1]}, buffers, {write:assert.fail})
for (const options of [{cull:'bad'},{epsilon:.5},{budget:15},{labels:[0,65536]},{clip:[0,0,6,5]},
                       {depthWrite:0},{earlyDepth:1},{depthWrite:null},{earlyDepth:'false'}])
  assert.throws(()=>rasterOrtho(rect,buffers,options),/orthographic|budget/)
assert.throws(()=>rasterOrtho({...rect,indices:[0,1,4]},buffers),/index/)
assert.throws(()=>rasterOrtho({...rect,uv:[]},buffers),/streams/)
assert.throws(()=>rasterOrtho({...rect,positions:[NaN,...rect.positions.slice(1)]},buffers),/projection/)
assert.throws(()=>rasterOrtho(rect,{...buffers,depth:new Float64Array(26)}),/target/)

// Each clipped quad covers four pixels away from the diagonal. The first
// row is under an opaque surface, the second is open. The left column is
// discarded by a texture mask. The remaining pixel sees two overlays.
for (const Type of [Float32Array,Float64Array]) for (const inclusive of [false,true]) {
  for (const earlyDepth of [false,true]) for (const depthWrite of [false,true]) {
    const depth = new Type(25).fill(-Infinity)
    depth[10] = 4
    depth[11] = 2
    const before = depth.slice()
    const ids = new Uint16Array(25), coords = new Type(50)
    const read = [], written = []
    const layers = {...rect,positions:[...rect.positions.map((p,i)=>i%3===2 ? 2 : p),...rect.positions],
      indices:[...rect.indices,...rect.indices.map(i=>i+4)], uv:[...rect.uv,...rect.uv.map(u=>u/2)]}
    const cost = rasterOrtho(layers,{width:5,height:5,depth,ids,coords},{
      labels:[1,2,3,4], inclusive, depthWrite, earlyDepth, clip:[0,2,2,4],
      accept(x,y,z,at) { read.push(at); return x===1 },
      write(at,face) { written.push([at,face,depth[at],ids[at],coords[at*2]]) }
    })
    assert.equal(cost,16)
    assert.deepEqual(read,earlyDepth ? (depthWrite ? [15,16,15] : [15,16,15,16]) :
      [10,11,15,16,10,11,15,16])
    assert.deepEqual(written,depthWrite ? [[16,1,2,2,.25]] :
      [[16,1,-Infinity,2,.25],[16,3,-Infinity,4,.125]])
    if (depthWrite) before[16] = 2
    assert.deepEqual(depth,before)
    assert.equal(ids.reduce((a,b)=>a+b),depthWrite ? 2 : 4)
  }
  // This includes the closed, callback-free depth-map path.
  const target = {width:5,height:5,depth:new Type(25)}
  const cost = rasterOrtho(rect,target,{depthWrite:false,inclusive})
  assert.deepEqual(target.depth,new Type(25))
  assert.throws(()=>rasterOrtho(rect,target,{depthWrite:false,inclusive,budget:cost-1}),/budget/)
  const above = {...rect,positions:rect.positions.map((p,i)=>i%3===2 ? 1+2**-26 : p)}
  target.depth.fill(1)
  let hits = 0
  rasterOrtho(above,target,{depthWrite:false,earlyDepth:true,inclusive,clip:[0,2,1,3],
    accept() { hits++; return true }})
  assert.equal(hits,inclusive || Type===Float64Array ? 1 : 0)
  assert.deepEqual(target.depth,new Type(25).fill(1))
}

// Neither copy of the hypotenuse may drop (2,9) when 1-u-v rounds down.
for (const indices of [[0,1,3,2,3,1],[0,3,1,2,1,3]]) {
  const mesh = {positions:[0,0,1, 11,0,1, 11,11,1, 0,11,1],indices}
  const seen = new Uint8Array(144)
  const target = {width:12,height:12,depth:new Float32Array(144),ids:new Uint8Array(144)}
  rasterOrtho(mesh,target,{inclusive:true,labels:[4,7],accept(x,y,z,at) { seen[at]++; return true }})
  assert.equal(target.ids[9*12+2],4)
  for (let i=0;i<144;i++) assert.equal(seen[i], i%12+Math.floor(i/12)===11 ? 2 : 1)
}
for (const m of [1e-200,1e200,0]) {
  buffers.depth.fill(-Infinity)
  rasterOrtho({...rect,normals:Array(4).fill([m,0,0]).flat()},buffers)
  assert.deepEqual([...buffers.normals.subarray(0,3)],[m ? 1 : 0,0,0])
}

// Compare inclusive spans to independent edge functions over every pixel,
// including slivers, horizontal edges, reflected triangles and clipped tips.
let seed = 121
const sample = () => (seed = Math.imul(seed,1664525) + 1013904223 >>> 0) % 161 / 4 - 9
const work = {width:23,height:13,depth:new Float64Array(23*13)}
const edge = (a,b,x,y) => (b[0]-a[0])*(y-a[1]) - (b[1]-a[1])*(x-a[0])
for (let run=0;run<1024;run++) {
  const a=[sample(),sample(),1], b=[sample(),sample(),2], c=[sample(),sample(),4]
  if (run%5===0) b[1]=a[1]
  if (run%7===0) c[1]=b[1]+1e-9
  const area=edge(a,b,c[0],c[1]), epsilon=1e-7
  work.depth.fill(-Infinity)
  rasterOrtho({positions:[...a,...b,...c],indices:[0,1,2]},work,{inclusive:true,epsilon})
  for (let y=0;y<13;y++) for (let x=0;x<23;x++) {
    const value = work.depth[y*23+x]
    const u=edge(b,c,x,y)/area, v=edge(c,a,x,y)/area, w=edge(a,b,x,y)/area
    const inside = !!area && x>=Math.min(a[0],b[0],c[0]) && x<=Math.max(a[0],b[0],c[0]) &&
      y>=Math.min(a[1],b[1],c[1]) && y<=Math.max(a[1],b[1],c[1]) && Math.min(u,v,w)>=-epsilon
    assert.equal(value!==-Infinity, inside, JSON.stringify({a,b,c,x,y}))
    if (inside) assert(Math.abs(value-(u+2*v+4*w))<1e-5)
  }
}

// A near-horizontal edge rounds by more than one pixel after dilation.
// On the last row the first weight is exactly 1/2, the second is
// -x/30000 and the last is 1/2+x/30000. Thus x=3 is inside.
for (const width of [4,9,16]) {
  const y = 2049, d = 4000*2**-41, height = y+1
  const mesh = {positions:[-60000,y-d,1, 30000,y+d,2, 60000,y+d,3],indices:[0,1,2]}
  for (const write of [undefined,()=>{}]) {
    const depth = new Float64Array(width*height).fill(-Infinity)
    const options = {inclusive:true,epsilon:1.05e-4,write}
    assert.equal(rasterOrtho(mesh,{width,height,depth},options),width)
    for (let x=0;x<width;x++) {
      const z = depth[y*width+x]
      if (x<=3) assert(Math.abs(z-(2+x/30000)) < 1e-14)
      else assert.equal(z,-Infinity)
    }
  }
}

// The closed depth-only path must match the general path bit for bit.
// A write observer forces the latter without changing any depth tests.
for (const ArrayType of [Float32Array,Float64Array]) {
  const plain = {width:23,height:13,depth:new ArrayType(23*13)}
  const observed = {...plain,depth:new ArrayType(23*13)}
  function compare(mesh,options) {
    plain.depth.fill(-Infinity)
    observed.depth.fill(-Infinity)
    const cost = rasterOrtho(mesh,observed,{...options,write() {}})
    assert.equal(rasterOrtho(mesh,plain,{...options,budget:cost}),cost)
    assert.deepEqual(plain.depth,observed.depth)
    return cost
  }
  // A nearly collinear face lost its only sample to span rounding.
  const tip = {positions:[19.73974781576544,9.011677512899041,1,
    2.964726088974853,-5.186541475866029,2, 15.0000000001,5,3],indices:[1,2,0]}
  const options = {inclusive:true,epsilon:1e-7}
  const cost = compare(tip,options)
  assert(Number.isFinite(plain.depth[5*23+15]))
  assert.throws(()=>rasterOrtho(tip,plain,{...options,budget:cost-1}),/budget/)
  for (let i=0;i<2048;i++) {
    const positions = [sample(),sample(),sample(), sample(),sample(),sample(), sample(),sample(),sample()]
    if (i%3===0) positions[4] = positions[1]+1e-12
    if (i%5===0) positions[6] *= 1e6
    if (i%7===0) positions[3] = positions[0]+1e-15
    const mesh = {positions:new ArrayType(positions),indices:[0,1,2, 1,2,0, 0,2,1]}
    compare(mesh,{inclusive:true,clip:[2,1,21,13],epsilon:[0,1e-7,.125,1][i%4],
      cull:['front','back','none'][i%3]})
  }
}

// Reject a float32 overflow even behind a nearer occluder. The double
// just below the midpoint must still round to the largest finite float.
const cutoff = 2**128 - 2**103
for (const sign of [-1,1]) {
  const target = {width:1,height:1,depth:new Float32Array(1)}
  const draw = z => rasterOrtho({positions:[0,0,z, 1,0,0, 0,1,0],indices:[0,1,2]},
    target,{inclusive:true})
  target.depth.fill(-Infinity)
  draw(sign*(cutoff-2**75))
  assert.equal(target.depth[0],sign*(2**128-2**104))
  target.depth.fill(Infinity)
  assert.throws(()=>draw(sign*cutoff),/orthographic depth/)
  assert.throws(()=>rasterOrtho({positions:[0,0,sign*cutoff, 1,0,0, 0,1,0],indices:[0,1,2]},
    target,{inclusive:true,depthWrite:false,earlyDepth:true,accept:assert.fail}),/orthographic depth/)
}
assert.throws(()=>rasterOrtho({positions:[0,0,0, 2,0,Number.MAX_VALUE, 0,2,Number.MAX_VALUE],
  indices:[0,1,2]},work,{inclusive:true,epsilon:1}),/orthographic depth/)

// Reference RGBA and depth hash from the original Trace canvas renderer.
const width = 480, height = 320, size = width * height
mkdirSync('build', {recursive:true})
await initTrace(readFileSync('docs/site/trace.wasm'))
const cat = parseProject(readFileSync('docs/site/trace-cat.json', 'utf8'))
cat.joints = []; cat.poses = []
const model = buildModel(cat)
const pixels = new Uint8ClampedArray(4 * size)
const depth = new Float32Array(size)
const screen = new Float32Array(model.positions.length), shade = new Float32Array(screen.length)
const camera = {sy:Math.sin(-.44), cy:Math.cos(-.44), sp:Math.sin(.22),
                cp:Math.cos(.22), center:[0,0,0], k:512}
const hash = createHash('sha256')
for (const textured of [false, true]) {
  const mesh = textured ? buildModel(cat, {width:cat.width, height:cat.height,
    data:execFileSync('ffmpeg', ['-loglevel','error','-i','docs/gallery/trace-cat.png',
      '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'], {maxBuffer:2*1024*1024})}) : model
  for (const wire of [false,true]) {
    paint(mesh, {width,height,data:pixels}, depth, screen, shade, camera, wire)
    hash.update(pixels).update(depth)
    if (textured && !wire) {
      const rgb = new Uint8Array(3*size)
      for (let i=0;i<size;i++) rgb.set(pixels[4*i+3] ? pixels.subarray(4*i,4*i+3) : [21,29,39],3*i)
      writeFileSync('build/raster-trace.png', texturePNG({width,height,data:rgb}))
    }
  }
}
assert.equal(hash.digest('hex'),'23809b53a1a2f790dd4ef1ba2d26ba152cae82b832d03303a1bc73ac44ea417e')
console.log('Coverage, attributes, crops and four Trace views passed')

if (process.argv.includes('--native')) {
  const glb = Buffer.from(exportGLB(model,cat)), length = glb.readUInt32LE(12)
  const doc = JSON.parse(glb.toString('utf8', 20, 20 + length))
  doc.buffers[0].uri = 'ortho.bin'
  doc.cameras = [{type:'orthographic', orthographic:{xmag:.46875, ymag:.3125, znear:.1, zfar:5}}]
  doc.scenes[0].nodes.push(doc.nodes.push({camera:0,translation:[0,0,2]}) - 1)
  writeFileSync('build/ortho.gltf', JSON.stringify(doc))
  writeFileSync('build/ortho.bin', glb.subarray(28 + length))
  execFileSync('build/tests/orbit', ['--allow-files','.','--allow-fork','--',
    '--input','build/ortho.gltf','--input-camera','0','--at','f0','--size',width+'x'+height,
    '--spp','1','--pass','depth','--still','build/ortho.pfm','--jobs','2'])
  const pfm = readFileSync('build/ortho.pfm')
  const header = 'PF\n'+width+' '+height+'\n-1.0\n'
  assert.equal(pfm.subarray(0, header.length).toString(),header)
  assert.equal(pfm.length, header.length + 12*size)
  const positions = Float64Array.from(model.positions, (p, i) =>
    i%3 === 0 ? (width-1)/2 + p*512 : i%3 === 1 ? (height-1)/2 - p*512 : p)
  depth.fill(-Infinity)
  rasterOrtho({positions,indices:model.indices}, {width,height,depth})
  const native = new Uint8Array(size*3), portable = new Uint8Array(size*3)
  function color(rgb,i,z) {
    if (!z) rgb.set([21,29,39],3*i)
    else {
      const t = Math.min(1,Math.max(0,(2.01-z)*6))
      rgb.set([Math.round(30+187*t), Math.round(100+150*t), Math.round(158+74*t)],3*i)
    }
  }
  let max = 0, hits = 0, mismatches = 0
  for (let y=0;y<height;y++) for (let x=0;x<width;x++) {
    const i=y*width+x, z=pfm.readFloatLE(header.length+12*((height-1-y)*width+x))
    const sample = Number.isFinite(depth[i]) ? 2-depth[i] : 0
    if (!!z !== !!sample) mismatches++
    if (z && sample) { hits++; max=Math.max(max,Math.abs(z-sample)) }
    color(native,i,z)
    color(portable,i,sample)
  }
  console.log('Native and portable coverage', hits, 'mismatches', mismatches, 'max depth delta', max)
  for (const [name,data] of [['native',native], ['portable',portable]])
    writeFileSync('build/raster-'+name+'.png',texturePNG({width,height,data}))
  assert.equal(mismatches,0)
  assert(hits > 20000 && max < .000001)
}
