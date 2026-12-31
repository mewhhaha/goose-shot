import {projectColors} from './trace-colors.mjs'
import {initMesh, buildMesh} from './trace-mesh.mjs'
import {check, checkRig, rotations, samplePose} from './trace-motion.mjs'
export {exportGLB} from './trace-export.mjs'

export async function initTrace(bytes) {
  if (!bytes) {
    const response = await fetch(new URL('./trace.wasm', import.meta.url))
    if (!response.ok) throw Error('Could not load the Goose silhouette mesher')
    bytes = await response.arrayBuffer()
  }
  await initMesh(bytes)
}

// Geodesic costs inside the silhouette keep nearby separated limbs from
// sharing weights across air. Use a padded grid with the mesh's sample pitch.
function field(p, joints, size) {
  // The mesher never upscales. Skipping cells between source pixels here
  // would disconnect a small image and let influences cross gaps between legs.
  const scale = Math.min(1, size / Math.max(p.width, p.height))
  const w = Math.ceil(p.width * scale) + 2, h = Math.ceil(p.height * scale) + 2
  const cells = new Uint8Array(w * h)
  for (let i = 0; i < p.mask.length; i++) {
    if (p.mask[i]) cells[(1 + Math.floor(Math.floor(i / p.width) * scale)) * w + 1 +
                         Math.floor(i % p.width * scale)] = 1
  }
  const pitch = p.height * scale, cost = new Float32Array(w * h), far = 1e6
  const sites = new Float32Array(w * h * joints.length)
  const relax = (i, a, b) => {
    if (!cells[i]) return
    cost[i] = Math.min(cost[i], cost[i + a] + 1, cost[i + b] + 1,
                      cost[i + b - 1] + Math.SQRT2, cost[i + b + 1] + Math.SQRT2)
  }
  for (let j = 0; j < joints.length; j++) {
    const end = joints[j], start = joints[end.parent] || end
    const sx = start.x * p.width * scale + .5, sy = start.y * p.height * scale + .5
    const dx = (end.x - start.x) * p.width * scale, dy = (end.y - start.y) * p.height * scale
    const steps = Math.max(1, Math.ceil(1.5 * Math.hypot(dx, dy)))
    cost.fill(far)
    for (let k = 0; k <= steps; k++) {
      const x = sx + dx * k / steps, y = sy + dy * k / steps
      for (let iy = Math.floor(y); iy <= Math.ceil(y); iy++)
        for (let ix = Math.floor(x); ix <= Math.ceil(x); ix++) {
          const i = iy * w + ix
          if (cells[i]) cost[i] = Math.min(cost[i], Math.hypot(ix - x, iy - y))
        }
    }
    for (let pass = 0; pass < 2; pass++) {
      for (let i = w + 1; i < cost.length - w; i++) relax(i, -1, -w)
      for (let i = cost.length - w - 1; i > w; i--) relax(i, 1, w)
    }
    for (let i = 0; i < cost.length; i++) sites[i * joints.length + j] = cost[i] / pitch
  }
  return {sites, w, h, pitch}
}

function bind(p, positions) {
  const n = p.joints.length
  if (!n) return {}
  const count = positions.length / 3
  const jointIds = new Uint16Array(count * 4), weights = new Float32Array(count * 4)
  const {sites, w, h, pitch} = field(p, p.joints, p.resolution)
  const bones = p.joints.map((b) => {
    const a = p.joints[b.parent] || b, aspect = p.width / p.height
    const dx = (b.x - a.x) * aspect, dy = a.y - b.y, dz = (b.z || 0) - (a.z || 0)
    return {x: (a.x - .5) * aspect, y: .5 - a.y, z: a.z || 0,
            dx, dy, dz, inv: 1 / Math.max(1e-14, dx * dx + dy * dy)}
  })
  const best = new Float64Array(5), ids = new Uint16Array(5)
  for (let i = 0; i < count; i++) {
    const x = positions[3 * i] / p.heightM, y = positions[3 * i + 1] / p.heightM
    const z = positions[3 * i + 2] / p.heightM
    const u = Math.min(w - 2, Math.max(1, 1 + Math.floor((x + p.width / (2 * p.height)) * pitch)))
    const v = Math.min(h - 2, Math.max(1, 1 + Math.floor((.5 - y) * pitch)))
    const cell = (v * w + u) * n
    best.fill(Infinity)
    for (let j = 0; j < n; j++) {
      const b = bones[j]
      const dx = x - b.x, dy = y - b.y
      const t = Math.max(0, Math.min(1, (dx * b.dx + dy * b.dy) * b.inv))
      const geo = sites[cell + j], planar = Math.sqrt((dx - t * b.dx) ** 2 + (dy - t * b.dy) ** 2)
      // Fall back to the closest segment in disconnected islands without a seed.
      const distance = geo > 2000 ? planar + .22 : .8 * geo + .2 * planar
      const d = Math.sqrt(distance * distance + .35 * (z - b.z - t * b.dz) ** 2)
      if (d >= best[4]) continue
      let k = 4
      while (k && d < best[k - 1]) { best[k] = best[k - 1]; ids[k] = ids[k - 1]; k-- }
      best[k] = d; ids[k] = j
    }
    const width = Math.max(.012, 1 / pitch) + .12 * Math.min(.18, best[0])
    const threshold = Math.min(.95, Math.exp((best[0] - best[4]) / width))
    let sum = 0
    for (let k = 0; k < Math.min(n, 4); k++) {
      const weight = Math.max(0, Math.exp((best[0] - best[k]) / width) - threshold)
      if (weight < 1e-6) continue
      jointIds[4 * i + k] = ids[k]
      weights[4 * i + k] = weight
      sum += weight
    }
    for (let k = 0; k < 4; k++) weights[4 * i + k] /= sum
  }
  return {jointIds, weights}
}

export function buildModel(p, frame) {
  checkRig(p)
  check(p.heightM, .001, 1000, 'Height in metres')
  if (!/^#[a-f0-9]{6}$/i.test(p.color)) throw Error('Expected a six-digit sRGB colour')
  const mesh = buildMesh(p.mask, p.width, p.height, p.heightM, p.depth, p.resolution)
  const rgb = p.color.slice(1).match(/../g).map(c => {
    const v = parseInt(c, 16) / 255
    return v < .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4
  })
  const colors = new Float32Array(mesh.positions.length)
  for (let i = 0; i < colors.length; i++) colors[i] = rgb[i % 3]
  return {...mesh, colors, ...bind(p, mesh.positions), ...(frame && projectColors(p, frame, mesh.positions))}
}

export function poseModel(model, p, time) {
  if (!p.joints.length) return model
  if (!model.weights) throw Error('Rebuild the mesh to bind the new skeleton')
  const {points} = samplePose(p, time)
  const {global} = rotations(p, points)
  const transforms = p.joints.map(({parent}, i) => {
    const base = parent < 0 ? i : parent, j = p.joints[base]
    const c = Math.cos(global[i]), s = Math.sin(global[i]), aspect = p.width / p.height
    const x = (j.x - .5) * aspect, y = .5 - j.y
    return [c, s, ((points[base][0] - .5) * aspect - c * x + s * y) * p.heightM,
            (.5 - points[base][1] - s * x - c * y) * p.heightM]
  })
  const {positions: src, normals: norm, indices, colors, jointIds, weights} = model
  const positions = new Float32Array(src.length), normals = new Float32Array(norm.length)
  for (let i = 0, j = 0; i < src.length; i += 3, j += 4) {
    let a = 0, b = 0, u = 0, v = 0
    for (let k = j; k < j + 4; k++) {
      const w = weights[k]
      if (!w) break
      const m = transforms[jointIds[k]]
      a += w * m[0]; b += w * m[1]
      u += w * m[2]; v += w * m[3]
    }
    positions[i] = a * src[i] - b * src[i + 1] + u
    positions[i + 1] = b * src[i] + a * src[i + 1] + v
    positions[i + 2] = src[i + 2]
    const nx = a * norm[i] - b * norm[i + 1], ny = b * norm[i] + a * norm[i + 1], nz = norm[i + 2]
    const scale = 1 / (Math.hypot(nx, ny, nz) || 1)
    normals[i] = nx * scale; normals[i + 1] = ny * scale; normals[i + 2] = nz * scale
  }
  return {positions, normals, indices, colors, uvs: model.uvs, texture: model.texture}
}
