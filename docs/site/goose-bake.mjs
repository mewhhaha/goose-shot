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
      p.length < 0 || indices.length < 0 || p.length % 3 || indices.length % 3 ||
      !Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width < 1 || height < 1 ||
      width > 2**52 || height > 2**52 ||
      !Number.isSafeInteger(width * height) || typeof visit !== 'function' ||
      !Number.isFinite(sampleOffset) || sampleOffset < 0 || sampleOffset > 1 ||
      !Number.isFinite(minArea) || minArea < 0 ||
      !(budget === Infinity || (Number.isSafeInteger(budget) && budget >= 0)))
    throw Error('Invalid crossing grid or options')

  const half = Number.isInteger(2*sampleOffset)
  const small = n => Math.abs(n) <= 32768 && Number.isInteger(2*n)
  // Increasing image rows. On an aligned box the high edges own ties.
  const owns = (dx,dy,sign) => dy ? dy*sign > 0 : dx*sign < 0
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
    const face = [ax,ay,az,bx,by,bz,cx,cy,cz]
    if (!face.every(Number.isFinite))
      throw Error('Invalid crossing position')
    const spanX = Math.max(ax,bx,cx)-Math.min(ax,bx,cx)
    const spanY = Math.max(ay,by,cy)-Math.min(ay,by,cy)
    if (!spanX || !spanY) continue
    const scale = spanX*spanY
    let area = (bx-ax)*(cy-ay) - (by-ay)*(cx-ax)
    if (!Number.isFinite(area) || !Number.isFinite(scale)) throw Error('Invalid crossing area')
    // Each edge is a difference of two products bounded by scale
    // inside the face rectangle. Recheck uncertain signs and slice ties.
    // On a bounded half-grid, doubled magnitudes are at most 2^16
    // and determinants at most 2^35. The three weighted depths add
    // to less than 2^53, so only the final division can round.
    const fixed = half && face.every(small)
    const tol = fixed ? 0 : Math.max(64*Number.EPSILON*scale,64*Number.MIN_VALUE)
    const thin = scale < 1e-280 || Math.abs(area) <= Math.max(1e-8*scale,tol)
    let precise
    if (!fixed && (thin || Math.abs(Math.abs(area)-minArea) <= tol)) {
      precise = exactCrossing(face,sampleOffset)
      area = precise.area
    }
    // A nonzero projected determinant can be smaller than the least
    // representable double. Its direction is still known exactly.
    const sign = Math.sign(area) || precise?.sign
    if (!sign || Math.abs(area) < minArea) continue
    const x0 = Math.max(0, firstSample(Math.min(ax,bx,cx),sampleOffset))
    const y0 = Math.max(0, firstSample(Math.min(ay,by,cy),sampleOffset))
    const x1 = Math.min(width-1, lastSample(Math.max(ax,bx,cx),sampleOffset))
    const y1 = Math.min(height-1, lastSample(Math.max(ay,by,cy),sampleOffset))
    if (x1 < x0 || y1 < y0) continue
    cost += (x1-x0+1)*(y1-y0+1)
    if (cost > budget || !Number.isSafeInteger(cost)) throw RangeError('Crossing raster budget exceeded')

    const ab = owns(bx-ax,by-ay,sign), bc = owns(cx-bx,cy-by,sign), ca = owns(ax-cx,ay-cy,sign)
    const flat = az === bz && az === cz
    const tie = tol/Math.abs(area)*Math.max(Math.abs(az),Math.abs(bz),Math.abs(cz))
    for (let j = y0; j <= y1; j++) {
      const y = j + sampleOffset, da = ay-y, db = by-y, dc = cy-y
      for (let i = x0; i <= x1; i++) {
        const x = i + sampleOffset, pa = ax-x, pb = bx-x, pc = cx-x
        // Both triangles evaluate the same two products on a shared
        // edge, in opposite order. Keep all three tests independent
        // until we know the signs exactly.
        const u = pb*dc - pc*db
        if (u*sign < -tol) continue
        const v = pc*da - pa*dc
        if (v*sign < -tol) continue
        const w = pa*db - pb*da
        if (w*sign < -tol) continue
        let z = flat ? az : (az*u + bz*v + cz*w) / (u+v+w)
        // A shared sloped surface can cross a slice exactly. Rounding
        // different orders of the same products can put the two copies
        // in adjacent cells and leave a nonzero winding between them.
        if (fixed) {
          if ((!u && !bc) || (!v && !ca) || (!w && !ab)) continue
        } else if (thin || Math.abs(u)<=tol || Math.abs(v)<=tol || Math.abs(w)<=tol ||
            !Number.isFinite(z) || (!flat && (Math.abs(z*area)<1e-280 ||
              Math.abs(z-(Math.floor(z)+.5)) <= tie))) {
          precise ??= exactCrossing(face,sampleOffset)
          z = precise.sample(x,y,ab,bc,ca)
          if (z === undefined) continue
        }
        if (!Number.isFinite(z)) throw Error('Invalid crossing depth')
        visit(i, j, z, sign, k/3)
      }
    }
  }
  return cost
}

// Only near an edge, a half-depth boundary or a nearly singular face.
// Keep the exact integer grid for products and division until the final
// conversion to a floating-point depth. Including the offset and 1 makes
// every rounded grid sample representable with the same unit.
function exactCrossing(face,offset) {
  const view = new DataView(new ArrayBuffer(8))
  function exponent(v) {
    view.setFloat64(0,Math.abs(v))
    return v ? ((view.getUint16(0) >> 4) || 1)-1075 : 0
  }
  const unit = Math.min(...face.map(exponent),exponent(offset),-52)
  const scale = 2**-unit
  function integer(v) {
    if (Number.isFinite(v*scale)) return BigInt(v*scale)
    if (!v) return 0n
    const power = exponent(v)
    return BigInt(v / 2**power) << BigInt(power-unit)
  }
  // Round n/d * 2^power once, including when a subnormal has fewer
  // than 53 significant bits. Only divide integers after scaling.
  function number(n,d,power) {
    if (!n) return 0
    if (power >= -1022 && n%d === 0n) {
      const exact = Number(n/d)
      if (Number.isFinite(exact)) return exact*2**power
    }
    const sign = (n < 0) === (d < 0) ? 1 : -1
    if (n < 0) n = -n
    if (d < 0) d = -d
    let bits = n.toString(2).length - d.toString(2).length
    if (bits < 0 ? (n << BigInt(-bits)) < d : n < (d << BigInt(bits))) bits--
    const shift = Math.max(bits-52,-1074-power)
    if (shift < 0) n <<= BigInt(-shift)
    else d <<= BigInt(shift)
    const whole = n/d, twice = 2n*(n%d)
    const up = twice > d || (twice === d && (whole&1n) === 1n)
    return sign*Number(whole + (up ? 1n : 0n))*2**(shift+power)
  }
  const [ax,ay,az,bx,by,bz,cx,cy,cz] = face.map(integer)
  const det = (bx-ax)*(cy-ay) - (by-ay)*(cx-ax)
  const area = number(det,1n,unit*2)
  function sample(px,py,ab,bc,ca) {
    const x = integer(px), y = integer(py)
    const u = (bx-x)*(cy-y) - (cx-x)*(by-y)
    const v = (cx-x)*(ay-y) - (ax-x)*(cy-y)
    const w = det-u-v
    if ((u ? (u>0)!==(det>0) : !bc) || (v ? (v>0)!==(det>0) : !ca) ||
        (w ? (w>0)!==(det>0) : !ab)) return
    return number(az*u+bz*v+cz*w,det,unit)
  }
  return {area,sign:det>0n ? 1 : det<0n ? -1 : 0,sample}
}
