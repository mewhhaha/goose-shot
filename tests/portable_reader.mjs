// Exercise the portable writer and independently packed GLBs. Include
// embedded packets, interleaved streams and final matrix padding omissions.
import assert from 'node:assert/strict'
import {createGLB, openGLB} from '../docs/site/goose-glb.mjs'

const graph = {asset:{version:'2.0'}, scene:0, scenes:[{nodes:[]}]}
const writer = createGLB(graph)
writer.node(null, {name:'Sail λ'})
const zeros = new Float32Array(24)
const delta = zeros.slice()
delta.set([1,-.5,.25],6)
delta.set([.5,2,.75],18)
const sparse = writer.accessor(delta, 'VEC3', {sparse:true})
const implicit = writer.accessor(zeros, 'VEC3', {sparse:true})
const joints = writer.accessor(Uint16Array.of(7,8,2,9), 'VEC4')
const raw = writer.accessor(Uint8Array.of(125,68,34,255), 'VEC4', {normalized:true})
const matrices = Float32Array.from({length:16}, (_,i) => i % 5 === 0 ? 1 : 0)
const bind = writer.accessor(matrices, 'MAT4')
const file = writer.finish()
function packet(data, offset = 1) {
  const block = Buffer.alloc(data.length + offset + 8, 41)
  const part = block.subarray(offset, offset + data.length)
  part.set(data)
  return part
}
for (const input of [file, file.buffer, packet(file), packet(file,2), packet(file,3)]) {
  const {json, bin, view, accessor} = openGLB(input)
  assert.equal(json.nodes[0].name, 'Sail λ')
  assert.equal(bin.length, graph.buffers[0].byteLength)
  assert.equal(bin.constructor, Uint8Array)
  assert.deepEqual(accessor(sparse), delta)
  assert.deepEqual(accessor(implicit), zeros)
  assert.deepEqual(accessor(joints), Uint16Array.of(7,8,2,9))
  assert.deepEqual(accessor(raw), Uint8Array.of(125,68,34,255))
  assert.deepEqual(accessor(bind), matrices)
  assert.deepEqual(view(json.accessors[raw].bufferView), accessor(raw))
  assert.equal(accessor(bind), accessor(bind))
  assert.equal(accessor(bind).buffer === bin.buffer, bin.byteOffset % 4 === 0)
  assert.throws(() => accessor(-1))
  assert.throws(() => view('1'))
  assert.throws(() => view(999))
  assert.deepEqual(createGLB(structuredClone(json), bin).finish(), file)
}

// Pack independently of createGLB, which uses dense, aligned views.
function fixture(data, accessors, views, modify = () => {}) {
  const doc = {asset:{version:'2.0'}, buffers:[{byteLength:data.length}], accessors,
    bufferViews:views.map(v => ({buffer:0, ...v}))}
  modify(doc)
  const json = Buffer.from(JSON.stringify(doc)), padding = n => (4-n%4)%4
  const body = Buffer.concat([data, Buffer.alloc(padding(data.length))])
  const text = Buffer.concat([json, Buffer.alloc(padding(json.length),32)])
  const words = (...v) => {
    const b = Buffer.alloc(4*v.length)
    v.forEach((value,i) => b.writeUInt32LE(value,4*i))
    return b
  }
  return Buffer.concat([words(0x46546c67,2,28+text.length+body.length,text.length,0x4e4f534a),
    text, words(body.length,0x004e4942), body])
}

const descriptor = {type:'VEC3', count:3, componentType:5122, bufferView:0, byteOffset:2}
function interleaved(change) {
  const bytes = Buffer.alloc(32, 0)
  for (let i=0;i<9;i++) bytes.writeInt16LE(i-6, 2+Math.floor(i/3)*8+2*(i%3))
  bytes[24] = 1
  bytes.writeInt16LE(85,26)
  bytes.writeInt16LE(-22,28)
  bytes.writeInt16LE(924,30)
  const replace = {count:1, indices:{bufferView:1,componentType:5121}, values:{bufferView:2}}
  return fixture(bytes, [{...descriptor},{...descriptor,sparse:replace}],
    [{byteLength:24,byteStride:8},{byteOffset:24,byteLength:1},{byteOffset:26,byteLength:6}], change)
}
const mixed = packet(interleaved())
const original = Buffer.from(mixed)
const scene = openGLB(mixed)
const metadata = openGLB(mixed, {maxDecodedBytes:0})
assert.deepEqual(metadata.layout(0), {width:3, count:3, componentType:5122,
  normalized:false, byteOffset:2, byteStride:8, columnStride:6})
assert.throws(() => metadata.accessor(0), /decoded byte limit/)
assert.throws(() => metadata.layout(1), /dense/)
assert.throws(() => openGLB(file).layout(implicit), /dense/)
assert.equal(openGLB(file).layout(raw).normalized, true)
assert.throws(() => openGLB(interleaved(d => d.bufferViews[0].byteLength--)).layout(0), /outside/)
assert.deepEqual(scene.accessor(1), Int16Array.of(-6,-5,-4, 85,-22,924, 0,1,2))
assert.deepEqual(scene.accessor(0), Int16Array.of(-6,-5,-4, -3,-2,-1, 0,1,2))
assert(mixed.equals(original))
function patched(ids, componentType = 5121) {
  const codes = {5121:1,5123:2,5125:4}
  const indices = Buffer.alloc(8)
  for (const [i,v] of ids.entries()) indices.writeUIntLE(v,i*codes[componentType],codes[componentType])
  const bytes = Buffer.concat([Buffer.from([1,2,3,4]), indices, Buffer.from([253,209])])
  const dense = {type:'SCALAR',count:4,componentType:5120,bufferView:0}
  const sparse = {count:2, indices:{bufferView:1,componentType}, values:{bufferView:2}}
  return fixture(bytes, [dense,{...dense,sparse}], [
    {byteLength:4},{byteOffset:4,byteLength:8},{byteOffset:12,byteLength:2}])
}
for (const code of [5121,5123,5125]) {
  const data = patched([0,2],code)
  const {accessor, bin} = openGLB(data)
  assert.equal(bin.length,14)
  assert.deepEqual(accessor(1), Int8Array.of(-3,2,-47,4))
  assert.deepEqual(accessor(0), Int8Array.of(1,2,3,4))
  assert.deepEqual(bin.subarray(0,4), Uint8Array.of(1,2,3,4))
  for (const indices of [[3,1],[1,1],[0,4]])
    assert.throws(() => openGLB(patched(indices,code)).accessor(1), /sparse index/)
}

// Two column-major matrices with nonzero padding between columns. The
// final column of the final element stops at its last component.
for (const [n, step] of [[2,1],[3,1],[3,2]]) {
  const pitch = 4*Math.ceil(n*step/4)
  const data = Buffer.alloc(2*n*pitch-(pitch-n*step), 201)
  const expected = new (step === 1 ? Uint8Array : Uint16Array)(2*n*n)
  for (let k=0;k<expected.length;k++) {
    expected[k] = (step === 1 ? 0 : 800) + k
    data.writeUIntLE(expected[k], Math.floor(k/n)*pitch + k%n*step,step)
  }
  const doc = fixture(data, [{type:'MAT'+n, componentType:step === 1 ? 5121 : 5123,
    bufferView:0, count:2}], [{byteLength:data.length}])
  for (const input of [doc,packet(doc)]) {
    const packed = openGLB(input)
    assert.equal(packed.layout(0).columnStride,pitch)
    assert.equal(packed.layout(0).byteStride,pitch*n)
    assert.deepEqual(packed.accessor(0),expected)
  }
}

const altered = (bytes, word, value) => {
  const copy = Buffer.from(bytes)
  copy.writeUInt32LE(value, word)
  return copy
}
const base = patched([0,2])
const length = base.readUInt32LE(12)
for (const [offset,value] of [[0,0],[4,1],[8,44],[12,0],[12,9],[12,0xfffffffc],[16,0],
                             [20+length,0],[24+length,0]]) {
  assert.throws(() => openGLB(altered(base,offset,value)))
}
const badPad = Buffer.from(base)
badPad[badPad.length-1] = 1
assert.throws(() => openGLB(badPad), /padding/)
const badText = Buffer.from(base)
badText[21] = 255
assert.throws(() => openGLB(badText))
assert.throws(() => openGLB(base.subarray(0,-1)))
assert.throws(() => openGLB(file, {maxBytes:file.length-1}))
assert.throws(() => openGLB(base, {maxJSONBytes:length-1}))
assert.throws(() => openGLB(base, {maxDecodedBytes:-1}))
const limited = openGLB(base, {maxDecodedBytes:4, maxBytes:base.length, maxJSONBytes:length})
assert.deepEqual(limited.accessor(0),limited.accessor(0))
assert.throws(() => limited.accessor(1), /decoded byte limit/)
const huge = fixture(Buffer.alloc(4), [{componentType:5126,type:'MAT4',count:0xffffffff}], [])
assert.throws(() => openGLB(huge).accessor(0), /decoded byte limit/)
const nan = fixture(Buffer.from([0,0,128,127]), [{componentType:5126,
  bufferView:0,type:'SCALAR',count:1}], [{byteLength:4}])
assert.throws(() => openGLB(packet(nan)).accessor(0), /nonfinite/)

for (const edit of [
  d => d.asset.version = '1.0', d => d.asset.minVersion = '2.1', d => d.buffers.push({byteLength:1}),
  d => d.buffers[0].uri = 'local.bin', d => d.buffers[0].byteLength = 28,
  d => d.images = [{uri:'face.png'}], d => d.extensionsRequired = ['KHR_draco_mesh_compression'],
  d => d.extensionsRequired = ['EXT_meshopt_compression']
]) assert.throws(() => openGLB(interleaved(edit)))

for (const edit of [
  a => a.byteOffset = 1, a => a.byteOffset = -2, a => a.bufferView = 4,
  a => delete a.bufferView, a => a.type = 'constructor', a => a.type = 'MAT4',
  a => a.componentType = 5124, a => a.normalized = 1, a => a.count = 1.5,
  a => a.count = 0, a => a.count = 4, a => a.sparse.count = 0, a => a.sparse.count = 4,
  a => a.sparse.indices.componentType = 5122, a => a.sparse.indices.byteOffset = 1,
  a => a.sparse.values.byteOffset = 1, a => delete a.sparse.values,
  (_,v) => v[0].byteStride = 4, (_,v) => v[0].byteStride = 6, (_,v) => v[0].byteStride = 256,
  (_,v) => v[0].byteLength--, (_,v) => v[1].target = 34963,
  (_,v) => v[2].byteStride = 8, (_,v) => v[2].byteOffset--, (_,v) => v[2].byteLength++,
  (_,v) => v[0].buffer = 1, (_,v) => v[0].byteOffset = 0.5
]) {
  const source = openGLB(interleaved(d => edit(d.accessors[1],d.bufferViews)))
  assert.throws(() => source.accessor(1), /GLB:/, String(edit))
}
console.log('Portable GLB reader passed dense, sparse, implicit, matrix, interleaved and bounded input checks')
