// Shared by the browser editor and ./goose-shot trace.
import {segment} from './trace-outline.mjs'
import {check, checkRig, checkKeys} from './trace-motion.mjs'
export {segment, suggestRig} from './trace-outline.mjs'
export {setPose, samplePose, trackClip} from './trace-motion.mjs'
export {initTrace, buildModel, poseModel, exportGLB} from './trace-model.mjs'

export function createProject(frame, {threshold = 36, restTime = 0, fps = 12} = {}) {
  const mask = segment(frame, {threshold})
  return {
    version: 1, width: frame.width, height: frame.height,
    heightM: 1, depth: 1, resolution: 128, color: '#ba7853',
    mask, joints: [], poses: [], restTime: check(restTime, 0, 86400, 'Rest time'), fps: check(fps, 1, 60, 'FPS')
  }
}

function settings(p) {
  if (p?.version !== 1) throw Error('Expected a Trace project, version 1')
  for (const [k, lo, hi] of [['width', 2, 2048], ['height', 2, 2048], ['resolution', 48, 192]]) {
    if (!Number.isInteger(p[k])) throw Error('Expected an integer ' + k)
    check(p[k], lo, hi, k)
  }
  check(p.heightM, .001, 1000, 'Height in metres')
  check(p.depth, .25, 2, 'Thickness')
  check(p.fps, 1, 60, 'FPS')
  check(p.restTime, 0, 86400, 'Rest time')
  if (typeof p.color !== 'string' || !/^#[a-f0-9]{6}$/i.test(p.color)) throw Error('Expected a six-digit sRGB colour')
  checkRig(p); checkKeys(p)
  const {version, width, height, resolution, heightM, depth, color, restTime, fps} = p
  return {version, width, height, resolution, heightM, depth, color, restTime, fps,
    joints: p.joints.map(({name, parent, x, y, z = 0}) => ({name, parent, x, y, z})),
    poses: p.poses.map(({time, points, confidence, manual}) => ({time, points, confidence, manual}))}
}

// Alternating lengths, starting with background. Frame bytes, filenames and
// media addresses are intentionally absent, including on round trips.
export function serializeProject(p) {
  const data = settings(p)
  if (!(p.mask instanceof Uint8Array) || p.mask.length !== p.width * p.height)
    throw Error('Expected one binary mask value per pixel')
  const runs = []
  let index = 0, bit = 0
  for (let i = 0; i < p.mask.length; i++) {
    if (p.mask[i] === bit) continue
    if (p.mask[i] > 1) throw Error('Expected binary mask values')
    runs.push(i - index)
    index = i; bit ^= 1
  }
  runs.push(p.mask.length - index)
  // Keep the large arrays compact and each pose on its own line.
  const {poses, ...base} = data
  return JSON.stringify(base, null, 2).slice(0, -2) +
    ',\n  "runs": ' + JSON.stringify(runs) +
    ',\n  "poses": [\n    ' + poses.map(p => JSON.stringify(p)).join(',\n    ') + '\n  ]\n}\n'
}

export function parseProject(text) {
  if (typeof text !== 'string' || text.length > 24 * 1024 * 1024)
    throw Error('Use a Trace JSON file up to 24 MiB')
  const raw = JSON.parse(text), p = settings(raw)
  const mask = new Uint8Array(p.width * p.height)
  if (!Array.isArray(raw.runs) || raw.runs.length > mask.length + 1)
    throw Error('Missing or oversized mask runs')
  let index = 0
  for (const [i, length] of raw.runs.entries()) {
    if (!Number.isInteger(length) || length < (i ? 1 : 0) || index + length > mask.length)
      throw Error('Invalid mask run')
    if (i % 2) mask.fill(1, index, index + length)
    index += length
  }
  if (index !== mask.length) throw Error('Incomplete mask')
  return {...p, mask}
}
