// Visibility for JS clients. The caller projects vertices and owns all buffers.
const validSize = n => Number.isSafeInteger(n) && n > 0
const floating = a => a instanceof Float32Array || a instanceof Float64Array
const limit = a => a instanceof Uint8Array ? 255 : a instanceof Uint16Array ? 65535 :
                   a instanceof Uint32Array ? 4294967295 : -1

// Match the half-open scanlines in src/raster.goose. Integers are
// pixel centres. Larger Z wins, so clear depth to -Infinity.
export function rasterOrtho(mesh, target, {
  id = 0, labels, cull = 'none', minArea = 0, inclusive = false, epsilon = 0,
  clip, accept, write, budget = Infinity, depthWrite = true, earlyDepth = false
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
  if (typeof depthWrite !== 'boolean' || typeof earlyDepth !== 'boolean' ||
      typeof inclusive !== 'boolean' || !['none', 'back', 'front'].includes(cull) || !Number.isFinite(minArea) || minArea < 0 ||
      !Number.isFinite(epsilon) || epsilon < 0 || epsilon > 1 || (!inclusive && epsilon) ||
      !(budget === Infinity || (Number.isSafeInteger(budget) && budget >= 0)) || (accept && typeof accept !== 'function') ||
      (write && typeof write !== 'function'))
    throw Error('Invalid orthographic options')

  const compact = depth instanceof Float32Array
  // Closed depth maps need the original weights for depth ties, but
  // have no labels, material attributes or callbacks to interpolate.
  const shadow = depthWrite && inclusive && !accept && !write && !normals && !coords && !tangents && !ids
  // A float32 overflows at the midpoint above the largest finite value.
  // Compare before rounding so the depth tie rule stays unchanged.
  const ceiling = compact ? 2 ** 128 - 2 ** 103 : Infinity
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
    // Narrow only well-conditioned spans. Near-collinear edges and
    // far off-screen endpoints can lose boundary samples to cancellation.
    let spans = !inclusive || (hi - lo > 3 &&
      Math.max(Math.abs(ax), Math.abs(bx), Math.abs(cx), Math.abs(ay), Math.abs(cy)) < 65536 &&
      Math.abs(cross) > 1e-4 * (1 + Math.max(Math.abs(uX), Math.abs(vX)) * (cy - ay)))
    if (inclusive && spans) {
      const e = Math.max(2 * epsilon, 1e-10)
      const sx = ax + bx + cx, sy = ay + by + cy
      ax += e * (3 * ax - sx); bx += e * (3 * bx - sx); cx += e * (3 * cx - sx)
      ay += e * (3 * ay - sy); by += e * (3 * by - sy); cy += e * (3 * cy - sy)
    }
    const ac = (cx - ax) / (cy - ay)
    const ab = by === ay ? 0 : (bx - ax) / (by - ay)
    const bc = cy === by ? 0 : (cx - bx) / (cy - by)
    // The guard above bounds the screen extent by 2^17 and the ratio
    // of determinant terms to area by 10^4. A 1e-5 pixel pad on both
    // axes leaves >30 times their product in double precision ulps.
    // Convert the vertical pad to x with the steepest edge.
    const pad = inclusive && spans ? 1e-5 * (1 + Math.max(Math.abs(ac), Math.abs(ab), Math.abs(bc))) : 0
    // For a nearly horizontal edge the uncertainty may span many
    // pixels. Use the clipped box in that case, even if it is wide.
    if (!(pad < 1)) spans = false
    for (let y = first; y < end; y++) {
      let start = lo, stop = hi
      if (spans && (!inclusive || (y > ay && y < cy))) {
        const across = ax + (y - ay) * ac
        const short = y < by ? ax + (y - ay) * ab : bx + (y - by) * bc
        const low = Math.min(across, short), high = Math.max(across, short)
        start = Math.max(lo, Math.ceil(low - pad))
        stop = Math.min(hi, inclusive ? Math.floor(high + pad) + 1 : Math.ceil(high))
      }
      const s = (y - py) * vX, r = (y - py) * uX
      if (shadow) {
        for (let x = start; x < stop; x++) {
          const u = ((x - px) * vY - s) / cross, v = (r - (x - px) * uY) / cross
          if (u < -epsilon || v < -epsilon) continue
          let w = 1 - u - v
          if (w < -epsilon) {
            w = ((qx - x) * (ry - y) - (rx - x) * (qy - y)) / cross
            if (w < -epsilon) continue
          }
          const z = w * z0 + u * z1 + v * z2
          if (!(Math.abs(z) < ceiling)) throw Error('Invalid orthographic depth')
          const at = y * width + x
          if (z <= depth[at]) continue
          depth[at] = z
        }
        continue
      }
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
        // Section tests need every crossing. A texture mask can instead
        // wait until the sample clears the existing opaque depth.
        if (accept && !earlyDepth && !accept(x, y, z, at, k / 3, w, u, v, cross)) continue
        const value = inclusive ? z : sample
        if (value <= depth[at]) continue
        if (accept && earlyDepth && !accept(x, y, z, at, k / 3, w, u, v, cross)) continue
        if (depthWrite) depth[at] = value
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

// Canvas pixel centres at (x+.5, y+.5), +Y down. Submit [x,y,z]
// (linear NDC depth), or [x,y,1/w] with perspective {scale,bias}.
// The closest sample in [-1,1] wins. Clear depth to +Infinity.
export function projectedRaster({width, height, depth}, {
  perspective, winding = 'both', minArea = 0, write, budget = Infinity
} = {}) {
  if (!validSize(width) || !validSize(height) || !floating(depth) || depth.length !== width*height)
    throw Error('Invalid projected target')
  const {scale, bias} = perspective ?? {}
  if ((perspective != null && (!Number.isFinite(scale) || scale >= 0 || !Number.isFinite(bias))) ||
      !['both','cw','ccw'].includes(winding) || !Number.isFinite(minArea) || minArea < 0 ||
      (write !== undefined && typeof write !== 'function') ||
      !(budget === Infinity || (Number.isSafeInteger(budget) && budget >= 0)))
    throw Error('Invalid projected options')

  // One frame can include immediate triangles and indexed batches with
  // extra attributes. Keep a single budget across all submissions.
  let cost = 0
  return function draw({positions: p, indices, stride = 3}) {
    const rounding = p instanceof Float32Array ? 2**-24 : 0
    const count = p.length / stride, size = indices == null ? count : indices.length
    if (!Number.isSafeInteger(p.length) || !Number.isSafeInteger(stride) || stride < 3 ||
        !Number.isSafeInteger(count) || count < 0 || !Number.isSafeInteger(size) || size%3 || size < 0)
      throw Error('Invalid projected streams')
    for (let k=0; k<size; k+=3) {
      const i = indices ? indices[k] : k
      const j = indices ? indices[k+1] : k+1
      const l = indices ? indices[k+2] : k+2
      if (!Number.isInteger(i) || !Number.isInteger(j) || !Number.isInteger(l) ||
          Math.min(i,j,l)<0 || Math.max(i,j,l)>=count)
        throw Error('Invalid projected index')
      const a=i*stride, b=j*stride, c=l*stride
      const ax=p[a], ay=p[a+1], qa=p[a+2]
      const bx=p[b], by=p[b+1], qb=p[b+2]
      const cx=p[c], cy=p[c+1], qc=p[c+2]
      const area = (bx-ax)*(cy-ay) - (by-ay)*(cx-ax)
      if (!Number.isFinite(ax) || !Number.isFinite(ay) || !Number.isFinite(qa) ||
          !Number.isFinite(bx) || !Number.isFinite(by) || !Number.isFinite(qb) ||
          !Number.isFinite(cx) || !Number.isFinite(cy) || !Number.isFinite(qc) || !Number.isFinite(area))
        throw Error('Non-finite projected triangle')
      if (Math.abs(area) <= minArea || (winding === 'ccw' && area > 0) || (winding === 'cw' && area < 0)) continue
      // Geometry crossing the eye plane needs clipping before projection.
      if (perspective && Math.min(qa,qb,qc) <= 0) continue
      const left = Math.max(0, Math.ceil(Math.min(ax,bx,cx)-.5))
      const right = Math.min(width-1, Math.floor(Math.max(ax,bx,cx)-.5))
      const top = Math.max(0, Math.ceil(Math.min(ay,by,cy)-.5))
      const bottom = Math.min(height-1, Math.floor(Math.max(ay,by,cy)-.5))
      if (left > right || top > bottom) continue
      cost += (right-left+1)*(bottom-top+1)
      if (!Number.isSafeInteger(cost) || cost > budget) throw Error('Projected raster budget exceeded')
      for (let y=top; y<=bottom; y++) {
        const py = y+.5
        for (let x=left; x<=right; x++) {
          const px = x+.5
          const u = ((bx-px)*(cy-py) - (by-py)*(cx-px)) / area
          const v = ((cx-px)*(ay-py) - (cy-py)*(ax-px)) / area
          if (u < 0 || v < 0) continue
          let w = 1-u-v
          if (w < 0) {
            w = ((ax-px)*(by-py) - (ay-py)*(bx-px)) / area
            if (w < 0) continue
          }
          // A constant plane at either clip limit must stay on the
          // plane even if the weights sum to one plus a rounding error.
          const q = qa === qb && qa === qc ? qa : u*qa + v*qb + w*qc
          let z = perspective ? scale*q+bias : q
          const at = x + width*y
          if (!Number.isFinite(z) || (perspective && !(q > 0))) throw Error('Invalid projected depth')
          if (z < -1 || z > 1) {
            if (!perspective) continue
            // A rounded projection matrix can put an exact clip plane
            // just outside the gate. Bound cancellation by the magnitudes
            // of both terms, including rounding of the reciprocal.
            const e = 2*Number.EPSILON
            const tolerance = e + (e+rounding)*Math.abs(scale*q) + e*Math.abs(bias)
            if (Math.abs(z)-1 > tolerance) continue
            z = Math.sign(z)
          }
          if (z >= depth[at]) continue
          depth[at] = z
          if (write) {
            if (perspective) write(at, k/3, u*qa/q, v*qb/q, w*qc/q)
            else write(at, k/3, u, v, w)
          }
        }
      }
    }
    return cost
  }
}
