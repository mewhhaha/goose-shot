// Edit a shared clock, crop a triangle and remap sparse storage without
// touching the original bytes, packet guards or unrelated channels.
import assert from 'node:assert/strict'
import {mkdirSync, writeFileSync} from 'node:fs'
import {createGLB, openGLB, editGLB} from '../docs/site/goose-glb.mjs'

const g = {asset:{version:'2.0'},scene:0,scenes:[{nodes:[]}]}
const build = createGLB(g)
const left = build.node(null,{name:'Port',mesh:0})
const right = build.node(null,{name:'Starboard',mesh:0,translation:[0,1,0]})
const points = Float32Array.of(0,0,0, 1,0,0, 0,1,0, 2,0,0, 3,0,0, 2,1,0)
const part = build.primitive({POSITION:points},Uint16Array.of(0,1,2,3,4,5))
const raised = new Float32Array(points.length)
raised[5] = .25
raised[11] = .5
raised[17] = .75
build.morph(part,{POSITION:raised},true)
g.meshes = [{primitives:[part],weights:[0]}]
const clock = () => build.times(Float32Array.of(0,.5,1),'shared')
const a = clock(), b = clock()
assert.notEqual(a,b)
assert.equal(g.accessors[a].bufferView,g.accessors[b].bufferView)
const clip = {channels:[],samplers:[],name:'Vane'}
g.animations = [clip]
const weight = build.accessor(Float32Array.of(0,1,0),'SCALAR')
build.channel(clip,left,'weights',a,weight)
build.channel(clip,right,'weights',b,weight)
const original = build.finish()
const packet = Buffer.alloc(original.length + 2, 99)
packet.set(original,1)
const source = openGLB(packet.subarray(1,-1))
const {POSITION:position} = part.attributes, delta = part.targets[0].POSITION
// A decoded Float32Array for an odd address or a sparse accessor
// cannot serve as writable storage for the original file.
assert.notEqual(source.accessor(a).buffer,source.bin.buffer)
assert.notEqual(source.accessor(delta).buffer,source.bin.buffer)
assert.throws(() => editGLB(source.json, source.bin).packed(a), /aligned/)

const json = structuredClone(source.json), bin = source.bin.slice()
const edit = editGLB(json, bin)
assert.throws(() => edit.packed(delta), /dense/)
assert.throws(() => edit.overrides(a), /sparse/)
assert.throws(() => edit.packed(999))
const times = edit.packed(a)
times[1] = 1
times[2] = 2
assert.deepEqual(edit.packed(b), Float32Array.of(0,1,2))
for (const id of [a,b]) json.accessors[id].max = [2]

// Keep the second triangle. The same three stream windows can be
// shortened in place without moving the following views or clocks.
const shorten = (view, n) => { json.bufferViews[view].byteLength = n }
const p = edit.packed(position)
p.copyWithin(0,9)
Object.assign(json.accessors[position],{count:3,min:[2,0,0],max:[3,1,0]})
shorten(json.accessors[position].bufferView,36)
json.accessors[part.indices].count = 3
shorten(json.accessors[part.indices].bufferView,6)
const {indices, values} = edit.overrides(delta)
assert.deepEqual(indices,Uint8Array.of(1,3,5))
assert.equal(indices.buffer,bin.buffer)
assert.equal(values.buffer,bin.buffer)
indices.set([0,2])
values.copyWithin(0,3)
const morph = json.accessors[delta]
morph.count = 3
morph.sparse.count = 2
shorten(morph.sparse.indices.bufferView,2)
shorten(morph.sparse.values.bufferView,24)

const output = edit.finish()
assert.deepEqual(edit.finish(),output)
const result = openGLB(output)
assert.deepEqual(result.accessor(position),points.slice(9))
assert.deepEqual(result.accessor(delta),raised.slice(9))
assert.deepEqual(result.accessor(part.indices),Uint16Array.of(0,1,2))
assert.deepEqual(result.accessor(a),Float32Array.of(0,1,2))
assert.deepEqual(result.accessor(b),result.accessor(a))
assert.deepEqual(result.accessor(weight),source.accessor(weight))
assert.equal(result.json.accessors[delta].sparse.count,2)
assert.equal(result.json.accessors[delta].bufferView,undefined)
assert.deepEqual(source.accessor(delta),raised)
assert(packet.subarray(1,-1).equals(original))
assert.equal(packet[0],99)
assert.equal(packet.at(-1),99)
mkdirSync('build/portable',{recursive:true})
writeFileSync('build/portable/edited.glb',output)

// Consumers can shrink counts with their graph. Recheck the edited
// spans and actual indices on save, including nonfinite written values.
indices[1] = 0
assert.throws(() => edit.finish(), /sparse index/)
indices[1] = 3
assert.throws(() => edit.finish(), /sparse index/)
indices[1] = 2
values[0] = NaN
assert.throws(() => edit.finish(), /nonfinite/)
values[0] = 0
times[1] = Infinity
assert.throws(() => edit.finish(), /nonfinite/)
times[1] = 1
json.accessors[position].count++
assert.throws(() => edit.finish(), /outside/)
json.accessors[position].count--
json.buffers[0].uri = 'payload.bin'
assert.throws(() => edit.finish(), /embedded/)
delete json.buffers[0].uri
assert.deepEqual(edit.finish(),output)
assert.throws(() => editGLB(json, bin.subarray(1)), /embedded/)

// An override table can stay tiny even when the corresponding expanded
// array is beyond the reader's configured byte limit.
const wide = structuredClone(json)
wide.accessors[delta].count = 0x7fffffff
const narrow = editGLB(wide, bin).overrides(delta)
assert.equal(narrow.values.byteLength,24)
assert.equal(narrow.indices.byteLength,2)

const draft = {asset:{version:'2.0'},buffers:[{byteLength:15}],
  bufferViews:[{buffer:0,byteLength:14,byteStride:8},{buffer:0,byteOffset:14,byteLength:1}],
  accessors:[
    {type:'VEC3',componentType:5123,count:2,bufferView:0},
    {type:'SCALAR',componentType:5121,count:1,bufferView:1,normalized:true},
    {type:'SCALAR',componentType:5121,count:4}
  ]}
const block = Buffer.alloc(23,87)
const packed = editGLB(draft,block.subarray(4,19))
assert.throws(() => packed.packed(0), /packed/)
assert.throws(() => packed.packed(2), /dense/)
packed.packed(1)[0] = 85
const changed = openGLB(packed.finish())
assert.equal(changed.bin.length,15)
assert.equal(changed.accessor(1)[0],85)
assert.equal(block[18],85)
assert.equal(block[19],87)
assert.equal(block[3],87)
console.log('Packed animation, shared clocks, sparse edits, logical length and source isolation passed')
