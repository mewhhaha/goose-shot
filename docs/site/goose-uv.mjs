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
    const ids = new Map()
    return function face(triangle, xy, wrap = 0) {
      if (!Number.isInteger(triangle) || triangle < 0 || triangle >= seen.length || seen[triangle] ||
          xy.length !== 6 || !Number.isInteger(wrap) || wrap < 0 || wrap > 7)
        throw Error('Invalid or repeated UV triangle')
      for (let j = 0; j < 3; j++) {
        const at = triangle*3 + j, old = indices[at]
        const u = Math.fround(xy[j*2]/width), v = Math.fround(xy[j*2+1]/height)
        if (!Number.isInteger(old) || old < 0 || old >= vertices || !Number.isFinite(u) || !Number.isFinite(v))
          throw Error('Invalid UV corner')
        const key = (wrap & (1 << j)) ? -old - 1 : old
        let id = ids.get(key)
        if (id === undefined) {
          id = source.length
          source.push(old)
          ids.set(key, id)
          uv.push(u,v)
          if (visit) visit(old, id)
        } else if (uv[2*id] !== u || uv[2*id+1] !== v) {
          throw Error('Split different UVs into separate charts or wrap sides')
        }
        dst[at] = id
      }
      seen[triangle] = 1
      pending--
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
