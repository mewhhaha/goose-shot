// Goose Shot's single-buffer glTF tools for browsers and Node. MIT license.
// The caller owns the glTF graph and the typed arrays until finish().
const widths = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16 }
const formats = new Map([
  [Int8Array, 5120], [Uint8Array, 5121], [Int16Array, 5122],
  [Uint16Array, 5123], [Uint32Array, 5125], [Float32Array, 5126]
])
const natural = n => Number.isSafeInteger(n) && n >= 0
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
    return container(graph, size, copy)
  }

  return {view, accessor, primitive, morph, image, node, skin, times, channel, binary, finish,
          get size() { return size }}
}

function container(graph, size, copy) {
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
  copy(out, 28 + header)
  return out
}

// Read the single-buffer profile produced by Goose Shot. Numeric values
// are raw (including normalized integers), in accessor order. Keep the
// input, graph, and returned views stable for the lifetime of the reader.
export function openGLB(input, {maxBytes = 512 * 1024 ** 2, maxJSONBytes = 16 * 1024 ** 2,
                                maxDecodedBytes = 512 * 1024 ** 2} = {}) {
  check([maxBytes, maxJSONBytes, maxDecodedBytes].every(natural), 'invalid reader limits')
  check(input instanceof ArrayBuffer || input instanceof Uint8Array, 'expected GLB bytes')
  // Rewrap Node buffers as Uint8Array so slice() always makes a copy.
  const bytes = input instanceof ArrayBuffer ? new Uint8Array(input)
    : new Uint8Array(input.buffer, input.byteOffset, input.byteLength)
  const size = bytes.length
  check(size >= 28 && size <= maxBytes && size % 4 === 0, 'invalid container length')
  const header = new DataView(bytes.buffer, bytes.byteOffset, size)
  const word = i => header.getUint32(i, true)
  check(word(0) === 0x46546c67 && word(4) === 2 && word(8) === size, 'expected a complete GLB 2')
  const length = word(12), start = 28 + length
  check(length > 0 && length <= maxJSONBytes && length % 4 === 0 && start <= size &&
        word(16) === 0x4e4f534a && word(start - 4) === 0x004e4942 && word(start - 8) === size - start,
        'expected JSON and BIN chunks')
  const text = new TextDecoder('utf-8', {fatal:true}).decode(bytes.subarray(20, start - 8))
  const json = JSON.parse(text)
  const buffer = json?.buffers?.[0]
  check(natural(buffer?.byteLength) && aligned(buffer.byteLength) === size - start, 'invalid BIN length')
  const end = start + buffer.byteLength
  check(bytes.subarray(end).every(v => v === 0), 'invalid BIN padding')
  const bin = bytes.subarray(start, end)
  const {view, layout, accessor} = embedded(json, bin, maxDecodedBytes)
  return {json, bin, view, layout, accessor}
}

// Edit explicitly owned, packed storage. Unlike accessor(), these views
// must alias the supplied payload, never deinterleave or expand a sparse
// target. The caller chooses when to clone and maintains semantic bounds.
export function editGLB(json, bin) {
  check(bin instanceof Uint8Array, 'expected a writable BIN')
  const {packed, overrides, view} = embedded(json, bin, 0)
  const touched = new Map()
  function edit(id, get) {
    const result = get(id)
    touched.set(id, get)
    return result
  }

  function finish() {
    checkEmbedded(json, bin)
    for (let i = 0; i < json.bufferViews?.length; i++) view(i)
    for (const [id, get] of touched) {
      const storage = get(id)
      const values = get === packed ? storage : storage.values
      if (values instanceof Float32Array) for (let i = 0; i < values.length; i++)
        check(Number.isFinite(values[i]), 'nonfinite edit')
    }
    return container(json, aligned(bin.length), (out, start) => out.set(bin, start))
  }
  return {packed:id => edit(id, packed), overrides:id => edit(id, overrides), finish}
}

function checkEmbedded(json, bin) {
  check(json?.asset?.version === '2.0' && (json.asset.minVersion === undefined ||
        json.asset.minVersion === '2.0'), 'expected a glTF 2.0 document')
  const buffer = json.buffers?.[0]
  check(Array.isArray(json.buffers) && json.buffers.length === 1 && buffer && buffer.uri === undefined &&
        natural(buffer.byteLength) && buffer.byteLength > 0 && buffer.byteLength === bin.length,
        'expected one embedded buffer')
  check(json.images === undefined || (Array.isArray(json.images) &&
        json.images.every(i => i && i.uri === undefined)), 'expected embedded images')
  const compression = ['KHR_draco_mesh_compression', 'EXT_meshopt_compression', 'KHR_meshopt_compression']
  check(json.extensionsRequired === undefined || (Array.isArray(json.extensionsRequired) &&
        !json.extensionsRequired.some(e => compression.includes(e))), 'unsupported compression')
  check(json.bufferViews === undefined || Array.isArray(json.bufferViews), 'invalid buffer views')
}

function embedded(json, bin, maxDecodedBytes) {
  checkEmbedded(json, bin)
  function item(list, id) {
    check(natural(id) && Array.isArray(list) && list[id], 'unknown index')
    return list[id]
  }

  function view(id) {
    const b = item(json.bufferViews, id)
    const {byteOffset = 0, byteLength, byteStride} = b
    check(b.buffer === 0 && natural(byteOffset) && natural(byteLength) &&
          byteLength > 0 && byteOffset + byteLength <= bin.length, 'view outside buffer')
    check(byteStride === undefined || (natural(byteStride) && byteStride >= 4 &&
          byteStride <= 252 && byteStride % 4 === 0), 'invalid byteStride')
    return bin.subarray(byteOffset, byteOffset + byteLength)
  }

  // Alignment is relative to the file, not its backing ArrayBuffer. A
  // valid file can start on any byte of an unrelated packet or Node slab.
  function span(source, ArrayType, count, rows, columns, sparse) {
    const {bufferView, byteOffset = 0} = source
    const raw = view(bufferView), b = json.bufferViews[bufferView]
    const step = ArrayType.BYTES_PER_ELEMENT
    check(natural(byteOffset), 'invalid accessor offset')
    const offset = (b.byteOffset ?? 0) + byteOffset
    check(byteOffset % step === 0 && offset % step === 0 &&
          (columns === 1 || offset % 4 === 0), 'unaligned accessor')
    check(!sparse || (b.byteStride === undefined && b.target === undefined), 'invalid sparse view')
    const column = columns === 1 ? rows * step : aligned(rows * step)
    const stride = b.byteStride ?? columns * column
    // A final padded matrix column can end at its last component.
    const last = (columns - 1) * column + rows * step
    check(stride >= columns * column && byteOffset + stride * (count - 1) + last <= raw.length,
          'accessor outside view')
    return {raw, step, offset, byteOffset, stride, column}
  }

  function stream(source, ArrayType, count, rows, columns, sparse) {
    const {raw, step, byteOffset, stride, column} = span(source, ArrayType, count, rows, columns, sparse)
    const start = raw.byteOffset + byteOffset
    const width = rows * columns
    if (little && start % step === 0 && stride === width * step) {
      const dense = new ArrayType(raw.buffer, start, count * width)
      return {dense, get:(i, j) => dense[i * width + j]}
    }
    const data = new DataView(raw.buffer, start, raw.length - byteOffset)
    const read = data['get' + ArrayType.name.slice(0, -5)]
    return {get:(i, j) => read.call(data,
      i * stride + Math.floor(j / rows) * column + j % rows * step, true)}
  }

  const cache = new Map()
  const types = new Map([...formats].map(([Type, id]) => [id, Type]))
  let remaining = maxDecodedBytes
  function shape(id) {
    const a = item(json.accessors, id)
    const {type, count, componentType, normalized = false} = a
    const Type = types.get(componentType)
    check(Type && typeof type === 'string' && natural(count) && count > 0, 'invalid accessor')
    const columns = type === 'MAT2' ? 2 : type === 'MAT3' ? 3 : type === 'MAT4' ? 4 : 1
    const rows = columns > 1 ? columns : Object.hasOwn(widths, type) && widths[type]
    check(rows, 'invalid accessor type')
    check(typeof normalized === 'boolean' && (!normalized || componentType < 5125), 'invalid normalization')
    return {a, Type, rows, columns, count, normalized, width:rows * columns}
  }

  // Direct GPU upload uses the original BIN. Inspect it without
  // retaining a second deinterleaved copy of each vertex attribute.
  function layout(id) {
    const {a, Type, rows, columns, count, width, normalized} = shape(id)
    check(a.bufferView !== undefined && a.sparse === undefined, 'expected a dense accessor')
    const {offset, stride, column} = span(a, Type, count, rows, columns, false)
    return {width, count, componentType:a.componentType, normalized,
            byteOffset:offset, byteStride:stride, columnStride:column}
  }

  function replacements(sparse, Type, count, rows, columns) {
    check(sparse && natural(sparse.count) && sparse.count > 0 && sparse.count <= count &&
          [5121, 5123, 5125].includes(sparse.indices?.componentType) &&
          sparse.values, 'invalid sparse accessor')
    const indices = stream(sparse.indices, types.get(sparse.indices.componentType), sparse.count, 1, 1, true)
    const values = stream(sparse.values, Type, sparse.count, rows, columns, true)
    let previous = -1
    for (let i = 0; i < sparse.count; i++) {
      const k = indices.get(i, 0)
      check(k > previous && k < count, 'unordered or out-of-range sparse index')
      previous = k
    }
    return {indices, values}
  }

  function packed(id) {
    const {a, Type, count, rows, columns} = shape(id)
    check(a.bufferView !== undefined && a.sparse === undefined, 'expected a dense accessor')
    const {dense} = stream(a, Type, count, rows, columns, false)
    check(dense, 'editing requires packed aligned little-endian storage')
    return dense
  }

  function overrides(id) {
    const {a, Type, count, rows, columns} = shape(id)
    check(a.bufferView !== undefined || a.byteOffset === undefined, 'offset without view')
    if (a.bufferView !== undefined) span(a, Type, count, rows, columns, false)
    const {indices, values} = replacements(a.sparse, Type, count, rows, columns)
    check(indices.dense && values.dense, 'editing requires packed aligned little-endian storage')
    return {indices:indices.dense, values:values.dense}
  }

  function accessor(id) {
    if (cache.has(id)) return cache.get(id)
    const {a, Type, rows, columns, count, width} = shape(id)
    const {sparse} = a
    const size = count * width * Type.BYTES_PER_ELEMENT
    check(Number.isSafeInteger(size) && size <= remaining, 'decoded byte limit')
    check(a.bufferView !== undefined || a.byteOffset === undefined, 'offset without view')
    const base = a.bufferView === undefined ? null : stream(a, Type, count, rows, columns, false)
    const {indices, values} = sparse === undefined ? {} : replacements(sparse, Type, count, rows, columns)

    // Only borrow a dense array if no overrides will write into it.
    const out = base?.dense && !sparse ? base.dense : new Type(count * width)
    if (base?.dense && sparse) out.set(base.dense)
    if (base && !base.dense) for (let i = 0; i < count; i++)
      for (let j = 0; j < width; j++) out[i * width + j] = base.get(i, j)
    if (sparse) for (let i = 0; i < sparse.count; i++) {
      const row = indices.get(i, 0) * width
      for (let j = 0; j < width; j++) out[row + j] = values.get(i, j)
    }
    if (Type === Float32Array) for (let i = 0; i < out.length; i++)
      check(Number.isFinite(out[i]), 'nonfinite value')
    remaining -= size
    cache.set(id, out)
    return out
  }

  return {view, layout, accessor, packed, overrides}
}
