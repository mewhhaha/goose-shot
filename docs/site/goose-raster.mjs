// Orthographic visibility for JS clients. Matches the half-open scanlines
// in src/raster.goose. The caller projects vertices and owns all buffers.
// Integers are pixel centres. Larger Z wins, so clear depth to -Infinity.
const validSize = n => Number.isSafeInteger(n) && n > 0
const floating = a => a instanceof Float32Array || a instanceof Float64Array
const limit = a => a instanceof Uint8Array ? 255 : a instanceof Uint16Array ? 65535 :
                   a instanceof Uint32Array ? 4294967295 : -1

export function rasterOrtho(mesh, target, {
  id = 0, labels, cull = 'none', minArea = 0, inclusive = false, epsilon = 0,
  clip, accept, write, budget = Infinity
} = {}) {
  const {positions: p, indices, normals: n, uv, tangents: t} = mesh
  const {width, height, depth, normals, coords, tangents, ids} = target
  const [left, top, right, bottom] = clip ?? [0, 0, width, height]
  const pixels = width * height, vertices = p.length / 3, maxID = limit(ids)
  if (!validSize(width) || !validSize(height) || !Number.isSafeInteger(pixels) ||
      !floating(depth) || depth.length !== pixels ||
      ![left, top, right, bottom].every(Number.isSafeInteger) ||
      left < 0 || top < 0 || left > right || top > bottom || right > width || bottom > height)
    throw Error('Invalid orthographic target or clip')
  if (!Number.isSafeInteger(vertices) || !Number.isSafeInteger(indices.length / 3) ||
      (normals && (!floating(normals) || normals.length !== pixels * 3 || n?.length !== p.length)) ||
      (tangents && (!floating(tangents) || tangents.length !== pixels * 3 || t?.length !== p.length)) ||
      (coords && (!floating(coords) || coords.length !== pixels * 2 || uv?.length !== vertices * 2)) ||
      (labels && (!ids || labels.length !== indices.length / 3)) ||
      (ids && (ids.length !== pixels || maxID < 0 || !Number.isSafeInteger(id) || id < 0 || id > maxID)))
    throw Error('Invalid orthographic streams')
  if (typeof inclusive !== 'boolean' || !['none', 'back', 'front'].includes(cull) || !Number.isFinite(minArea) || minArea < 0 ||
      !Number.isFinite(epsilon) || epsilon < 0 || epsilon > 1 || (!inclusive && epsilon) ||
      !(budget === Infinity || (Number.isSafeInteger(budget) && budget >= 0)) || (accept && typeof accept !== 'function') ||
      (write && typeof write !== 'function'))
    throw Error('Invalid orthographic options')

  const compact = depth instanceof Float32Array
  let cost = 0
  for (let k = 0; k < indices.length; k += 3) {
    const ia = indices[k], ib = indices[k + 1], ic = indices[k + 2]
    const label = labels ? labels[k / 3] : id
    if (!Number.isInteger(ia) || !Number.isInteger(ib) || !Number.isInteger(ic) ||
        Math.min(ia, ib, ic) < 0 || Math.max(ia, ib, ic) >= vertices ||
        (labels && (!Number.isInteger(label) || label < 0 || label > maxID)))
      throw Error('Invalid orthographic index or label')
    const a = ia * 3, b = ib * 3, c = ic * 3
    const px = p[a], py = p[a + 1], qx = p[b], qy = p[b + 1], rx = p[c], ry = p[c + 1]
    const uX = qx - px, uY = qy - py, vX = rx - px, vY = ry - py
    const cross = uX * vY - vX * uY
    const z0 = p[a + 2], z1 = p[b + 2], z2 = p[c + 2]
    if (!Number.isFinite(cross) || !Number.isFinite(z0) || !Number.isFinite(z1) || !Number.isFinite(z2))
      throw Error('Invalid orthographic projection')
    if (Math.abs(cross) <= minArea || (cull === 'back' && cross < 0) || (cull === 'front' && cross > 0)) continue

    // Sort only the span endpoints. Keep interpolation in source order.
    let ax = px, ay = py, bx = qx, by = qy, cx = rx, cy = ry
    if (ay > by) { ax = qx; ay = qy; bx = px; by = py }
    if (by > cy) { cx = bx; cy = by; bx = rx; by = ry }
    if (ay > by) { bx = ax; by = ay; ax = rx; ay = ry }
    const first = Math.max(top, Math.ceil(ay))
    const end = Math.min(bottom, inclusive ? Math.floor(cy) + 1 : Math.ceil(cy))
    const lo = Math.max(left, Math.ceil(Math.min(ax, bx, cx)))
    const hi = Math.min(right, inclusive ? Math.floor(Math.max(ax, bx, cx)) + 1 : Math.ceil(Math.max(ax, bx, cx)))
    if (first >= end || lo >= hi) continue
    const box = (end - first) * (hi - lo)
    cost += box
    if (cost > budget || !Number.isSafeInteger(cost)) throw Error('Orthographic raster budget exceeded')

    // Inclusive surfaces may touch both sides of an edge. Dilate the
    // span triangle about its centroid, then test the original barycentrics.
    // Small faces cost less to test directly. Keep the original bounds.
    const spans = !inclusive || hi - lo > 8
    if (inclusive && spans) {
      const e = Math.max(2 * epsilon, 1e-10)
      const sx = ax + bx + cx, sy = ay + by + cy
      ax += e * (3 * ax - sx); bx += e * (3 * bx - sx); cx += e * (3 * cx - sx)
      ay += e * (3 * ay - sy); by += e * (3 * by - sy); cy += e * (3 * cy - sy)
    }
    const ac = (cx - ax) / (cy - ay)
    const ab = by === ay ? 0 : (bx - ax) / (by - ay)
    const bc = cy === by ? 0 : (cx - bx) / (cy - by)
    for (let y = first; y < end; y++) {
      let start = lo, stop = hi
      if (spans && (!inclusive || (y > ay && y < cy))) {
        const across = ax + (y - ay) * ac
        const short = y < by ? ax + (y - ay) * ab : bx + (y - by) * bc
        const low = Math.min(across, short), high = Math.max(across, short)
        start = Math.max(lo, inclusive ? Math.floor(low) : Math.ceil(low))
        stop = Math.min(hi, inclusive ? Math.ceil(high) + 1 : Math.ceil(high))
      }
      const s = (y - py) * vX, r = (y - py) * uX
      for (let x = start; x < stop; x++) {
        const u = ((x - px) * vY - s) / cross, v = (r - (x - px) * uY) / cross
        let w = 1 - u - v
        if (inclusive) {
          if (u < -epsilon || v < -epsilon) continue
          // 1-u-v can round below zero on both copies of a shared edge.
          // Evaluate that edge directly when it could reject the pixel.
          if (w < -epsilon) {
            w = ((qx - x) * (ry - y) - (rx - x) * (qy - y)) / cross
            if (w < -epsilon) continue
          }
        }
        const at = y * width + x
        const z = w * z0 + u * z1 + v * z2
        const sample = compact ? Math.fround(z) : z
        if (!Number.isFinite(sample))
          throw Error('Invalid orthographic depth')
        if (accept && !accept(x, y, z, at, k / 3, w, u, v, cross)) continue
        const value = inclusive ? z : sample
        if (value <= depth[at]) continue
        depth[at] = value
        if (ids) ids[at] = label
        if (coords) {
          coords[at * 2] = w * uv[ia * 2] + u * uv[ib * 2] + v * uv[ic * 2]
          coords[at * 2 + 1] = w * uv[ia * 2 + 1] + u * uv[ib * 2 + 1] + v * uv[ic * 2 + 1]
          if (!Number.isFinite(coords[at * 2]) || !Number.isFinite(coords[at * 2 + 1]))
            throw Error('Invalid orthographic UV')
        }
        if (normals) {
          let nx = w * n[a] + u * n[b] + v * n[c]
          let ny = w * n[a + 1] + u * n[b + 1] + v * n[c + 1]
          let nz = w * n[a + 2] + u * n[b + 2] + v * n[c + 2]
          let len = Math.sqrt(nx * nx + ny * ny + nz * nz)
          if (len < 1e-150 || !Number.isFinite(len)) {
            const scale = Math.max(Math.abs(nx), Math.abs(ny), Math.abs(nz))
            if (!Number.isFinite(scale)) throw Error('Invalid orthographic normal')
            if (scale) {
              nx /= scale; ny /= scale; nz /= scale
              len = Math.hypot(nx,ny,nz)
            }
          }
          const inv = len ? 1 / len : 0
          normals[at * 3] = nx * inv
          normals[at * 3 + 1] = ny * inv
          normals[at * 3 + 2] = nz * inv
        }
        if (tangents) for (let i = 0; i < 3; i++) {
          tangents[at * 3 + i] = w * t[a + i] + u * t[b + i] + v * t[c + i]
          if (!Number.isFinite(tangents[at * 3 + i])) throw Error('Invalid orthographic tangent')
        }
        if (write) write(at, k / 3, w, u, v, cross)
      }
    }
  }
  return cost
}
