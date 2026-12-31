// Silhouette extraction and editable skeleton suggestions for a single view.
const clamp = (x, a, b) => Math.min(b, Math.max(a, x))

export function checkFrame({width: w, height: h, data} = {}) {
  if (![w, h].every(v => Number.isInteger(v) && v >= 2 && v <= 2048) ||
      !(data instanceof Uint8ClampedArray || data instanceof Uint8Array) ||
      data.length !== 4 * w * h) {
    throw Error('Expected 2–2048 pixels per side and RGBA bytes')
  }
}

// Find the most common edge colour, excluding transparent pixels. Use the mean
// of that bin so a handful of points touching the border don't spoil a cutout.
export function segment(frame, {threshold = 36} = {}) {
  checkFrame(frame)
  if (!Number.isFinite(threshold) || threshold < 0 || threshold > 255) {
    throw Error('Threshold must be between 0 and 255')
  }
  const {width: w, height: h, data} = frame
  const bins = new Map()
  let transparent = 0, count = 0
  function border(i) {
    const [r, g, b, a] = data.subarray(i * 4, i * 4 + 4)
    count++
    if (a < 128) return void transparent++
    const key = (r >> 4) * 256 + (g >> 4) * 16 + (b >> 4)
    if (!bins.has(key)) bins.set(key, [0, 0, 0, 0])
    const bin = bins.get(key)
    bin[0] += r; bin[1] += g; bin[2] += b; bin[3]++
  }
  for (let x = 0; x < w; x++) { border(x); border((h - 1) * w + x) }
  for (let y = 1; y < h - 1; y++) { border(y * w); border(y * w + w - 1) }
  const alpha = transparent >= count * 0.1
  const [r, g, b, n] = [...bins.values()].sort((a, b) => b[3] - a[3])[0] || [0, 0, 0, 1]
  const mask = new Uint8Array(w * h)
  for (let i = 0; i < mask.length; i++) {
    const j = 4 * i
    if (data[j + 3] < 128) continue
    mask[i] = +(alpha || (data[j] - r / n) ** 2 + (data[j + 1] - g / n) ** 2 +
                          (data[j + 2] - b / n) ** 2 > 3 * threshold ** 2)
  }
  // Suppress tiny isolated flecks (compression or antialiasing) in opaque frames.
  const limit = Math.min(64, Math.floor(w * h / 16000))
  if (!alpha && limit > 1) {
    const queue = new Int32Array(w * h)
    for (let i = 0; i < mask.length; i++) {
      if (mask[i] !== 1) continue
      queue[0] = i
      mask[i] = 2
      let length = 1
      function add(p) {
        if (mask[p] === 1) {
          mask[p] = 2
          queue[length++] = p
        }
      }
      for (let k = 0; k < length; k++) {
        const p = queue[k]
        if (p % w) add(p - 1)
        if (p % w < w - 1) add(p + 1)
        add(p - w); add(p + w)
      }
      if (length < limit) for (let k = 0; k < length; k++) mask[queue[k]] = 0
    }
    for (let i = 0; i < mask.length; i++) mask[i] >>= 1
  }
  return mask
}

// A padded coarse grid keeps the distance transform and branch tracing cheap.
function grid({mask, width, height}) {
  if (!(mask instanceof Uint8Array) || mask.length !== width * height ||
      !mask.includes(1)) throw Error('Paint a silhouette before suggesting bones')
  const s = Math.max(1, Math.ceil(Math.max(width, height) / 192))
  const w = Math.ceil(width / s) + 2, h = Math.ceil(height / s) + 2
  const g = new Uint8Array(w * h)
  let l = w, r = 0, t = h, b = 0
  for (let i = 0; i < mask.length; i++) {
    if (!mask[i]) continue
    const x = 1 + Math.floor(i % width / s), y = 1 + Math.floor(i / width / s)
    g[y * w + x] = 1
    l = Math.min(l, x); t = Math.min(t, y)
    r = Math.max(r, x); b = Math.max(b, y)
  }
  const joints = []
  function add(name, parent, x, y, z = 0) {
    const u = clamp((x - .5) * s / width, 0, 1)
    const v = clamp((y - .5) * s / height, 0, 1)
    if (parent >= 0 && Math.hypot(joints[parent].x - u, joints[parent].y - v) < 1e-6) return parent
    return joints.push({name, parent, x: u, y: v, z}) - 1
  }
  return {g, w, h, l, r, t, b, joints, add}
}

// Grow each branch from the current skeleton, preferring paths through thick
// sections. A decreasing distance-to-boundary score stops short of the contour.
function branches({g, w, l, r, t, b, joints, add}) {
  const d = Float32Array.from(g, v => v * 1e6)
  const offsets = [1, -1, w, -w, w - 1, w + 1, -w - 1, 1 - w]
  for (const step of [1, -1]) {
    const stride = w * step
    for (let k = 0; k < g.length; k++) {
      const i = step > 0 ? k : g.length - 1 - k
      if (g[i]) d[i] = Math.min(d[i], d[i - step] + 1, d[i - stride] + 1,
        d[i - stride - 1] + Math.SQRT2, d[i - stride + 1] + Math.SQRT2)
    }
  }
  let root = 0, best = -Infinity
  for (let i = 0; i < d.length; i++) {
    if (!g[i]) continue
    const rank = d[i] - .07 * Math.hypot(i % w - (l + r) / 2, Math.floor(i / w) - (t + b) / 2)
    if (rank > best) { root = i; best = rank }
  }
  const seeds = new Map([[root, add('Root', -1, root % w, Math.floor(root / w))]])
  const cost = new Float32Array(g.length), prev = new Int32Array(g.length)
  const queued = new Uint8Array(g.length), todo = new Int32Array(g.length)
  const scale = Math.max(r - l, b - t)
  while (joints.length < 24) {
    cost.fill(Infinity)
    let first = 0, last = 0
    for (const i of seeds.keys()) {
      cost[i] = 0
      queued[i] = 1
      todo[last++] = i
    }
    while (first !== last) {
      const i = todo[first++ % todo.length]
      queued[i] = 0
      for (let k = 0; k < 8; k++) {
        const p = i + offsets[k]
        if (!g[p]) continue
        const score = Math.fround(cost[i] + (k < 4 ? 1 : Math.SQRT2) * (1 + 1.8 / d[p]))
        if (score >= cost[p]) continue
        prev[p] = i
        cost[p] = score
        if (!queued[p]) {
          queued[p] = 1
          todo[last++ % todo.length] = p
        }
      }
    }
    let end = root, far = 0
    for (let i = 0; i < g.length; i++) {
      if (!Number.isFinite(cost[i])) continue
      const score = cost[i] * Math.min(1, .52 + .24 * d[i])
      if (score > far) { far = score; end = i }
    }
    const path = []
    while (!seeds.has(end)) { path.push(end); end = prev[end] }
    if (path.length < Math.max(2, scale * .115, d[end] * 1.32)) break
    let parent = seeds.get(end)
    const n = Math.min(24 - joints.length, Math.ceil(path.length / Math.max(4, scale * .14)))
    for (let j = n - 1; j >= 0; j--) {
      const p = path[Math.floor((j + .2) / n * path.length)]
      parent = add('Joint ' + joints.length, parent, p % w, Math.floor(p / w))
      seeds.set(p, parent)
    }
  }
  return joints
}

function quadruped({g, w, l, r, t, b, joints, add}) {
  // Estimate the trunk from the deepest vertical spans. A raised tail can
  // otherwise shift the suggested shoulder several centimetres above the back.
  const columns = []
  for (let x = l; x <= r; x++) {
    let count = 0, top = b, bottom = t
    for (let y = t; y <= b; y++) if (g[y * w + x]) {
      count++; top = Math.min(top, y); bottom = y
    }
    columns.push({x, count, top, bottom})
  }
  const spans = columns.map(c => c.count).sort((a, b) => b - a)
  const trunk = columns.filter(c => c.count > .6 * spans[Math.floor(spans.length * .25)])
  if (trunk.length < 4) throw Error('A quadruped needs a wider side view')
  const back = trunk.map(c => c.top).sort((a, b) => a - b)[Math.floor(trunk.length / 2)]
  const height = b - back, a = trunk[0].x, z = trunk.at(-1).x
  const y = f => back + height * f
  function runs(row) {
    const parts = []
    let x = l
    for (; x <= r;) {
      if (!g[Math.round(row) * w + x]) { x++; continue }
      const start = x
      while (g[Math.round(row) * w + x]) x++
      parts.push({x: (x + start - 1) / 2, size: x - start})
    }
    return parts
  }
  const legs = [.72, .79, .84, .89, .93].map(f => runs(y(f)))
    .sort((a, b) => Math.min(4, b.length) - Math.min(4, a.length))[0]
    .sort((a, b) => b.size - a.size).slice(0, 4).sort((a, b) => a.x - b.x)
  if (legs.length < 2) throw Error('Show at least two separate legs or draw the skeleton by hand')
  const middle = (legs[0].x + legs.at(-1).x) / 2
  const dir = (z - middle >= middle - a) ? 1 : -1
  const hip = middle - dir * (z - a) * .28, shoulder = middle + dir * (z - a) * .19
  const root = add('Pelvis', -1, hip, y(.24))
  const spine = add('Spine', root, middle, y(.23))
  const chest = add('Chest', spine, shoulder, y(.26))
  const neck = add('Neck', chest, shoulder + dir * (z - a) * .14, y(.18))
  const face = dir === 1 ? z : a
  const faceCol = columns[clamp(Math.round(face - dir * (z - a) * .06) - l, 0, columns.length - 1)]
  add('Head', neck, faceCol.x, (faceCol.top + faceCol.bottom) / 2)
  const sides = [0, 0]
  for (const leg of legs) {
    const fore = dir * (leg.x - middle) > 0
    const count = ++sides[+fore]
    const tag = ' ' + count, side = count % 2 ? .045 : -.045
    const x = fore ? shoulder : hip
    const joint = add((fore ? 'Shoulder' : 'Hip') + tag, fore ? chest : root,
                      x + dir * (fore ? .04 : -.02) * height, y(.31), side)
    const knee = add((fore ? 'Elbow' : 'Knee') + tag, joint,
                     .65 * x + .35 * leg.x + dir * (fore ? -.1 : .13) * height, y(.53), side)
    const ankle = add((fore ? 'Wrist' : 'Hock') + tag, knee,
                      leg.x - dir * (fore ? .015 : .055) * height, y(.80), side)
    add((fore ? 'Forepaw' : 'Hindpaw') + tag, ankle, leg.x + dir * .04 * height, y(.97), side)
  }
  return joints
}

export function suggestRig(project, style = 'auto') {
  if (style === 'auto') return branches(grid(project))
  if (style === 'quadruped') return quadruped(grid(project))
  throw Error('Choose an auto or quadruped skeleton')
}
