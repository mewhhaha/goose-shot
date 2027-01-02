// Offline texture baking for typed-array clients. Samples are at the
// centres of texels. Coordinates use image rows, increasing downwards.
// Compare the actual sample position, as in the fragment loop. Subtracting
// a fractional offset can round a vertex just outside its own bounds.
function firstSample(v, offset) {
  const i = Math.ceil(v) - 1
  return i + offset < v ? i + 1 : i
}
function lastSample(v, offset) {
  const i = Math.floor(v)
  return i + offset > v ? i - 1 : i
}

export function rasterUV(xy, width, height, write, {
  determinant, epsilon = 0, budget = Infinity, sampleOffset = .5
} = {}) {
  const [x, y, x1, y1, x2, y2] = xy
  const area = determinant ?? ((x1 - x) * (y2 - y) - (x2 - x) * (y1 - y))
  if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width < 1 || height < 1 ||
      ![x, y, x1, y1, x2, y2, area, epsilon, sampleOffset].every(Number.isFinite) ||
      sampleOffset < 0 || sampleOffset > 1 || epsilon < 0 || !(budget >= 0))
    throw Error('Invalid UV triangle or raster bounds')
  if (!area) return 0
  const left = Math.max(0, firstSample(Math.min(x, x1, x2), sampleOffset))
  const top = Math.max(0, firstSample(Math.min(y, y1, y2), sampleOffset))
  const right = Math.min(width - 1, lastSample(Math.max(x, x1, x2), sampleOffset))
  const bottom = Math.min(height - 1, lastSample(Math.max(y, y1, y2), sampleOffset))
  const cost = Math.max(0, right - left + 1) * Math.max(0, bottom - top + 1)
  if (cost > budget || !Number.isSafeInteger(cost)) throw Error('UV raster budget exceeded')
  if (!cost) return 0
  for (let j = top; j <= bottom; j++) for (let i = left; i <= right; i++) {
    const s = i + sampleOffset - x, t = j + sampleOffset - y
    const u = (s * (y2 - y) - t * (x2 - x)) / area
    const v = (t * (x1 - x) - s * (y1 - y)) / area
    if (u >= -epsilon && v >= -epsilon && u + v <= 1 + epsilon) write(i, j, 1 - u - v, u, v)
  }
  return cost
}

// Breadth first from the caller's ordered seeds. Copy the nonzero mask
// with each texel, so a packed colour or island id can double as the mask.
// copy(to, from) handles any further channels in the same pass.
export function padTexels({width, height, queue, count, mask, copy, allow, distance = Infinity,
                           x = 0, y = 0, w = width, h = height}) {
  if (![width, height, x, y, w, h, count].every(Number.isSafeInteger) ||
      x < 0 || y < 0 || w < 1 || h < 1 || x + w > width || y + h > height ||
      mask.length !== width * height || mask.length > 0x7fffffff ||
      !(queue instanceof Uint32Array || queue instanceof Int32Array) ||
      queue.length < w * h || count < 0 || count > w * h ||
      !(distance === Infinity || (Number.isSafeInteger(distance) && distance >= 0)))
    throw Error('Invalid atlas or chart bounds')
  const right = x + w - 1, first = y * width, last = first + (h - 1) * width
  for (let k = 0; k < count; k++) {
    const i = queue[k], column = i % width
    if (column < x || column > right || i < first || i >= last + width || !mask[i] ||
        (allow && !allow(i))) throw Error('Invalid chart seed')
  }
  function grow(to, from) {
    if (mask[to] || (allow && !allow(to))) return
    if (count >= queue.length) throw Error('Chart queue overflow')
    mask[to] = mask[from]
    if (copy) copy(to, from)
    queue[count++] = to
  }
  let k = 0
  for (let step = 0; step < distance && k < count; step++) {
    const end = count
    while (k < end) {
      const i = queue[k++], column = i % width
      if (column > x) grow(i - 1, i)
      if (column < right) grow(i + 1, i)
      if (i >= first + width) grow(i - width, i)
      if (i < last) grow(i + width, i)
    }
  }
  return count
}

// Visit every intersection of a +Z grid ray, including surfaces hidden
// behind the first one. Each shared edge belongs to one incident face
// when both project to the same winding. Coincident shells stay distinct.
export function rasterCrossings({positions: p, indices}, width, height, visit, {
  sampleOffset = .5, minArea = 0, budget = Infinity
} = {}) {
  const vertices = p.length / 3
  if (!Number.isSafeInteger(p.length) || !Number.isSafeInteger(indices.length) ||
      p.length < 0 || indices.length < 0 || !Number.isInteger(vertices) || indices.length % 3 ||
      !Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width < 1 || height < 1 ||
      width > 2**52 || height > 2**52 ||
      !Number.isSafeInteger(width * height) || typeof visit !== 'function' ||
      !Number.isFinite(sampleOffset) || sampleOffset < 0 || sampleOffset > 1 ||
      !Number.isFinite(minArea) || minArea < 0 ||
      !(budget === Infinity || (Number.isSafeInteger(budget) && budget >= 0)))
    throw Error('Invalid crossing grid or options')

  // Increasing image rows. On an aligned box the max edges own ties.
  function owns(ax, ay, bx, by, sign) {
    return ay === by ? (bx-ax)*sign < 0 : (by-ay)*sign > 0
  }
  let cost = 0
  for (let k = 0; k < indices.length; k += 3) {
    const ia = indices[k], ib = indices[k+1], ic = indices[k+2]
    if (!Number.isInteger(ia) || !Number.isInteger(ib) || !Number.isInteger(ic) ||
        Math.min(ia,ib,ic) < 0 || Math.max(ia,ib,ic) >= vertices)
      throw Error('Invalid crossing index')
    const a = 3*ia, b = 3*ib, c = 3*ic
    const ax = p[a], ay = p[a+1], az = p[a+2]
    const bx = p[b], by = p[b+1], bz = p[b+2]
    const cx = p[c], cy = p[c+1], cz = p[c+2]
    if (![ax,ay,az,bx,by,bz,cx,cy,cz].every(Number.isFinite))
      throw Error('Invalid crossing position')
    const area = (bx-ax)*(cy-ay) - (by-ay)*(cx-ax)
    if (!Number.isFinite(area)) throw Error('Invalid crossing area')
    if (!area || Math.abs(area) < minArea) continue
    const x0 = Math.max(0, firstSample(Math.min(ax,bx,cx),sampleOffset))
    const y0 = Math.max(0, firstSample(Math.min(ay,by,cy),sampleOffset))
    const x1 = Math.min(width-1, lastSample(Math.max(ax,bx,cx),sampleOffset))
    const y1 = Math.min(height-1, lastSample(Math.max(ay,by,cy),sampleOffset))
    if (x1 < x0 || y1 < y0) continue
    cost += (x1-x0+1)*(y1-y0+1)
    if (cost > budget || !Number.isSafeInteger(cost)) throw RangeError('Crossing raster budget exceeded')

    const sign = Math.sign(area)
    const ab = owns(ax,ay,bx,by,sign), bc = owns(bx,by,cx,cy,sign), ca = owns(cx,cy,ax,ay,sign)
    for (let j = y0; j <= y1; j++) {
      const y = j + sampleOffset, da = ay-y, db = by-y, dc = cy-y
      for (let i = x0; i <= x1; i++) {
        const x = i + sampleOffset, pa = ax-x, pb = bx-x, pc = cx-x
        // Both triangles evaluate the same two products on a shared
        // edge, in opposite order. Never derive an edge by subtraction.
        const u = pb*dc - pc*db
        if (u*sign < 0 || (u === 0 && !bc)) continue
        const v = pc*da - pa*dc
        if (v*sign < 0 || (v === 0 && !ca)) continue
        const w = pa*db - pb*da
        if (w*sign < 0 || (w === 0 && !ab)) continue
        // Normalize once, after interpolation. A flat face exactly on a
        // slice must never wobble to the next cell along the same plane.
        const total = u + v + w
        if (!Number.isFinite(total) || total === 0) throw Error('Invalid crossing weights')
        const z = az === bz && az === cz ? az : (az*u + bz*v + cz*w) / total
        if (!Number.isFinite(z)) throw Error('Invalid crossing depth')
        visit(i, j, z, sign, k/3)
      }
    }
  }
  return cost
}
