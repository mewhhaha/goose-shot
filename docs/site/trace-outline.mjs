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
  const offsets = [1, -1, w, -w, w - 1, w + 1, -w - 1, 1 - w]
  return {g, w, h, l, r, t, b, joints, add, offsets, s}
}

// Two-pass chamfer distance to the nearest background cell.
function clearance(g, w) {
  const d = Float32Array.from(g, v => v * 1e6)
  for (const step of [1, -1]) {
    const stride = w * step
    for (let k = 0; k < g.length; k++) {
      const i = step > 0 ? k : g.length - 1 - k
      if (g[i]) d[i] = Math.min(d[i], d[i - step] + 1, d[i - stride] + 1,
        d[i - stride - 1] + Math.SQRT2, d[i - stride + 1] + Math.SQRT2)
    }
  }
  return d
}

// Grow each branch from the current skeleton, preferring paths through thick
// sections. A decreasing distance-to-boundary score stops short of the contour.
function branches({g, w, l, r, t, b, joints, add, offsets}) {
  const d = clearance(g, w)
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

// Flood on the silhouette grid, optionally bounded by a horizontal cut.
function component(g, offsets, seen, start, min = 0) {
  const points = [start]
  seen[start] = 1
  for (let k = 0; k < points.length; k++) {
    for (const offset of offsets) {
      const j = points[k] + offset
      if (j >= min && g[j] && !seen[j]) { seen[j] = 1; points.push(j) }
    }
  }
  return points
}

// The deepest point of each column follows the trunk through crossing limbs.
function quadProfile({g, w, l, r, t, offsets}) {
  // Start at the thickest part so detached objects cannot supply legs.
  const d = clearance(g, w)
  const seen = new Uint8Array(g.length)
  const seed = d.reduce((best, value, i) => value > d[best] ? i : best, 0)
  const body = component(g, offsets, seen, seed)
  const b = Math.floor(body.reduce((a, i) => Math.max(a, i), 0) / w)
  for (let i = 0; i < d.length; i++) if (!seen[i]) d[i] = 0
  const columns = []
  for (let x = l; x <= r; x++) {
    let peak = 0, centre = t
    for (let y = t; y <= b; y++) {
      const thickness = d[y * w + x]
      if (thickness > peak) { peak = thickness; centre = y }
    }
    columns.push({x, y: centre, radius: peak})
  }
  const median = list => list.sort((a, b) => a - b)[Math.floor(list.length / 2)]
  const radius = Math.max(...columns.map(c => c.radius))
  const main = columns.filter(c => c.radius >= .68 * radius)
  const middle = median(main.map(c => c.y))
  const trunk = main.filter(c => Math.abs(c.y - middle) < .7 * radius)
  const back = median(trunk.map(c => c.y - c.radius))
  const left = trunk[0].x, right = trunk.at(-1).x
  if (radius < 2 || right - left < radius) throw Error('A quadruped needs a wider side view')
  return {d, columns, radius, middle, left, right, back, height: b - back}
}

// Cut below the body at several levels. Each connected lower limb gives
// a path to its own paw, even if a diagonal step moves it far from the wrist.
function quadLegs({w, offsets}, {d, back, height, left, right, radius}, dir, hipX) {
  const seen = new Uint8Array(d.length)
  const middle = (left + right) / 2
  let legs = []
  for (let f = .48; f <= .82; f += .035) {
    const row = Math.round(back + f * height)
    const parts = []
    seen.fill(0)
    for (let i = row * w; i < (row + 1) * w; i++) {
      if (!d[i] || seen[i]) continue
      const points = component(d, offsets, seen, i, row * w)
      const end = Math.floor(points.reduce((a, i) => Math.max(a, i), 0) / w)
      const span = end - row + 1
      const width = points.length / span
      if (end < back + .68 * height || span < Math.max(3, .11 * height) ||
          width < .022 * height || width > .31 * height) continue
      function centre(y) {
        const band = Math.max(1, .027 * height)
        let x = 0, n = 0
        for (const p of points) if (Math.abs(Math.floor(p / w) - y) <= band) {
          x += p % w; n++
        }
        return x / n
      }
      const x = centre(row)
      const behind = dir * (hipX - x)
      if (behind > radius && end < back + .935 * height) continue
      const score = span + .4 * width - Math.max(0, left - x, x - right)
      parts.push({x, end, row, centre, score, toe: centre(end)})
    }
    const rear = [], front = []
    for (const p of parts.sort((a, b) => b.score - a.score)) {
      const pair = dir * (p.x - middle) < 0 ? rear : front
      if (pair.length < 2) pair.push(p)
    }
    if (rear.length && front.length && rear.length + front.length > legs.length) {
      legs = [...rear, ...front]
      if (legs.length === 4) break
    }
  }
  if (legs.length < 2) throw Error('Show at least two separate legs or draw the skeleton by hand')
  legs.sort((a, b) => dir * (a.x - b.x))
  return {legs, hind: legs.filter(p => dir * (p.x - middle) < 0).length}
}

// Follow the longest narrow appendage behind the pelvis. Stay above the
// legs unless the branch passes behind the last hind leg.
function quadTail({g, w, add, offsets}, {d, radius, back, height}, root, hip, dir, legs) {
  const start = hip.y * w + hip.x
  const path = [start], lengths = new Int32Array(g.length)
  lengths[start] = 1
  let tip = start, best = 0
  for (let k = 0; k < path.length; k++) {
    const p = path[k]
    const score = lengths[p] + Math.min(.13 * radius, d[p])
    if (score > best) { tip = p; best = score }
    for (const offset of offsets) {
      const j = p + offset
      if (!g[j] || lengths[j]) continue
      const x = j % w, y = Math.floor(j / w)
      if (dir * (x - hip.x) > .3 * radius ||
          (y > back + .4 * height && dir * (x - hip.x) > -1.08 * radius)) continue
      lengths[j] = lengths[p] + 1
      path.push(j)
    }
  }
  const curve = []
  for (let p = tip; p !== start;) {
    curve.push(p)
    let next = -1
    for (const offset of offsets) {
      const j = p + offset
      if (lengths[j] === lengths[p] - 1 && (next < 0 || d[j] > d[next])) next = j
    }
    p = next
  }
  curve.reverse()
  // A hanging tail can overlap a hoof. Stop before their shared pixels.
  while (curve.length) {
    const p = curve.at(-1), y = Math.floor(p / w)
    if (!legs.some(leg => y > leg.end - .15 * height && Math.abs(leg.toe - p % w) < .14 * height)) break
    curve.pop()
  }
  if (curve.length < 2 * radius || d[curve[Math.floor(.6 * curve.length)]] > .46 * radius) return
  let parent = root
  for (const [j, f] of [.25, .4, .6, .8, .95].entries()) {
    const p = curve[Math.floor(f * curve.length)]
    parent = add(j === 0 ? 'Tail base' : j === 4 ? 'Tail tip' : 'Tail ' + j, parent, p % w, Math.floor(p / w))
  }
}

function quadruped(grid, {mask, width, height: rows}) {
  const {w, l, r, t, b, joints, add, s} = grid
  const profile = quadProfile(grid)
  const {d, columns, radius, middle, left, right, back, height} = profile
  // Look for a substantial extension of the trunk. A raised but thin
  // tail contributes much less than a neck and head.
  let balance = 0
  for (const c of columns) {
    if (c.y > back + .43 * height) continue
    const weight = Math.max(0, c.radius - .22 * radius) ** 2
    if (c.x < left) balance -= weight
    if (c.x > right) balance += weight
  }
  const dir = balance >= 0 ? 1 : -1
  const hipX = (dir > 0 ? left : right) + dir * .18 * radius
  const {legs, hind} = quadLegs(grid, profile, dir, hipX)
  // Pull the chest back towards the forelegs when a broad neck or head
  // extends the apparent trunk.
  const forward = (legs[hind].x + legs.at(-1).x) / 2
  const chestX = dir * Math.min(dir > 0 ? right : -left, dir * forward + .06 * height)

  // Pull the knee or elbow towards visible material along both shafts.
  // Break horizontal ties relative to the facing direction on mirrored views.
  function crossing(x, y, point) {
    if (!point) return 0
    let cost = 0
    for (let k = 1; k < 8; k++) {
      const u = dir * Math.round(dir * (x + (point.x - x) * k / 8))
      const v = Math.round(y + (point.y - y) * k / 8)
      const margin = d[v * w + u]
      if (margin < 2) cost += margin ? .12 : 1
    }
    return cost
  }
  function inside(x, y, near, far) {
    const pad = Math.max(2, Math.ceil(.45 * radius))
    let point, best = Infinity
    for (let v = Math.max(t, Math.round(y) - pad); v <= Math.min(b, Math.round(y) + pad); v++) {
      for (let u = Math.max(l, Math.round(x) - pad); u <= Math.min(r, Math.round(x) + pad); u++) {
        const i = v * w + u
        if (!d[i]) continue
        const score = (u - x)**2 + (v - y)**2 - Math.min(3, d[i])**2 +
          .12 * radius**2 * (crossing(u, v, near) + crossing(u, v, far))
        if (score < best || (score === best && dir * (u - point.x) < 0)) {
          point = {x: u, y: v}
          best = score
        }
      }
    }
    if (!point) throw Error('Show a clearer side view or draw the skeleton by hand')
    return point
  }
  function place(name, parent, x, y, z) {
    const p = inside(x, y)
    return add(name, parent, p.x, p.y, z)
  }
  const hip = inside(hipX, middle - .09 * radius)
  const root = add('Pelvis', -1, hip.x, hip.y)
  const spine = place('Spine', root, (hipX + chestX) / 2, middle - .09 * radius)
  const chest = place('Chest', spine, chestX, middle)
  const upper = columns.filter(c => dir * (c.x - chestX) > 0 &&
    c.y < back + .4 * height && c.radius >= .2 * radius)
  if (dir < 0) upper.reverse()
  let distal = .17
  if (upper.length >= 3) {
    // A tall neck leaves more room for a long lower foreleg.
    const centre = upper[Math.floor(.5 * upper.length)]
    const head = centre.y > back ? upper[Math.floor(.58 * upper.length)] : centre
    distal = clamp(.17 + .34 * (back - head.y) / height, .155, .27)
    const neck = place('Neck', chest, (chestX + head.x) / 2, (middle + head.y) / 2)
    const skull = place('Head', neck, head.x, head.y)
    const tip = upper.at(-1)
    if (Math.abs(tip.x - head.x) > .3 * radius) place('Muzzle', skull, tip.x, tip.y)
  }
  quadTail(grid, profile, root, hip, dir, legs)
  for (const [i, leg] of legs.entries()) {
    const fore = i >= hind
    const rank = fore ? i - hind : i
    const pair = (fore ? legs.length - hind : hind) === 2
    const tag = ' ' + (rank + 1)
    const side = pair ? (rank ? -1 : 1) * Math.min(.12, .45 * radius / (grid.h - 2)) : 0
    const origin = fore ? chestX : hipX
    const x = pair ? origin + dir * (rank ? 1 : -1) * Math.max(1, .22 * radius) : origin
    const socket = inside(x, middle + .12 * radius)
    const rootJoint = add((fore ? 'Shoulder' : 'Hip') + tag, fore ? chest : root, socket.x, socket.y, side)
    const ankleY = Math.max(leg.row, leg.end - (fore ? distal : .275) * height)
    const ankleX = leg.centre(ankleY)
    const bendX = .56 * x + .44 * ankleX + dir * (fore ? -.12 : .12) * height
    const bendY = back + height * (fore ? .50 + .06 * Math.sign(dir * (leg.x - origin)) : .47)
    const target = inside(ankleX, ankleY)
    const bend = inside(bendX, bendY, socket, target)
    const knee = add((fore ? 'Elbow' : 'Knee') + tag, rootJoint, bend.x, bend.y, side)
    const ankle = add((fore ? 'Wrist' : 'Hock') + tag, knee, target.x, target.y, side)
    const pawY = leg.end - .055 * height
    place((fore ? 'Forepaw' : 'Hindpaw') + tag, ankle, leg.centre(pawY), pawY, side)
  }

  // A coarse cell can contain only part of a paw. Snap to a foreground pixel
  // within the same cell so adjacent handles stay distinct.
  for (const joint of joints) {
    const x = joint.x * width, y = joint.y * rows
    const col = Math.floor(Math.min(width - 1, x) / s) * s
    const top = Math.floor(Math.min(rows - 1, y) / s) * s
    let best = Infinity
    for (let v = top; v < Math.min(rows, top + s); v++) {
      for (let u = col; u < Math.min(width, col + s); u++) {
        const d2 = (u + .5 - x) ** 2 + (v + .5 - y) ** 2
        if (mask[v * width + u] && (d2 < best || (d2 === best && dir * (u + .5 - joint.x * width) < 0))) {
          joint.x = (u + .5) / width
          joint.y = (v + .5) / rows
          best = d2
        }
      }
    }
  }
  return joints
}

export function suggestRig(project, style = 'auto') {
  if (style === 'auto') return branches(grid(project))
  if (style === 'quadruped') return quadruped(grid(project), project)
  throw Error('Choose an auto or quadruped skeleton')
}
