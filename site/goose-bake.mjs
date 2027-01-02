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
