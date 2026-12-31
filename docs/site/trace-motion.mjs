// All 2D lengths are measured in pixels so non-square frames remain isotropic.
// Angles use a right-handed, Y-up basis, shared with the mesh and GLB exporter.
import {checkFrame} from './trace-outline.mjs'
const eps = 1e-6
const mix = (a, b, t) => a + (b - a) * t
const angle = x => Math.atan2(Math.sin(x), Math.cos(x))
const clamp = x => Math.max(0, Math.min(1, x))
const copy = p => [p[0], p[1]]
const inFrame = p => p.every(x => x >= 0 && x <= 1)

export function check(value, lo, hi, label) {
  if (!Number.isFinite(value) || value < lo || value > hi)
    throw Error(label + ' must be in the range ' + lo + '–' + hi)
  return value
}
export function checkRig({joints}) {
  if (!Array.isArray(joints) || joints.length > 64) throw Error('Use at most 64 joints')
  for (const [i, joint] of joints.entries()) {
    const {parent, name, x, y, z = 0} = joint
    if (typeof name !== 'string' || !name.trim() || name.length > 64 || /[\u0000-\u001f]/.test(name))
      throw Error('Name each joint with 1–64 visible characters')
    if (!Number.isInteger(parent) || parent < -1 || parent >= i)
      throw Error('Each joint needs an earlier parent or -1 for a root')
    check(x, 0, 1, 'Joint x'); check(y, 0, 1, 'Joint y'); check(z, -.5, .5, 'Joint depth')
    if (parent >= 0 && Math.hypot(joints[parent].x - x, joints[parent].y - y) < 1e-7)
      throw Error('Separate ' + name + ' from its parent to give the bone a length')
  }
}
function checkPose({joints}, points, confidence) {
  if (!Array.isArray(points) || points.length !== joints.length ||
      !Array.isArray(confidence) || confidence.length !== joints.length)
    throw Error('Expected one point and confidence per joint')
  for (let i = 0; i < points.length; i++) {
    if (!Array.isArray(points[i]) || points[i].length !== 2 ||
        !points[i].every(x => Number.isFinite(x) && Math.abs(x) <= 65536))
      throw Error('Invalid pose coordinates')
    check(confidence[i], 0, 1, 'Joint confidence')
  }
}

export function restPose({restTime, joints}) {
  return {time: restTime, manual: true, points: joints.map(j => [j.x, j.y]),
          confidence: joints.map(() => 1)}
}

export function keys(p) {
  const keys = p.poses.slice()
  if (!keys.some(k => Math.abs(k.time - p.restTime) < eps)) keys.push(restPose(p))
  return keys.sort((a, b) => a.time - b.time)
}

export function skeleton(p) {
  return p.joints.map(({x, y, parent}) => {
    const q = p.joints[parent]
    if (!q) return {parent, length: 0, bind: 0}
    const dx = (x - q.x) * p.width, dy = (q.y - y) * p.height
    return {parent, length: Math.hypot(dx, dy), bind: Math.atan2(dy, dx)}
  })
}

// The local rotations drive the bones in both the editor and an engine.
export function rotations(p, points, bones = skeleton(p)) {
  const global = [], local = []
  for (const [i, {parent: j, bind}] of bones.entries()) {
    const a = points[j], b = points[i]
    const dx = a ? (b[0] - a[0]) * p.width : 0, dy = a ? (a[1] - b[1]) * p.height : 0
    global[i] = Math.hypot(dx, dy) < 1e-8 ? 0 : angle(Math.atan2(dy, dx) - bind)
    local[i] = j < 0 ? 0 : angle(global[i] - global[j])
  }
  return {local, global}
}

function solve(p, bones, roots, local) {
  const points = [], global = []
  for (const [i, {parent, length, bind}] of bones.entries()) {
    global[i] = (global[parent] || 0) + local[i]
    if (parent < 0) { points.push(copy(roots[i])); continue }
    const a = global[i] + bind, from = points[parent]
    points.push([from[0] + Math.cos(a) * length / p.width,
                 from[1] - Math.sin(a) * length / p.height])
  }
  return points
}

function interpolate(p, a, b, time) {
  const t = a === b ? 0 : clamp((time - a.time) / (b.time - a.time))
  const bones = skeleton(p)
  const from = rotations(p, a.points, bones).local, to = rotations(p, b.points, bones).local
  const local = from.map((v, i) => v + angle(to[i] - v) * t)
  const roots = a.points.map(([x, y], i) => [mix(x, b.points[i][0], t), mix(y, b.points[i][1], t)])
  return {time, points: solve(p, bones, roots, local),
          confidence: a.confidence.map((v, i) => mix(v, b.confidence[i], t)),
          manual: (Math.abs(time - a.time) < eps && a.manual) || (Math.abs(time - b.time) < eps && b.manual)}
}

export function samplePose(p, time) {
  check(time, 0, 86400, 'Time')
  const k = keys(p), next = k.findIndex(f => f.time >= time)
  if (next <= 0) return interpolate(p, k[next] ?? k.at(-1), k[next] ?? k.at(-1), time)
  return interpolate(p, k[next - 1], k[next], time)
}

// Near a fully folded or extended chain, FABRIK can still miss a reachable
// target by many pixels. Finish from the tip, choosing the closest direction
// for each link that leaves its parent within reach of the fixed base.
function finishDrag(p, bones, chain, q, target) {
  const base = q[chain.at(-1)]
  const relative = a => [(a[0] - base[0]) * p.width, (a[1] - base[1]) * p.height]
  const point = (x, y) => [base[0] + x / p.width, base[1] + y / p.height]
  const reach = []
  let span = 0, longest = 0
  for (let k = chain.length - 2; k >= 0; k--) {
    const length = bones[chain[k]].length
    span += length
    longest = Math.max(longest, length)
    reach[k] = [Math.max(0, 2 * longest - span), span]
  }
  let [x, y] = relative(target)
  if (Math.hypot(x, y) < reach[0][0]) {
    const [u, v] = relative(q[chain[0]])
    const a = x || y ? Math.atan2(y, x) : Math.atan2(v, u)
    x = reach[0][0] * Math.cos(a)
    y = reach[0][0] * Math.sin(a)
  }
  q[chain[0]] = point(x, y)
  for (let k = 0; k < chain.length - 2; k++) {
    const parent = chain[k + 1], length = bones[chain[k]].length
    const [px, py] = relative(q[parent])
    const d = Math.hypot(x, y)
    let a = Math.atan2(py - y, px - x)
    if (d > 1e-8) {
      // Law of cosines bounds the turn by the remaining chain's two radii.
      const [min, max] = reach[k + 1], radial = Math.atan2(y, x)
      const cosine = r => (r * r - d * d - length * length) / (2 * d * length)
      const turn = angle(a - radial)
      const c = Math.max(cosine(min), Math.min(cosine(max), Math.cos(turn)))
      a = radial + (turn > 0 ? 1 : -1) * Math.acos(Math.max(-1, Math.min(1, c)))
    }
    x += length * Math.cos(a)
    y += length * Math.sin(a)
    q[parent] = point(x, y)
  }
}

// FABRIK for a dragged tip. Stop at a branching joint so correcting a wrist
// leaves the other leg in place. Preserve descendants' local rotations.
function drag(p, time, points, pin, bones) {
  const original = samplePose(p, time).points
  const local = rotations(p, original, bones).local
  const count = bones.map(() => 0)
  for (const {parent} of bones) if (parent >= 0) count[parent]++
  const chain = [pin]
  while (bones[chain.at(-1)].parent >= 0) {
    chain.push(bones[chain.at(-1)].parent)
    if (count[chain.at(-1)] > 1) break
  }
  if (chain.length === 1) return solve(p, bones, points, local)
  const target = points[pin], base = original[chain.at(-1)]
  const q = original.map(copy)
  function reach(i, pivot, length) {
    const dx = (q[i][0] - q[pivot][0]) * p.width, dy = (q[i][1] - q[pivot][1]) * p.height
    const a = Math.hypot(dx, dy) > 1e-8 ? Math.atan2(dy, dx) :
      Math.atan2((original[i][1] - original[pivot][1]) * p.height,
                 (original[i][0] - original[pivot][0]) * p.width)
    q[i] = [q[pivot][0] + Math.cos(a) * length / p.width,
            q[pivot][1] + Math.sin(a) * length / p.height]
  }
  const span = chain.slice(0, -1).reduce((sum, i) => sum + bones[i].length, 0)
  const delta = Math.hypot((target[0] - base[0]) * p.width, (target[1] - base[1]) * p.height)
  if (delta >= span - 1e-5) {
    for (let k = chain.length - 2; k >= 0; k--) {
      q[chain[k]] = target
      reach(chain[k], chain[k + 1], bones[chain[k]].length)
    }
  } else {
    // Break the straight-chain singularity with a tiny deterministic bend.
    if (chain.length > 2) {
      const i = chain[1]
      q[i][0] += (target[1] - base[1]) * .005
      q[i][1] -= (target[0] - base[0]) * .005
    }
    let error
    for (let it = 0; it < 36; it++) {
      q[pin] = target
      for (let k = 1; k < chain.length; k++)
        reach(chain[k], chain[k - 1], bones[chain[k - 1]].length)
      q[chain.at(-1)] = base
      for (let k = chain.length - 2; k >= 0; k--)
        reach(chain[k], chain[k + 1], bones[chain[k]].length)
      error = Math.hypot((target[0] - q[pin][0]) * p.width, (target[1] - q[pin][1]) * p.height)
      if (error < .001) break
    }
    if (chain.length > 2 && error >= .001) finishDrag(p, bones, chain, q, target)
  }
  const adjusted = rotations(p, q, bones).local
  for (const i of chain.slice(0, -1)) local[i] = adjusted[i]
  return solve(p, bones, original, local)
}

export function setPose(p, time, points, {pin, manual = true, confidence = points.map(() => 1)} = {}) {
  check(time, 0, 86400, 'Time')
  checkRig(p)
  checkPose(p, points, confidence)
  if (pin != null && (!Number.isInteger(pin) || !p.joints[pin])) throw Error('Choose a joint to drag')
  if (typeof manual !== 'boolean') throw Error('Manual key flag must be true or false')
  const bones = skeleton(p)
  const projected = pin == null ? solve(p, bones, points, rotations(p, points, bones).local) :
                                  drag(p, time, points, pin, bones)
  const key = {time, points: projected, confidence: confidence.slice(), manual}
  const index = p.poses.findIndex(k => Math.abs(k.time - time) < eps)
  if (index >= 0) p.poses[index] = key
  else {
    if (p.poses.length >= 1200) throw Error('Limit this project to 1,200 keys')
    p.poses.push(key)
    p.poses.sort((a, b) => a.time - b.time)
  }
  return key
}

export function checkKeys(p) {
  if (!Array.isArray(p.poses) || p.poses.length > 1200) throw Error('Use at most 1,200 keys')
  let last = -1
  const bones = skeleton(p)
  for (const {time, manual, points, confidence} of p.poses) {
    check(time, 0, 86400, 'Time')
    if (time - last < eps || typeof manual !== 'boolean') throw Error('Expected distinct increasing pose keys')
    checkPose(p, points, confidence)
    for (const [i, {length, parent}] of bones.entries()) {
      if (parent < 0) continue
      const d = Math.hypot((points[i][0] - points[parent][0]) * p.width,
                           (points[i][1] - points[parent][1]) * p.height)
      if (Math.abs(d - length) > 1e-4) throw Error('Pose has a changed bone length at ' + p.joints[i].name)
    }
    last = time
  }
}

// Spread a manual correction over the preceding small window. This avoids
// snapping at a corrected key and never crosses another manual anchor.
function correct(p, recent, estimate, anchor) {
  const bones = skeleton(p)
  const a = rotations(p, estimate.points, bones).local
  const b = rotations(p, anchor.points, bones).local
  for (let k = 0; k < recent.length; k++) {
    const key = recent[k]
    const t = (k + 1) / (recent.length + 1)
    const w = t * t * (3 - 2 * t)
    const local = rotations(p, key.points, bones).local
    const roots = key.points.map((q, i) => q.map((v, j) => v + w * (anchor.points[i][j] - estimate.points[i][j])))
    key.points = solve(p, bones, roots, local.map((v, i) => v + w * angle(b[i] - a[i])))
  }
}

// Track unprojected observations separately. Repeatedly resampling the image
// at a constrained tip would feed projection errors back into optical flow.
export async function trackClip(p, frameAt, {
  start = p.restTime, end, fps = p.fps, signal, onProgress
} = {}) {
  const {trackPoints} = await import('./trace-track.mjs')
  checkRig(p); checkKeys(p)
  if (!p.joints.length) throw Error('Draw or suggest bones before tracking')
  check(start, 0, 86400, 'Start'); check(end, 0, 86400, 'End'); check(fps, 1, 60, 'FPS')
  const steps = Math.ceil(Math.abs(end - start) * fps - 1e-8)
  if (steps < 1 || steps > 600) throw Error('Choose a range of 1–600 tracking steps')
  const dir = end > start ? 1 : -1
  const inside = k => (k.time - start) * dir > eps && (end - k.time) * dir >= -eps
  const anchors = keys(p).filter(k => k.manual && inside(k))
  const times = Array.from({length: steps}, (_, i) => i + 1 === steps ? end : start + (i + 1) * dir / fps)
  for (const k of anchors) if (!times.some(t => Math.abs(t - k.time) < eps)) times.push(k.time)
  times.sort((a, b) => (a - b) * dir)
  if (times.length > 600) throw Error('Limit tracking including manual keys to 600 steps')
  const draft = {...p, poses: p.poses.filter(k => !inside(k) || k.manual)}
  function cancel() {
    if (signal?.aborted) throw new DOMException('Tracking cancelled', 'AbortError')
  }
  async function frame(t) {
    cancel()
    const f = await frameAt(t)
    cancel()
    checkFrame(f)
    if (f.width !== p.width || f.height !== p.height) throw Error('Video dimensions differ from the project')
    return f
  }
  let previous = await frame(start)
  let pose = samplePose(p, start)
  if (!keys(p).some(k => Math.abs(k.time - start) < eps))
    setPose(draft, start, pose.points, {manual: false, confidence: pose.confidence})
  let seen = pose.points.map(copy), before = seen, recent = [], last = start, interval = 1 / fps
  const bones = skeleton(p)
  for (const [i, time] of times.entries()) {
    const current = await frame(time)
    const dt = Math.abs(time - last)
    const velocity = .7 * Math.min(1.5, dt / interval)
    const predicted = seen.map((q, j) => q.map((x, axis) => clamp(x + velocity * (x - before[j][axis]))))
    const result = trackPoints(previous, current, seen.map(q => q.map(clamp)), {predicted})
    const {confidence} = result
    const observed = result.points.map((q, j) => {
      if (!inFrame(seen[j]) || !inFrame(q)) confidence[j] = 0
      if (confidence[j] > 0) return q
      const parent = bones[j].parent
      if (parent < 0 || !confidence[parent]) return copy(seen[j])
      return seen[j].map((x, a) => x + result.points[parent][a] - seen[parent][a])
    })
    // When one side of a bone loses the foreground, preserve its angle.
    const prev = rotations(p, pose.points, bones)
    const next = rotations(p, observed, bones)
    for (const [j, {parent, length}] of bones.entries()) {
      if (parent < 0) continue
      const a = observed[parent], b = observed[j]
      const d = Math.hypot((b[0] - a[0]) * p.width, (b[1] - a[1]) * p.height)
      const error = Math.abs(d - length)
      confidence[j] *= Math.exp(-((error / (2 + .32 * length)) ** 2))
      const weight = Math.min(1, confidence[j] * 2)
      next.global[j] = prev.global[j] + angle(next.global[j] - prev.global[j]) * weight
      next.local[j] = next.global[j] - next.global[parent]
    }
    const projection = solve(p, bones, observed, next.local)
    const anchor = anchors.find(k => Math.abs(k.time - time) < eps)
    before = seen
    if (anchor) {
      correct(p, recent, {points: projection}, anchor)
      pose = anchor
      seen = pose.points.map(copy)
      before = seen
      recent = []
    } else {
      pose = setPose(draft, time, projection, {manual: false, confidence})
      seen = observed.map((q, j) => confidence[j] < .1 ? copy(pose.points[j]) : q)
      recent.push(pose)
      if (recent.length > Math.max(2, Math.round(fps * .35))) recent.shift()
    }
    previous = current
    interval = dt; last = time
    onProgress?.({index: i + 1, total: times.length, time, pose: {
      ...pose, points: pose.points.map(copy), confidence: pose.confidence.slice()
    }})
    cancel()
  }
  checkKeys(draft)
  p.poses = draft.poses
  p.fps = fps
  return p
}
