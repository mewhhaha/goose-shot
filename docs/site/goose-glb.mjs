// Goose Shot's single-buffer glTF writer for browsers and Node. MIT license.
// The caller owns the glTF graph and the typed arrays until finish().
const widths = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16 }
const formats = new Map([
  [Int8Array, 5120], [Uint8Array, 5121], [Int16Array, 5122],
  [Uint16Array, 5123], [Uint32Array, 5125], [Float32Array, 5126]
])
const aligned = n => Math.ceil(n / 4) * 4
const little = new Uint8Array(Uint16Array.of(1).buffer)[0] === 1
const check = (ok, message) => { if (!ok) throw Error('GLB: ' + message) }

function bytesOf(data) {
  check(ArrayBuffer.isView(data) && data.byteLength, 'empty or invalid view')
  const bytes = new Uint8Array(data.buffer, data.byteOffset, data.byteLength)
  const stride = data.BYTES_PER_ELEMENT
  if (little || !stride || stride === 1) return bytes
  const out = bytes.slice()
  for (let i = 0; i < bytes.length; i += stride) out.subarray(i, i + stride).reverse()
  return out
}

function component(data) {
  for (const [array, id] of formats) if (data instanceof array) return id
  throw Error('GLB: expected a supported typed array')
}

function compact(data, width, options, view) {
  const count = data.length / width
  const {indices = count <= 256 ? Uint8Array : count <= 65536 ? Uint16Array : Uint32Array,
         minSaving = 0, maxDensity = 1} = options
  check([Uint8Array, Uint16Array, Uint32Array].includes(indices) &&
        maxDensity >= 0 && maxDensity <= 1 && minSaving >= 0, 'invalid sparse policy')
  const ids = []
  for (let i = 0; i < data.length; i += width) {
    for (let j = 0; j < width; j++) if (data[i + j] !== 0) {
      ids.push(i / width)
      break
    }
  }
  // An accessor with neither a buffer view nor sparse overrides is all zero.
  if (!ids.length) return {}
  const n = ids.length * width
  if (ids.length > count * maxDensity ||
      n * data.BYTES_PER_ELEMENT + ids.length * indices.BYTES_PER_ELEMENT + minSaving >= data.byteLength)
    return null
  check(ids.at(-1) < 2 ** (8 * indices.BYTES_PER_ELEMENT), 'sparse index overflows its component type')
  const values = data instanceof Uint8Array ? new Uint8Array(n) : new data.constructor(n)
  for (let i = 0; i < ids.length; i++)
    for (let j = 0; j < width; j++) values[i * width + j] = data[ids[i] * width + j]
  return {sparse: {
    count: ids.length,
    indices: {bufferView: view(new indices(ids)), componentType: formats.get(indices)},
    values: {bufferView: view(values)}
  }}
}

export function createGLB(doc, prefix = new Uint8Array()) {
  check(doc.asset?.version === '2.0', 'expected a glTF 2.0 document')
  check(prefix instanceof Uint8Array && (!doc.buffers?.length ||
        (doc.buffers.length === 1 && doc.buffers[0].uri === undefined &&
         prefix.byteLength === doc.buffers[0].byteLength)), 'expected one embedded buffer')
  const parts = prefix.length ? [[0, prefix]] : []
  const shared = new Map()
  let size = aligned(prefix.length)
  doc.accessors ??= []
  doc.bufferViews ??= []
  for (const v of doc.bufferViews)
    check(v.buffer === 0 && (v.byteOffset ?? 0) >= 0 && v.byteLength > 0 &&
          (v.byteOffset ?? 0) + v.byteLength <= prefix.length, 'view outside prefix')

  function view(data, target, metadata = {}) {
    const bytes = bytesOf(data)
    check(target === undefined || target === 34962 || target === 34963, 'invalid buffer view target')
    check(size + aligned(bytes.length) <= 0xffffffff, 'buffer exceeds 32 bits')
    const index = doc.bufferViews.push({...metadata, buffer: 0, byteOffset: size,
                                        byteLength: bytes.length, target}) - 1
    parts.push([size, bytes])
    size += aligned(bytes.length)
    return index
  }

  function dense(data, target, key) {
    // Distinct vertex accessors sharing a view must be interleaved with
    // a byteStride. This writer keeps mesh streams tightly packed.
    if (key === undefined || target !== undefined) return view(data, target)
    const old = shared.get(key)
    const bytes = bytesOf(data)
    if (old && old.target === target && old.bytes.length === bytes.length &&
        old.bytes.every((x, i) => bytes[i] === x)) return old.id
    const id = view(data, target)
    shared.set(key, {bytes, target, id})
    return id
  }

  function accessor(data, type, {target, bounds, normalized, sparse, key} = {}) {
    const componentType = component(data), width = widths[type], count = data.length / width
    check(Number.isSafeInteger(count) && count > 0, 'invalid accessor size or type')
    check(!normalized || componentType < 5125, 'cannot normalize this component type')
    check(target !== 34962 || (data.BYTES_PER_ELEMENT * width) % 4 === 0, 'vertex stride must align to four bytes')
    check(target !== 34963 || (!normalized && type === 'SCALAR' && [5121, 5123, 5125].includes(componentType)), 'invalid index type')
    const a = {bufferView: undefined, componentType, count, type}
    if (normalized) a.normalized = true
    if (bounds) {
      const min = Array(width).fill(Infinity), max = Array(width).fill(-Infinity)
      for (let i = 0; i < data.length; i++) {
        min[i % width] = Math.min(min[i % width], data[i])
        max[i % width] = Math.max(max[i % width], data[i])
      }
      check(min.every(Number.isFinite) && max.every(Number.isFinite), 'nonfinite bounds')
      Object.assign(a, {min, max})
    } else if (componentType === 5126) {
      for (let i = 0; i < data.length; i++) check(Number.isFinite(data[i]), 'nonfinite value')
    }
    const packed = sparse && compact(data, width, sparse, view)
    if (packed) Object.assign(a, packed)
    else a.bufferView = dense(data, target, key)
    return doc.accessors.push(a) - 1
  }

  function primitive(streams, triangles, material) {
    check(triangles instanceof Uint8Array || triangles instanceof Uint16Array ||
          triangles instanceof Uint32Array, 'invalid index type')
    const vertices = streams.POSITION?.length / 3, attributes = {}
    check(Number.isSafeInteger(vertices) && vertices > 0 && triangles.length && triangles.length % 3 === 0, 'invalid triangle mesh')
    const restart = 2 ** (8 * triangles.BYTES_PER_ELEMENT) - 1
    for (let i = 0; i < triangles.length; i++)
      check(triangles[i] < vertices && triangles[i] < restart, 'index outside primitive or reserved for restart')
    for (const [name, data] of Object.entries(streams)) {
      const width = data.length / vertices
      const float = data instanceof Float32Array, joint = /^JOINTS_\d+$/.test(name)
      if (joint || /^WEIGHTS_\d+$/.test(name)) {
        const companion = (joint ? 'WEIGHTS_' : 'JOINTS_') + name.split('_')[1]
        check(Object.hasOwn(streams, companion), 'missing ' + companion)
      }
      const integer = data instanceof Uint16Array || data instanceof Uint8Array
      const valid = name === 'NORMAL' || name === 'POSITION' ? float && width === 3
        : name === 'TANGENT' ? float && width === 4
        : /^TEXCOORD_\d+$/.test(name) ? (float || integer) && width === 2
        : /^COLOR_\d+$/.test(name) ? (float || integer) && (width === 3 || width === 4)
        : /^WEIGHTS_\d+$/.test(name) ? (float || integer) && width === 4
        : joint && integer && width === 4
      check(valid, 'invalid vertex attribute ' + name)
      attributes[name] = accessor(data, 'VEC' + width, {
        target: 34962, bounds: name === 'POSITION', normalized: integer && !joint
      })
    }
    return {attributes, indices: accessor(triangles, 'SCALAR', {target: 34963}), material}
  }

  function morph(primitive, deltas, sparse = false) {
    const target = {}
    for (const [name, data] of Object.entries(deltas)) {
      const source = doc.accessors[primitive.attributes[name]]
      check(['POSITION', 'NORMAL', 'TANGENT'].includes(name) && data instanceof Float32Array &&
            data.length === 3 * source?.count, 'morph must match its base attribute')
      target[name] = accessor(data, 'VEC3', {bounds: name === 'POSITION', target: 34962, sparse})
    }
    check(Object.keys(target).length, 'empty morph')
    return (primitive.targets ??= []).push(target) - 1
  }

  function image(bytes, {name, mimeType = 'image/png', extras} = {}) {
    check(bytes instanceof Uint8Array && ['image/png', 'image/jpeg'].includes(mimeType), 'expected encoded image')
    return (doc.images ??= []).push({name, bufferView: view(bytes), mimeType, extras}) - 1
  }

  function node(parent, value) {
    const owner = parent == null ? doc.scenes[doc.scene ?? 0] : doc.nodes[parent]
    check(owner && (parent == null || Number.isInteger(parent)), 'unknown parent')
    const id = (doc.nodes ??= []).push(value) - 1
    const list = parent == null ? (owner.nodes ??= []) : (owner.children ??= [])
    list.push(id)
    return id
  }

  function skin(ids, matrices, {name, skeleton} = {}) {
    const joints = Array.from(ids)
    check(matrices instanceof Float32Array && matrices.length === joints.length * 16 &&
          joints.every(j => Number.isInteger(j) && doc.nodes[j]) &&
          new Set(joints).size === joints.length && (skeleton === undefined || (Number.isInteger(skeleton) && doc.nodes[skeleton])),
          'invalid joints or inverse bind matrices')
    const inverseBindMatrices = accessor(matrices, 'MAT4')
    return (doc.skins ??= []).push({name, skeleton, joints, inverseBindMatrices}) - 1
  }

  function times(seconds, key) {
    check(seconds instanceof Float32Array && seconds[0] >= 0, 'expected nonnegative float32 key times')
    for (let i = 1; i < seconds.length; i++)
      check(seconds[i] > seconds[i - 1], 'key times must increase after float32 conversion')
    return accessor(seconds, 'SCALAR', {bounds: true, key})
  }

  function channel(clip, nodes, path, input, output, interpolation = 'LINEAR') {
    const t = doc.accessors[input], v = doc.accessors[output]
    const type = {rotation: 'VEC4', translation: 'VEC3', scale: 'VEC3', weights: 'SCALAR'}[path]
    check(type && t?.type === 'SCALAR' && t.componentType === 5126 &&
          t.min?.[0] >= 0 && (t.count === 1 ? t.max?.[0] === t.min[0] : t.max?.[0] > t.min[0]) &&
          v?.type === type &&
          v.componentType === 5126 && ['STEP', 'LINEAR', 'CUBICSPLINE'].includes(interpolation) &&
          (interpolation !== 'CUBICSPLINE' || t.count > 1),
          'invalid animation sampler')
    const ids = Array.isArray(nodes) ? nodes : [nodes]
    check(ids.length && new Set(ids).size === ids.length, 'empty or repeated target')
    for (const id of ids) {
      const n = doc.nodes[id]
      check(Number.isInteger(id) && n && (!n.matrix || path === 'weights') &&
            !clip.channels.some(c => c.target.node === id && c.target.path === path), 'invalid or repeated channel')
      const lanes = path === 'weights' ? doc.meshes?.[n.mesh]?.primitives[0]?.targets?.length : 1
      check(v.count === t.count * lanes * (interpolation === 'CUBICSPLINE' ? 3 : 1), 'animation length mismatch')
    }
    const sampler = clip.samplers.push({input, output, interpolation}) - 1
    for (const node of ids) clip.channels.push({sampler, target: {node, path}})
    return sampler
  }

  function copy(out, start) {
    for (const [offset, bytes] of parts) out.set(bytes, start + offset)
    return out
  }

  function setBuffer(graph) {
    const buffer = graph.buffers?.[0]
    check(buffer?.uri === undefined && !(graph.buffers?.length > 1), 'expected one embedded buffer')
    graph.buffers = [{...buffer, byteLength: size}]
  }

  // Snapshot just the BIN payload to share expensive meshes between takes.
  function binary() {
    setBuffer(doc)
    return copy(new Uint8Array(size), 0)
  }

  function finish(graph = doc) {
    check(size, 'expected a nonempty buffer')
    setBuffer(graph)
    const json = new TextEncoder().encode(JSON.stringify(graph))
    const header = aligned(json.length), total = header + 28 + size
    check(total <= 0xffffffff, 'exceeds GLB 2.0 size limit')
    const out = new Uint8Array(total)
    const words = new DataView(out.buffer)
    for (const [i, v] of [0x46546c67, 2, total, header, 0x4e4f534a].entries())
      words.setUint32(i * 4, v, true)
    out.set(json, 20)
    out.fill(32, 20 + json.length, header + 20)
    words.setUint32(header + 20, size, true)
    words.setUint32(header + 24, 0x004e4942, true)
    return copy(out, 28 + header)
  }

  return {view, accessor, primitive, morph, image, node, skin, times, channel, binary, finish,
          get size() { return size }}
}
