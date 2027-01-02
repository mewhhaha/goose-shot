// Index per-corner UVs without disturbing triangle order. Shared vertices
// stay shared within one chart and wrap side. Use the same correspondence
// for every stream, including integer joint IDs and sparse shape deltas
// expanded to their base vertex order.
export function uvCharts(indices, vertices, width = 1, height = width) {
  if (!Number.isSafeInteger(vertices) || vertices < 1 || !indices.length || indices.length % 3 ||
      ![width,height].every(x => Number.isFinite(x) && x > 0)) throw Error('Invalid UV domain')
  const seen = new Uint8Array(indices.length / 3), dst = new Uint32Array(indices.length)
  const source = [], uv = []
  let pending = seen.length

  function chart(visit) {
    const ids = new Map(), keys = [], coords = []
    return function face(triangle, xy, wrap = 0) {
      if (!Number.isInteger(triangle) || triangle < 0 || triangle >= seen.length || seen[triangle] ||
          xy.length !== 6 || !Number.isInteger(wrap) || wrap < 0 || wrap > 7)
        throw Error('Invalid or repeated UV triangle')
      // Validate the entire face before assigning IDs or visiting a vertex.
      // An editor may correct a bad corner and resubmit this triangle.
      for (let j = 0; j < 3; j++) {
        const old = indices[triangle*3 + j]
        const u = Math.fround(xy[j*2]/width), v = Math.fround(xy[j*2+1]/height)
        if (!Number.isInteger(old) || old < 0 || old >= vertices || !Number.isFinite(u) || !Number.isFinite(v))
          throw Error('Invalid UV corner')
        const key = (wrap & (1 << j)) ? -old - 1 : old
        const id = ids.get(key)
        if (id !== undefined && (uv[2*id] !== u || uv[2*id+1] !== v))
          throw Error('Split different UVs into separate charts or wrap sides')
        for (let k = 0; k < j; k++)
          if (keys[k] === key && (coords[2*k] !== u || coords[2*k+1] !== v))
            throw Error('Split different UVs into separate charts or wrap sides')
        keys[j] = key
        coords[2*j] = u
        coords[2*j+1] = v
      }
      const start = source.length
      for (let j = 0; j < 3; j++) {
        const key = keys[j]
        let id = ids.get(key)
        if (id === undefined) {
          id = source.length
          source.push(indices[triangle*3+j])
          ids.set(key, id)
          uv.push(coords[2*j],coords[2*j+1])
        }
        dst[triangle*3+j] = id
      }
      seen[triangle] = 1
      pending--
      const end = source.length
      if (visit) for (let i = start; i < end; i++) visit(source[i],i)
    }
  }

  function copy(data, components, Type = data.constructor) {
    if (!Number.isSafeInteger(components) || components <= 0 || data.length !== vertices*components)
      throw Error('Attribute does not match the UV source')
    const result = new Type(source.length * components)
    for (let i = 0, at = 0; i < source.length; i++) {
      const start = source[i] * components
      for (let j = 0; j < components; j++) result[at++] = data[start+j]
    }
    return result
  }

  function finish() {
    if (pending) throw Error('Missing UV triangles')
    return {indices: source.length < 65535 ? Uint16Array.from(dst) : dst,
            uv: Float32Array.from(uv), copy}
  }
  return {chart, finish}
}
