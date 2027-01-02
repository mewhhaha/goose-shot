import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {bakeMesh, normalFrame} from '../docs/site/goose-mesh.mjs'
import {uvCharts} from '../docs/site/goose-uv.mjs'
import {buildModel, exportGLB, initTrace, parseProject} from '../docs/site/trace-core.mjs'

const source = {positions: [0,0,0, 1,0,0, 0,1,0], normals: [0,0,1, 0,0,1, 0,0,1],
                tangents: [1,0,0,1, 1,0,0,1, 1,0,0,1], indices:[0,1,2]}
const buffer = n => ({positions: new Float32Array(3*n), normals: new Float32Array(3*n),
                     tangents: new Float32Array(4*n), indices: new Uint16Array(n)})
const m = [-2,0,0,3, 0,3,0,2, 0,0,1,2]
const out = buffer(6)
assert.deepEqual(bakeMesh(source,m,out), {min:[1,2,2], max:[3,5,2]})
assert.deepEqual([...out.indices.slice(0,3)], [0,2,1])
assert.equal(out.tangents[0], -1)
assert.equal(out.tangents[3], -1)
bakeMesh(source,m,out,{origin:[3,2,2],unit:.5,vertex:3,index:3,back:true})
assert.deepEqual([...out.positions.slice(9)], [0,0,0,-1,0,0,0,1.5,0])
assert.deepEqual([...out.indices.slice(3)], [3,4,5])
assert.equal(out.tangents[15], 1)
assert.equal(out.normals[11], -1)
assert.throws(() => normalFrame(Array(12).fill(0)), /Singular/)
assert.throws(() => bakeMesh({...source, indices:[0,-1,1]}, m, buffer(6)), /Index/)
assert.throws(() => bakeMesh({...source, normals:Array(9).fill(0)}, m, buffer(6)), /normal/)
assert.throws(() => bakeMesh({...source, tangents:Array(12).fill(0)}, m, buffer(6)), /tangent/)
assert.throws(() => bakeMesh({...source, tangents:[0,0,1,1, 0,0,1,1, 0,0,1,1]}, m, buffer(6)), /tangent/)
assert.throws(() => bakeMesh(source, m, buffer(6), {vertex:4}), /streams/)
assert.throws(() => bakeMesh(source, m, buffer(6), {unit:1e80}), /Non-finite/)

// A shear and unequal axis scales must keep both transformed edges
// perpendicular to the normal. Reconstruct the handed bitangent.
const dot = (a,b) => a.reduce((s,x,i) => s+x*b[i],0)
{
  // Reproduce a staged transform where tangent projection reads the
  // normal stream from disk. Even the tiny middle component must agree.
  const normalize = a => a.map(x => x / Math.sqrt(dot(a,a)))
  const n = normalize([1,1,3]).map(Math.fround)
  const t = normalize([3,0,-1]).map(Math.fround)
  const normals = [...n,...n,...n], mx = [1,0,0,0, 0,1,0,0, 0,0,1,0]
  const run = (t, ns = normals) => {
    const dst = buffer(3)
    const tangents = [...t,1, ...t,1, ...t,1]
    bakeMesh({...source,normals:ns,tangents},mx,dst)
    return dst
  }
  const dst = run(t)
  const stored = [...dst.normals.slice(0,3)], unit = normalize(t)
  const expected = normalize(unit.map((x,i) => x - stored[i]*dot(stored,unit))).map(Math.fround)
  assert.deepEqual([...dst.tangents.slice(0,3)], expected)
  assert.throws(() => run(n), /tangent/)
  for (const scale of [1e-200,1e200]) {
    const v = run(t.map(x => x*scale)).tangents
    assert(Math.abs(dot(stored,v)) < 1e-6 && v[3] === 1)
  }
  const x = [1,0,0, 1,0,0, 1,0,0]
  assert.equal(run([1.6e-162,1.8e-174,0],x).tangents[1],1)
  assert.throws(() => run([2.7e-162,2.5e-174,0],x), /tangent/)
  const big = run([1.5e308,1.5e308,0],source.normals).tangents
  assert.deepEqual([...big.slice(0,2)], [Math.fround(Math.SQRT1_2),Math.fround(Math.SQRT1_2)])
}
for (const sign of [-1,1]) {
  const mx = [2*sign,1,0,0, 0,1,-1,0, 1,.5,3,0]
  const dst = buffer(3)
  bakeMesh(source, mx, dst)
  const [x,y,z] = dst.normals, [a,b,c,h] = dst.tangents
  const bitangent = [h*(y*c-z*b),h*(z*a-x*c),h*(x*b-y*a)]
  const u = dst.positions.slice(3,6), v = dst.positions.slice(6,9)
  assert(Math.abs(dot(u,[x,y,z])) < 1e-6 && Math.abs(dot(v,[x,y,z])) < 1e-6)
  assert(Math.abs(dot([x,y,z],[a,b,c])) < 1e-6)
  assert(dot(bitangent, v) > 0 && h === sign)
}

const indices = [0,1,2,2,1,3,2,3,4]
const split = uvCharts(indices, 5, 8, 4)
split.chart()(2, [0,0, 4,0, 4,2])
const face = split.chart()
face(1,[2,4, 8,0, 8,4])
face(0,[0,0, 8,0, 4,4], 4)
const mesh = split.finish()
assert.deepEqual([...mesh.indices], [6,4,7,3,4,5,0,1,2])
assert.deepEqual([...mesh.uv], [0,0,.5,0,.5,.5,.25,1,1,0,1,1,0,0,.5,1])
for (const Type of [Uint8Array, Uint16Array, Float32Array]) {
  const data = Type.from({length:20}, (_,i) => i)
  const result = mesh.copy(data,4)
  assert(result instanceof Type)
  for (let i = 0; i < indices.length; i++) {
    const src = indices[i]*4, dst = mesh.indices[i]*4
    assert.deepEqual(result.slice(dst,dst+4), data.slice(src,src+4))
  }
}
assert.throws(() => face(1,[0,0,1,0,0,1]), /repeated/)
assert.throws(() => mesh.copy(new Float32Array(6),3), /Attribute/)
assert.throws(() => uvCharts(indices,5).finish(), /Missing/)
const repeated = uvCharts([0,1,2,2,1,3],4).chart()
repeated(0,[0,0, 1,0, 1,1])
assert.throws(() => repeated(1,[0,0, 1,0, 0,1]), /different UVs/)

// An invalid last corner must not commit the first two, even to callbacks.
const edits = uvCharts([0,1,2], 3), visited = []
const submit = edits.chart((old,id) => visited.push([old,id]))
assert.throws(() => submit(0,[0,0,9,9,Infinity,1]), /corner/)
assert.deepEqual(visited, [])
submit(0,[0,0,1,0,1,1])
assert.deepEqual(visited, [[0,0],[1,1],[2,2]])
assert.deepEqual([...edits.finish().uv], [0,0,1,0,1,1])
const repeatedCorner = uvCharts([0,1,0],2).chart()
assert.throws(() => repeatedCorner(0,[0,0,1,0,1,1]), /different UVs/)
repeatedCorner(0,[0,0,1,0,1,1],4)

function payload(bytes) {
  const n = new DataView(bytes.buffer,bytes.byteOffset).getUint32(12,true)
  const doc = JSON.parse(new TextDecoder().decode(bytes.subarray(20,n+20)))
  return {doc, bin: bytes.subarray(n+28)}
}
if (process.argv.includes('--native')) {
  // tests/mesh_parts.goose exports this mirrored child at t=1 s.
  const {doc,bin} = payload(readFileSync('build/assembly.glb'))
  const p = doc.meshes[0].primitives[0]
  function stream(i) {
    const a = doc.accessors[i], v = doc.bufferViews[a.bufferView]
    const Type = a.componentType === 5123 ? Uint16Array : Float32Array
    const width = a.type === 'SCALAR' ? 1 : 3
    const stride = v.byteStride || width * Type.BYTES_PER_ELEMENT
    const data = new Type(width*a.count)
    const start = bin.byteOffset + (v.byteOffset || 0) + (a.byteOffset || 0)
    for (let j = 0; j < a.count; j++)
      data.set(new Type(bin.buffer, start + j*stride, width), j*width)
    return data
  }
  assert.deepEqual(stream(p.attributes.POSITION),out.positions.slice(0,9))
  assert(stream(p.attributes.NORMAL).every((x,i) => x === out.normals[i]))
  assert.deepEqual(stream(p.indices),out.indices.slice(0,3))
}
console.log('Portable mesh transform, mirror, shear, tangent and UV stream checks passed')

if (process.argv.includes('--cat')) {
  mkdirSync('build',{recursive:true})
  await initTrace(readFileSync('docs/site/trace.wasm'))
  const cat = parseProject(readFileSync('docs/site/trace-cat.json','utf8'))
  cat.joints = []; cat.poses = []
  const data = execFileSync('ffmpeg', ['-loglevel','error','-i','docs/gallery/trace-cat.png',
    '-frames:v','1','-pix_fmt','rgba','-f','rawvideo','-'], {maxBuffer: 2*1024*1024})
  const model = buildModel(cat, {width:cat.width, height:cat.height, data})
  writeFileSync('build/fill.ppm',Buffer.concat([Buffer.from('P6\n4 2\n255\n'), Buffer.alloc(24,138)]))
  const {doc,bin} = payload(exportGLB(model,cat))
  doc.nodes[0].scale = [-1, 1, 1.25]
  doc.buffers[0].uri = 'cat-native.bin'
  writeFileSync('build/cat-native.bin',bin)
  writeFileSync('build/cat-native.gltf',JSON.stringify(doc))
  const baked = {positions:new Float32Array(model.positions.length), normals:new Float32Array(model.normals.length),
                 indices:new Uint32Array(model.indices.length)}
  bakeMesh(model,[-1,0,0,0, 0,1,0,0, 0,0,1.25,0],baked)
  writeFileSync('build/cat-portable.glb',exportGLB({...model,...baked},cat))
  for (const id of ['native.gltf','portable.glb']) {
    execFileSync('build/tests/orbit', ['--allow-files','.','--allow-fork','--',
      '--input','build/cat-' + id,'--at','f0','--fit','--size','480x240','--bounces','2',
      '--spp','64','--exposure','2','--transparent','--environment','build/fill.ppm',
      '--atlas','build/cat-' + id.split('.')[0] + '.png','--jobs','2'])
  }
  assert(readFileSync('build/cat-portable.png').equals(readFileSync('build/cat-native.png')))
  console.log('Trace cat matches native placement at frame 0')
}
